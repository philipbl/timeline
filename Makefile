APP := build/Timeline.app
VERSION := $(shell git describe --tags --always 2>/dev/null | sed -e 's/^v//')
BUILD_NUMBER := $(shell git rev-list --count HEAD 2>/dev/null || echo 1)
LSREGISTER := /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

.PHONY: app
app:
	cd TimelineApp && swift build -c release
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	cp TimelineApp/.build/release/TimelineApp $(APP)/Contents/MacOS/Timeline
	cp TimelineApp/Info.plist $(APP)/Contents/Info.plist
	# Stamp the version from the git tag so About stays honest
	/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $(VERSION)" \
		$(APP)/Contents/Info.plist
	/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(BUILD_NUMBER)" \
		$(APP)/Contents/Info.plist
	cp TimelineApp/AppIcon.icns $(APP)/Contents/Resources/AppIcon.icns
	cp TimelineApp/DocIcon.icns $(APP)/Contents/Resources/DocIcon.icns
	# llama.cpp, for Gemma 4 image import (rpath @executable_path/../Frameworks)
	mkdir -p $(APP)/Contents/Frameworks
	ditto TimelineApp/.build/release/llama.framework \
		$(APP)/Contents/Frameworks/llama.framework
	codesign --force -s - $(APP)/Contents/Frameworks/llama.framework
	# Quick Look preview extension
	mkdir -p $(APP)/Contents/PlugIns/TimelinePreview.appex/Contents/MacOS
	cp TimelineApp/.build/release/TimelineQuickLook \
		$(APP)/Contents/PlugIns/TimelinePreview.appex/Contents/MacOS/TimelinePreview
	cp TimelineApp/QuickLookInfo.plist \
		$(APP)/Contents/PlugIns/TimelinePreview.appex/Contents/Info.plist
	codesign --force -s - --entitlements TimelineApp/quicklook.entitlements \
		$(APP)/Contents/PlugIns/TimelinePreview.appex
	# Quick Look thumbnail extension
	mkdir -p $(APP)/Contents/PlugIns/TimelineThumbnail.appex/Contents/MacOS
	cp TimelineApp/.build/release/TimelineThumbnail \
		$(APP)/Contents/PlugIns/TimelineThumbnail.appex/Contents/MacOS/TimelineThumbnail
	cp TimelineApp/ThumbnailInfo.plist \
		$(APP)/Contents/PlugIns/TimelineThumbnail.appex/Contents/Info.plist
	codesign --force -s - --entitlements TimelineApp/quicklook.entitlements \
		$(APP)/Contents/PlugIns/TimelineThumbnail.appex
	# Ad-hoc, but with the bundle ID as the designated requirement instead
	# of the default per-build hash: macOS ties the recent-documents list
	# (Dock menu, Open Recent) to it and wipes the list whenever a build
	# doesn't match, i.e. after every rebuild or update.
	codesign --force -s - -r '=designated => identifier "com.philipbl.timeline"' $(APP)
	# Register this build (and its Quick Look appexes) with LaunchServices
	# so the active copy wins — stale builds in other paths can't hijack the
	# .timeline document/Quick Look handlers.
	$(LSREGISTER) -f -R $(abspath $(APP))

.PHONY: run-app
run-app: app
	open $(APP)

.PHONY: test
test:
	cd TimelineApp && swift build
	TimelineApp/.build/debug/TimelineApp --self-test

# README screenshots; also the golden images for CI's render check
.PHONY: docs
docs:
	cd TimelineApp && swift build
	TimelineApp/.build/debug/TimelineApp --render example.timeline docs/example.png
	TimelineApp/.build/debug/TimelineApp --render example.timeline docs/example-dark.png --dark

.PHONY: doc-icon
doc-icon:
	cd TimelineApp && swift scripts/make_doc_icon.swift /tmp/doc_1024.png
	rm -rf /tmp/DocIcon.iconset && mkdir /tmp/DocIcon.iconset
	for s in 16 32 128 256 512; do \
		sips -z $$s $$s /tmp/doc_1024.png --out /tmp/DocIcon.iconset/icon_$${s}x$${s}.png >/dev/null; \
		d=$$((s*2)); \
		sips -z $$d $$d /tmp/doc_1024.png --out /tmp/DocIcon.iconset/icon_$${s}x$${s}@2x.png >/dev/null; \
	done
	iconutil -c icns /tmp/DocIcon.iconset -o TimelineApp/DocIcon.icns

.PHONY: icon
icon:
	cd TimelineApp && swift scripts/make_icon.swift /tmp/icon_1024.png
	rm -rf /tmp/AppIcon.iconset && mkdir /tmp/AppIcon.iconset
	for s in 16 32 128 256 512; do \
		sips -z $$s $$s /tmp/icon_1024.png --out /tmp/AppIcon.iconset/icon_$${s}x$${s}.png >/dev/null; \
		d=$$((s*2)); \
		sips -z $$d $$d /tmp/icon_1024.png --out /tmp/AppIcon.iconset/icon_$${s}x$${s}@2x.png >/dev/null; \
	done
	iconutil -c icns /tmp/AppIcon.iconset -o TimelineApp/AppIcon.icns
	# iPad app icon: same artwork, full-bleed and opaque (iOS rounds it)
	cd TimelineApp && swift scripts/make_icon.swift --full-bleed \
		../TimelineiOS/Timeline/Assets.xcassets/AppIcon.appiconset/AppIcon.png
