import SwiftUI
import QuickLookUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Binding var externalFileURL: URL?
    @StateObject private var manager = ArchiveManager()
    @State private var selectedArchive: URL?
    @State private var selection = Set<ArchiveItem.ID>()
    
    @State private var archivePassword: String = ""
    @State private var showPasswordPrompt = false
    @State private var passwordInput: String = ""
    @State private var pendingExtractDestination: URL?
    
    @State private var showCompressSheet = false
    @State private var filesToCompress: [URL] = []
    @State private var compressFormat = "7z"
    @State private var compressPassword = ""
    @State private var compressVolumeSize = ""
    
    @State private var isTargeted = false
    @State private var showDeleteConfirmation = false

    var body: some View {
        VStack(spacing: 0) {
            if selectedArchive != nil {
                HStack {
                    Button(action: manager.navigateUp) {
                        Image(systemName: "arrow.up")
                    }
                    .disabled(manager.currentPath.isEmpty)
                    .help("Razina iznad")

                    Text("/\(manager.currentPath)")
                        .font(.system(.body, design: .monospaced))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                    
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color(NSColor.controlBackgroundColor))
                
                Divider()
            }

            if let error = manager.errorMessage {
                VStack(spacing: 12) {
                    Text(error)
                        .foregroundColor(.red)
                    if error.contains("lozinka") {
                        Button("Unesi lozinku ponovno") {
                            passwordInput = ""
                            showPasswordPrompt = true
                        }
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if manager.isLoading {
                ProgressView("Učitavanje arhive...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if selectedArchive == nil {
                ContentUnavailableView(
                    "Dovuci datoteke ili arhivu",
                    systemImage: "archivebox",
                    description: Text("Možeš koristiti i ikone u alatnoj traci.")
                )
            } else {
                Table(of: ArchiveItem.self, selection: $selection) {
                    TableColumn("Naziv") { item in
                        HStack {
                            Image(systemName: item.isFolder ? "folder.fill" : "doc")
                                .foregroundColor(item.isFolder ? .blue : .secondary)
                            Text(item.name)
                        }
                    }
                    TableColumn("Veličina", value: \.size)
                        .width(min: 80, max: 120)
                    TableColumn("Izmijenjeno", value: \.modified)
                        .width(min: 140, max: 180)
                } rows: {
                    ForEach(manager.currentItems) { item in
                        TableRow(item)
                            .contextMenu {
                                Button("Raspakiraj odabrano...") {
                                    if !selection.contains(item.id) {
                                        selection = [item.id]
                                    }
                                    chooseDestinationAndExtract()
                                }
                                
                                if item.isFolder {
                                    Button("Otvori mapu") {
                                        selection.removeAll()
                                        manager.openFolder(item)
                                    }
                                }
                                
                                Divider()
                                
                                Button("Obriši iz arhive", role: .destructive) {
                                    if !selection.contains(item.id) {
                                        selection = [item.id]
                                    }
                                    showDeleteConfirmation = true
                                }
                            }
                    }
                }
                .onKeyPress(.return) {
                    openSelectedFolder()
                    return .handled
                }
                .onKeyPress(.space) {
                    triggerQuickLook()
                    return .handled
                }
                .onDoubleClick {
                    openSelectedFolder()
                }
            }
        }
        .frame(minWidth: 680, minHeight: 420)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.accentColor, lineWidth: isTargeted ? 3 : 0)
                .padding(4)
        )
        .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
            handleDrop(providers: providers)
        }
        .onAppear {
            if let url = externalFileURL {
                openArchive(at: url)
                externalFileURL = nil
            }
        }
        .onChange(of: manager.needsPassword) { _, needs in
            if needs {
                passwordInput = ""
                showPasswordPrompt = true
            }
        }
        .onChange(of: externalFileURL) { _, newURL in
            if let url = newURL {
                openArchive(at: url)
                externalFileURL = nil
            }
        }
        .sheet(isPresented: $showPasswordPrompt) {
            VStack(spacing: 16) {
                Text("Arhiva je zaštićena lozinkom")
                    .font(.headline)
                
                SecureField("Unesi lozinku", text: $passwordInput)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 260)
                    .onSubmit(submitPassword)
                
                HStack {
                    Button("Odustani") {
                        showPasswordPrompt = false
                        pendingExtractDestination = nil
                    }
                    .keyboardShortcut(.cancelAction)
                    
                    Button("Potvrdi", action: submitPassword)
                        .keyboardShortcut(.defaultAction)
                        .disabled(passwordInput.isEmpty)
                }
            }
            .padding(24)
        }
        .sheet(isPresented: $showCompressSheet) {
            VStack(spacing: 16) {
                Text("Nova arhiva (\(filesToCompress.count) stavki)")
                    .font(.headline)
                
                Picker("Format:", selection: $compressFormat) {
                    Text("7Z (najbolja kompresija)").tag("7z")
                    Text("ZIP (najbolja kompatibilnost)").tag("zip")
                }
                .pickerStyle(.segmented)
                .frame(width: 300)
                
                SecureField("Lozinka (opcionalno)", text: $compressPassword)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 300)
                
                Picker("Podijeli na dijelove:", selection: $compressVolumeSize) {
                    Text("Bez dijeljenja").tag("")
                    Text("10 MB").tag("10m")
                    Text("100 MB").tag("100m")
                    Text("500 MB").tag("500m")
                    Text("1 GB").tag("1g")
                    Text("4 GB (FAT32)").tag("4g")
                }
                .frame(width: 300)
                
                HStack {
                    Button("Odustani") {
                        showCompressSheet = false
                    }
                    .keyboardShortcut(.cancelAction)
                    
                    Button("Spremi arhivu...") {
                        showCompressSheet = false
                        chooseSaveLocationAndCompress()
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(24)
        }
        .sheet(isPresented: $manager.isProcessing) {
            VStack(spacing: 16) {
                Text(manager.processTitle)
                    .font(.headline)
                
                ProgressView(value: manager.progress)
                    .progressViewStyle(.linear)
                    .frame(width: 280)
                
                Text("\(Int(manager.progress * 100))%")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .padding(24)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button(action: selectFileToOpen) {
                    Label("Otvori", systemImage: "folder.badge.plus")
                }
                
                Button(action: selectFilesToCompress) {
                    Label(selectedArchive == nil ? "Nova arhiva" : "Dodaj u arhivu", systemImage: "plus.rectangle.on.folder")
                }
                .disabled(manager.isProcessing)
                
                Button(action: chooseDestinationAndExtract) {
                    Label(
                        selection.isEmpty ? "Raspakiraj sve" : "Raspakiraj (\(selection.count))",
                        systemImage: "arrow.down.doc"
                    )
                }
                .disabled(selectedArchive == nil || manager.isProcessing)

                Button(role: .destructive, action: { showDeleteConfirmation = true }) {
                    Label("Obriši (\(selection.count))", systemImage: "trash")
                }
                .disabled(selectedArchive == nil || selection.isEmpty || manager.isProcessing)
            }
        }
        .confirmationDialog(
            "Trajno obrisati \(selection.count) stavki iz arhive?",
            isPresented: $showDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Obriši", role: .destructive) {
                if let archiveURL = selectedArchive {
                    manager.deleteItems(
                        archiveURL: archiveURL,
                        selectedIDs: selection,
                        password: archivePassword.isEmpty ? nil : archivePassword
                    )
                    selection.removeAll()
                }
            }
            Button("Odustani", role: .cancel) {}
        }
    }
    
    private func triggerQuickLook() {
        guard selection.count == 1,
              let firstID = selection.first,
              let item = manager.currentItems.first(where: { $0.id == firstID }),
              !item.isFolder,
              let archiveURL = selectedArchive else { return }

        manager.extractItemForQuickLook(
            archiveURL: archiveURL,
            item: item,
            password: archivePassword.isEmpty ? nil : archivePassword
        ) { tempURL in
            if let url = tempURL {
                QuickLookController.shared.preview(url: url)
            }
        }
    }

    private func selectFileToOpen() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        
        if panel.runModal() == .OK, let url = panel.url {
            openArchive(at: url)
        }
    }

    private func openArchive(at url: URL) {
        let targetURL = manager.resolveFirstVolume(for: url)
        self.selectedArchive = targetURL
        self.selection.removeAll()
        self.archivePassword = ""
        
        if let missingWarning = manager.checkMissingVolumes(for: targetURL) {
            manager.errorMessage = missingWarning
            return
        }
        
        manager.loadArchive(at: targetURL)
    }
    
    private func openSelectedFolder() {
        if selection.count == 1,
           let firstID = selection.first,
           let item = manager.currentItems.first(where: { $0.id == firstID }),
           item.isFolder {
            selection.removeAll()
            manager.openFolder(item)
        }
    }

    private func submitPassword() {
        showPasswordPrompt = false
        archivePassword = passwordInput
        
        if let dest = pendingExtractDestination, let archiveURL = selectedArchive {
            pendingExtractDestination = nil
            manager.extract(archiveURL: archiveURL, to: dest, selectedIDs: selection, password: archivePassword)
        } else if let archiveURL = selectedArchive {
            manager.loadArchive(at: archiveURL, password: archivePassword)
        }
    }

    private func chooseDestinationAndExtract() {
        guard let archiveURL = selectedArchive else { return }
        
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Raspakiraj ovdje"
        
        if panel.runModal() == .OK, let destinationURL = panel.url {
            manager.extract(
                archiveURL: archiveURL,
                to: destinationURL,
                selectedIDs: selection,
                password: archivePassword.isEmpty ? nil : archivePassword
            )
        }
    }

    private func selectFilesToCompress() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.prompt = selectedArchive == nil ? "Odaberi za arhiviranje" : "Dodaj u arhivu"
        
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            if let existingArchive = selectedArchive {
                manager.addItems(
                    sources: panel.urls,
                    to: existingArchive,
                    password: archivePassword.isEmpty ? nil : archivePassword
                )
            } else {
                filesToCompress = panel.urls
                compressPassword = ""
                compressVolumeSize = ""
                showCompressSheet = true
            }
        }
    }

    private func chooseSaveLocationAndCompress() {
        let panel = NSSavePanel()
        let defaultName = filesToCompress.count == 1
            ? filesToCompress[0].deletingPathExtension().lastPathComponent
            : "Arhiva"
        
        panel.nameFieldStringValue = "\(defaultName).\(compressFormat)"
        panel.canCreateDirectories = true
        
        if panel.runModal() == .OK, let saveURL = panel.url {
            manager.compress(
                sources: filesToCompress,
                to: saveURL,
                format: compressFormat,
                password: compressPassword.isEmpty ? nil : compressPassword,
                volumeSize: compressVolumeSize.isEmpty ? nil : compressVolumeSize
            )
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        let lock = NSLock()
        var droppedURLs: [URL] = []
        let group = DispatchGroup()
        
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    var resolvedURL: URL?
                    if let data = item as? Data {
                        resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
                    } else if let url = item as? URL {
                        resolvedURL = url
                    }
                    
                    if let url = resolvedURL {
                        lock.lock()
                        droppedURLs.append(url)
                        lock.unlock()
                    }
                    group.leave()
                }
            }
        }

        group.notify(queue: .main) {
            guard !droppedURLs.isEmpty else { return }
            let archiveExtensions = ["7z", "zip", "rar", "tar", "gz", "xz", "bz2", "iso", "cab", "001", "r00"]
            
            if let existingArchive = selectedArchive {
                manager.addItems(
                    sources: droppedURLs,
                    to: existingArchive,
                    password: archivePassword.isEmpty ? nil : archivePassword
                )
            } else if droppedURLs.count == 1, let first = droppedURLs.first {
                let isSplitPart = first.pathExtension.range(of: #"^\d{3,}$|^r\d{2,}$"#, options: [.regularExpression, .caseInsensitive]) != nil
                
                if archiveExtensions.contains(first.pathExtension.lowercased()) || isSplitPart {
                    openArchive(at: first)
                } else {
                    filesToCompress = droppedURLs
                    compressPassword = ""
                    compressVolumeSize = ""
                    showCompressSheet = true
                }
            } else {
                filesToCompress = droppedURLs
                compressPassword = ""
                compressVolumeSize = ""
                showCompressSheet = true
            }
        }
        return true
    }
}

class QuickLookController: NSObject, QLPreviewPanelDataSource {
    static let shared = QuickLookController()
    var previewURL: URL?

    func preview(url: URL) {
        self.previewURL = url
        if let panel = QLPreviewPanel.shared() {
            if panel.isVisible {
                panel.reloadData()
            } else {
                panel.dataSource = self
                panel.makeKeyAndOrderFront(nil)
            }
        }
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        return previewURL != nil ? 1 : 0
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        return previewURL as NSURL?
    }
}

extension View {
    func onDoubleClick(perform action: @escaping () -> Void) -> some View {
        self.background(DoubleClickHandler(action: action))
    }
}

private struct DoubleClickHandler: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.setupMonitor(for: view, action: action)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.action = action
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    class Coordinator {
        var monitor: Any?
        var action: (() -> Void)?

        func setupMonitor(for view: NSView, action: @escaping () -> Void) {
            self.action = action
            monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak view] event in
                guard let view = view,
                      let window = view.window,
                      event.window == window,
                      event.clickCount == 2 else {
                    return event
                }
                
                let locationInView = view.convert(event.locationInWindow, from: nil)
                if view.bounds.contains(locationInView) {
                    DispatchQueue.main.async {
                        self.action?()
                    }
                }
                return event
            }
        }

        deinit {
            if let monitor = monitor {
                NSEvent.removeMonitor(monitor)
            }
        }
    }
}

