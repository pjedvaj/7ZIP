import SwiftUI

@main struct MyApp: App {
    @State private var externalFileURL: URL?

    var body: some Scene {
        WindowGroup {
            ContentView(externalFileURL: $externalFileURL)
                .onOpenURL { url in
                    externalFileURL = url
                }
        }
    }
}
