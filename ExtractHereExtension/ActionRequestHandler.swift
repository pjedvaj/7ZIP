import Foundation
import UniformTypeIdentifiers

class ActionRequestHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        guard let item = context.inputItems.first as? NSExtensionItem,
              let attachments = item.attachments else {
            context.completeRequest(returningItems: nil, completionHandler: nil)
            return
        }

        for provider in attachments {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { (urlData, error) in
                    var fileURL: URL?
                    if let data = urlData as? Data {
                        fileURL = URL(dataRepresentation: data, relativeTo: nil)
                    } else if let url = urlData as? URL {
                        fileURL = url
                    }

                    if let archiveURL = fileURL {
                        self.extractArchive(at: archiveURL)
                    }
                    context.completeRequest(returningItems: nil, completionHandler: nil)
                }
                return
            }
        }
        context.completeRequest(returningItems: nil, completionHandler: nil)
    }

    private func extractArchive(at archiveURL: URL) {
        guard let binaryURL = Bundle.main.url(forResource: "7zz", withExtension: nil) else { return }
        
        let folderName = archiveURL.deletingPathExtension().lastPathComponent
        let destinationURL = archiveURL.deletingLastPathComponent().appendingPathComponent(folderName)
        
        let process = Process()
        process.executableURL = binaryURL
        process.arguments = ["x", "-y", "-sccUTF-8", "-o\(destinationURL.path)", archiveURL.path]
        
        try? process.run()
        process.waitUntilExit()
    }
}
