import SwiftUI

@main struct MyApp: App {
    @State private var externalFileURL: URL?

    init() {
        ArchiveManager.cleanupTempDirectory()
    }

    var body: some Scene {
        WindowGroup {
            ContentView(externalFileURL: $externalFileURL)
                .onOpenURL { url in
                    externalFileURL = url
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    ArchiveManager.cleanupTempDirectory()
                }
        }
    }
}

