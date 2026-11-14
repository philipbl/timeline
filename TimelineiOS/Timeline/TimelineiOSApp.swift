import SwiftUI
import TimelineUI

@main
struct TimelineiOSApp: App {
    var body: some Scene {
        DocumentGroup(newDocument: { TimelineDocument() }) { file in
            DocumentView(document: file.document, fileURL: file.fileURL)
        }
        .commands { DocumentCommands() }
    }
}
