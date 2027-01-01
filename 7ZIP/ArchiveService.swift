import Foundation
import Combine

struct ArchiveItem: Identifiable, Hashable {
    var id: String { fullPath }
    let name: String
    let fullPath: String
    let size: String
    let modified: String
    let isFolder: Bool
}

class ArchiveManager: ObservableObject {
    private var allRawItems: [ArchiveItem] = []
    
    @Published var currentPath: String = ""
    @Published var isLoading = false
    @Published var isProcessing = false
    @Published var processTitle = ""
    @Published var progress: Double = 0.0
    @Published var errorMessage: String?
    @Published var needsPassword = false

    static var appTempDirectory: URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("7ZAppTemp")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func cleanupTempDirectory() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("7ZAppTemp")
        try? FileManager.default.removeItem(at: dir)
    }

    private func passwordArgument(for password: String?) -> String {
        if let password = password, !password.isEmpty {
            return "-p\(password)"
        }
        return "-p"
    }

    var currentItems: [ArchiveItem] {
        var visibleItems: [String: ArchiveItem] = [:]
        let prefix = currentPath.isEmpty ? "" : currentPath + "/"

        for item in allRawItems {
            guard item.fullPath.hasPrefix(prefix) else { continue }
            
            let relativePath = String(item.fullPath.dropFirst(prefix.count))
            guard !relativePath.isEmpty else { continue }

            let components = relativePath.components(separatedBy: "/")
            let itemName = components[0]

            if components.count > 1 {
                if visibleItems[itemName] == nil {
                    let folderFullPath = prefix + itemName
                    visibleItems[itemName] = ArchiveItem(
                        name: itemName,
                        fullPath: folderFullPath,
                        size: "--",
                        modified: "",
                        isFolder: true
                    )
                }
            } else {
                visibleItems[itemName] = ArchiveItem(
                    name: itemName,
                    fullPath: item.fullPath,
                    size: item.isFolder ? "--" : item.size,
                    modified: item.modified,
                    isFolder: item.isFolder
                )
            }
        }

        return visibleItems.values.sorted {
            if $0.isFolder != $1.isFolder {
                return $0.isFolder
            }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    func navigateUp() {
        guard !currentPath.isEmpty else { return }
        if let lastSlash = currentPath.lastIndex(of: "/") {
            currentPath = String(currentPath[..<lastSlash])
        } else {
            currentPath = ""
        }
    }

    func openFolder(_ item: ArchiveItem) {
        guard item.isFolder else { return }
        currentPath = item.fullPath
    }

    func closeArchive() {
        allRawItems = []
        currentPath = ""
        errorMessage = nil
        needsPassword = false
        isLoading = false
        isProcessing = false
    }

    func loadArchive(at url: URL, password: String? = nil, keepPath: Bool = false) {
        guard let binaryURL = Bundle.main.url(forResource: "7zz", withExtension: nil) else {
            self.errorMessage = "7zz datoteka nije pronađena u projektu."
            return
        }

        isLoading = true
        errorMessage = nil
        needsPassword = false
        allRawItems = []
        if !keepPath {
            currentPath = ""
        }

        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = binaryURL
            process.arguments = ["l", "-slt", "-sccUTF-8", self.passwordArgument(for: password), url.path]

            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe

            do {
                try process.run()
                
                var outData = Data()
                var errData = Data()
                let readGroup = DispatchGroup()

                readGroup.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    readGroup.leave()
                }

                readGroup.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    readGroup.leave()
                }

                readGroup.wait()
                process.waitUntilExit()

                let output = String(data: outData, encoding: .utf8) ?? ""
                let errOutput = String(data: errData, encoding: .utf8) ?? ""

                DispatchQueue.main.async {
                    self.isLoading = false
                    
                    if process.terminationStatus != 0 {
                        if errOutput.contains("Wrong password") || errOutput.contains("Can not open encrypted archive") {
                            self.needsPassword = true
                            self.errorMessage = (password == nil) ? nil : "Pogrešna lozinka."
                        } else {
                            self.errorMessage = "Greška pri otvaranju arhive (kod \(process.terminationStatus))."
                        }
                        return
                    }
                    
                    self.allRawItems = self.parseOutput(output)
                }
            } catch {
                DispatchQueue.main.async {
                    self.errorMessage = "Greška: \(error.localizedDescription)"
                    self.isLoading = false
                }
            }
        }
    }

    func resolveFirstVolume(for url: URL) -> URL {
        let filename = url.lastPathComponent
        let directory = url.deletingLastPathComponent()
        let ext = url.pathExtension.lowercased()

        if ext.range(of: #"^\d{3,}$"#, options: .regularExpression) != nil {
            let baseName = url.deletingPathExtension().lastPathComponent
            let zeroPadding = String(repeating: "0", count: ext.count - 1) + "1"
            let firstVolume = directory.appendingPathComponent("\(baseName).\(zeroPadding)")
            if FileManager.default.fileExists(atPath: firstVolume.path) {
                return firstVolume
            }
        }

        if let range = filename.range(of: #"\.part(\d+)\.rar$"#, options: [.regularExpression, .caseInsensitive]) {
            let matchedStr = String(filename[range])
            let digits = matchedStr.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
            let zeroPadding = String(repeating: "0", count: max(0, digits.count - 1)) + "1"
            let firstFilename = filename.replacingCharacters(in: range, with: ".part\(zeroPadding).rar")
            let firstVolume = directory.appendingPathComponent(firstFilename)
            if FileManager.default.fileExists(atPath: firstVolume.path) {
                return firstVolume
            }
        }

        if ext.range(of: #"^r\d{2,}$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            let baseName = url.deletingPathExtension().lastPathComponent
            let firstVolume = directory.appendingPathComponent("\(baseName).rar")
            if FileManager.default.fileExists(atPath: firstVolume.path) {
                return firstVolume
            }
        }

        return url
    }

    func checkMissingVolumes(for firstVolumeURL: URL) -> String? {
        let filename = firstVolumeURL.lastPathComponent
        let directory = firstVolumeURL.deletingLastPathComponent()
        let ext = firstVolumeURL.pathExtension.lowercased()
        
        guard let filesInDir = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else {
            return nil
        }
        let existingFiles = Set(filesInDir)

        if ext.range(of: #"^\d{3,}$"#, options: .regularExpression) != nil {
            let baseName = firstVolumeURL.deletingPathExtension().lastPathComponent
            let prefix = baseName + "."
            
            let numbers = filesInDir.compactMap { file -> Int? in
                guard file.hasPrefix(prefix) else { return nil }
                let suffix = String(file.dropFirst(prefix.count))
                return Int(suffix)
            }.sorted()

            if let maxNum = numbers.max(), maxNum > 1 {
                var missing: [String] = []
                for i in 1...maxNum {
                    let formatted = String(format: "%0\(ext.count)d", i)
                    let expected = "\(baseName).\(formatted)"
                    if !existingFiles.contains(expected) {
                        missing.append(expected)
                    }
                }
                if !missing.isEmpty {
                    return "Nedostaju dijelovi arhive: \(missing.joined(separator: ", "))"
                }
            }
        }

        if let range = filename.range(of: #"\.part(\d+)\.rar$"#, options: [.regularExpression, .caseInsensitive]) {
            let basePrefix = String(filename[..<range.lowerBound])
            let matchedStr = String(filename[range])
            let digitsStr = matchedStr.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
            let digitCount = digitsStr.count

            let numbers = filesInDir.compactMap { file -> Int? in
                guard file.lowercased().hasPrefix(basePrefix.lowercased() + ".part"),
                      file.lowercased().hasSuffix(".rar") else { return nil }
                let middle = file.dropFirst(basePrefix.count + 5).dropLast(4)
                return Int(middle)
            }.sorted()

            if let maxNum = numbers.max(), maxNum > 1 {
                var missing: [String] = []
                for i in 1...maxNum {
                    let formatted = String(format: "%0\(digitCount)d", i)
                    let expected = "\(basePrefix).part\(formatted).rar"
                    if !existingFiles.contains(where: { $0.caseInsensitiveCompare(expected) == .orderedSame }) {
                        missing.append(expected)
                    }
                }
                if !missing.isEmpty {
                    return "Nedostaju dijelovi arhive: \(missing.joined(separator: ", "))"
                }
            }
        }

        if ext == "rar" {
            let baseName = firstVolumeURL.deletingPathExtension().lastPathComponent
            let rNumbers = filesInDir.compactMap { file -> Int? in
                let fileURL = URL(fileURLWithPath: file)
                guard fileURL.deletingPathExtension().lastPathComponent.caseInsensitiveCompare(baseName) == .orderedSame else { return nil }
                let fileExt = fileURL.pathExtension.lowercased()
                guard fileExt.hasPrefix("r"), let num = Int(fileExt.dropFirst()) else { return nil }
                return num
            }.sorted()

            if let maxNum = rNumbers.max() {
                var missing: [String] = []
                for i in 0...maxNum {
                    let formatted = String(format: "r%02d", i)
                    let expected = "\(baseName).\(formatted)"
                    if !existingFiles.contains(where: { $0.caseInsensitiveCompare(expected) == .orderedSame }) {
                        missing.append(expected)
                    }
                }
                if !missing.isEmpty {
                    return "Nedostaju dijelovi arhive: \(missing.joined(separator: ", "))"
                }
            }
        }

        return nil
    }

    func extract(archiveURL: URL, to destinationURL: URL, selectedIDs: Set<ArchiveItem.ID>, password: String? = nil) {
        guard let binaryURL = Bundle.main.url(forResource: "7zz", withExtension: nil) else {
            self.errorMessage = "7zz datoteka nije pronađena."
            return
        }

        if let missingWarning = checkMissingVolumes(for: archiveURL) {
            self.errorMessage = missingWarning
            return
        }
        
        isProcessing = true
        processTitle = "Raspakiravanje u tijeku..."
        progress = 0.0
        errorMessage = nil

        let selectedPaths = currentItems
            .filter { selectedIDs.contains($0.id) }
            .map { $0.fullPath }

        var args = ["x", "-y", "-bsp1", "-sccUTF-8", passwordArgument(for: password), "-o\(destinationURL.path)", archiveURL.path]
        
        if !selectedPaths.isEmpty {
            args.append(contentsOf: selectedPaths)
        }

        runProgressTask(binaryURL: binaryURL, arguments: args)
    }
    
    func extractItemForQuickLook(archiveURL: URL, item: ArchiveItem, password: String? = nil, completion: @escaping (URL?) -> Void) {
        guard !item.isFolder, let binaryURL = Bundle.main.url(forResource: "7zz", withExtension: nil) else {
            completion(nil)
            return
        }

        let tempDir = Self.appTempDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let args = ["e", "-y", "-sccUTF-8", passwordArgument(for: password), "-o\(tempDir.path)", archiveURL.path, item.fullPath]

        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = binaryURL
            process.arguments = args

            do {
                try process.run()
                process.waitUntilExit()
                let extractedFileURL = tempDir.appendingPathComponent(item.name)
                
                DispatchQueue.main.async {
                    if process.terminationStatus == 0 && FileManager.default.fileExists(atPath: extractedFileURL.path) {
                        completion(extractedFileURL)
                    } else {
                        try? FileManager.default.removeItem(at: tempDir)
                        completion(nil)
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    try? FileManager.default.removeItem(at: tempDir)
                    completion(nil)
                }
            }
        }
    }

    func extractItemsSynchronouslyForDrag(archiveURL: URL, items: [ArchiveItem], password: String? = nil) -> URL? {
        guard let binaryURL = Bundle.main.url(forResource: "7zz", withExtension: nil), !items.isEmpty else {
            return nil
        }

        let tempDir = Self.appTempDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let extractCommand = (items.count == 1 && !items[0].isFolder) ? "e" : "x"
        var args = [extractCommand, "-y", "-sccUTF-8", passwordArgument(for: password), "-o\(tempDir.path)", archiveURL.path]
        args.append(contentsOf: items.map { $0.fullPath })

        let process = Process()
        process.executableURL = binaryURL
        process.arguments = args

        do {
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus == 0 {
                if items.count == 1, let first = items.first {
                    if !first.isFolder {
                        return tempDir.appendingPathComponent(first.name)
                    } else {
                        return tempDir.appendingPathComponent(first.fullPath)
                    }
                }
                return tempDir
            }
        } catch {
            try? FileManager.default.removeItem(at: tempDir)
            return nil
        }
        
        try? FileManager.default.removeItem(at: tempDir)
        return nil
    }

    func compress(sources: [URL], to archiveURL: URL, format: String, password: String? = nil, volumeSize: String? = nil) {
        guard let binaryURL = Bundle.main.url(forResource: "7zz", withExtension: nil) else {
            self.errorMessage = "7zz datoteka nije pronađena."
            return
        }

        isProcessing = true
        processTitle = "Komprimiranje u tijeku..."
        progress = 0.0
        errorMessage = nil

        var args = ["a", "-t\(format)", "-y", "-bsp1", "-sccUTF-8"]
        
        if let pass = password, !pass.isEmpty {
            args.append("-p\(pass)")
            if format == "7z" {
                args.append("-mhe=on")
            }
        }

        if let vol = volumeSize, !vol.isEmpty {
            args.append("-v\(vol)")
        }
        
        args.append(archiveURL.path)
        args.append(contentsOf: sources.map { $0.path })

        runProgressTask(binaryURL: binaryURL, arguments: args)
    }
    
    func deleteItems(archiveURL: URL, selectedIDs: Set<String>, password: String? = nil) {
        guard let binaryURL = Bundle.main.url(forResource: "7zz", withExtension: nil) else {
            self.errorMessage = "7zz datoteka nije pronađena."
            return
        }

        let selectedItems = currentItems.filter { selectedIDs.contains($0.id) }
        guard !selectedItems.isEmpty else { return }

        var targetsToDelete: [String] = []
        for item in selectedItems {
            targetsToDelete.append(item.fullPath)
            if item.isFolder {
                targetsToDelete.append("\(item.fullPath)/*")
            }
        }

        isProcessing = true
        processTitle = "Brisanje iz arhive..."
        progress = 0.0
        errorMessage = nil

        var args = ["d", "-y", "-bsp1", "-sccUTF-8"]
        if let pass = password, !pass.isEmpty {
            args.append("-p\(pass)")
        }
        args.append(archiveURL.path)
        args.append(contentsOf: targetsToDelete)

        runProgressTask(binaryURL: binaryURL, arguments: args) {
            self.loadArchive(at: archiveURL, password: password, keepPath: true)
        }
    }

    func addItems(sources: [URL], to archiveURL: URL, password: String? = nil) {
        guard let binaryURL = Bundle.main.url(forResource: "7zz", withExtension: nil) else {
            self.errorMessage = "7zz datoteka nije pronađena."
            return
        }

        isProcessing = true
        processTitle = "Dodavanje u arhivu..."
        progress = 0.0
        errorMessage = nil

        var args = ["a", "-y", "-bsp1", "-sccUTF-8"]
        if let pass = password, !pass.isEmpty {
            args.append("-p\(pass)")
        }
        args.append(archiveURL.path)
        args.append(contentsOf: sources.map { $0.path })

        runProgressTask(binaryURL: binaryURL, arguments: args) {
            self.loadArchive(at: archiveURL, password: password, keepPath: true)
        }
    }

    private func runProgressTask(binaryURL: URL, arguments: [String], onSuccess: (() -> Void)? = nil) {
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = binaryURL
            process.arguments = arguments

            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe

            outPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty, let line = String(data: data, encoding: .utf8) else { return }
                
                if let match = line.range(of: #"\d+(?=%)"#, options: .regularExpression) {
                    if let percent = Double(line[match]) {
                        DispatchQueue.main.async {
                            self.progress = percent / 100.0
                        }
                    }
                }
            }

            do {
                try process.run()
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                outPipe.fileHandleForReading.readabilityHandler = nil

                let errOutput = String(data: errData, encoding: .utf8) ?? ""

                DispatchQueue.main.async {
                    self.progress = 1.0
                    self.isProcessing = false
                    if process.terminationStatus != 0 {
                        if errOutput.contains("Wrong password") || errOutput.contains("Can not open encrypted archive") {
                            self.needsPassword = true
                            self.errorMessage = nil
                        } else if errOutput.contains("Unexpected end of data") || errOutput.contains("Headers Error") {
                            self.errorMessage = "Arhiva je nepotpuna ili nedostaje zadnji dio višedijelne arhive."
                        } else {
                            let cleanError = errOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                            self.errorMessage = "Greška (kod \(process.terminationStatus)): \(cleanError)"
                        }
                    } else {
                        onSuccess?()
                    }
                }
            } catch {
                outPipe.fileHandleForReading.readabilityHandler = nil
                DispatchQueue.main.async {
                    self.errorMessage = "Greška: \(error.localizedDescription)"
                    self.isProcessing = false
                }
            }
        }
    }

    private func parseOutput(_ output: String) -> [ArchiveItem] {
        var result: [ArchiveItem] = []
        let blocks = output.components(separatedBy: "\n\n")
        
        for block in blocks {
            var path = ""
            var size = "0"
            var modified = ""
            var isFolder = false
            
            for line in block.components(separatedBy: .newlines) {
                if line.hasPrefix("Path = ") {
                    path = String(line.dropFirst(7)).replacingOccurrences(of: "\\", with: "/")
                } else if line.hasPrefix("Size = ") {
                    let bytes = Int64(line.dropFirst(7)) ?? 0
                    size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
                } else if line.hasPrefix("Modified = ") {
                    modified = String(line.dropFirst(11))
                } else if line.hasPrefix("Folder = +") {
                    isFolder = true
                }
            }
            
            if !path.isEmpty && !block.contains("Type = ") {
                let name = (path as NSString).lastPathComponent
                result.append(ArchiveItem(
                    name: name,
                    fullPath: path,
                    size: size,
                    modified: modified,
                    isFolder: isFolder
                ))
            }
        }
        return result
    }
}
