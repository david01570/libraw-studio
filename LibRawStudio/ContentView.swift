import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct ContentView: View {
    @State private var items: [RawItem] = []
    @State private var selected: RawItem?
    @State private var showImporter = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var message: String?
    @State private var busy = false
    @State private var busyText = "Import…"
    @State private var showCamera = false
    @AppStorage("autoOnImport") private var autoOnImport = true

    var body: some View {
        NavigationStack {
            Group {
                if items.isEmpty {
                    emptyState
                } else {
                    List {
                        Section("Photos (\(items.count))") {
                            ForEach(items) { item in
                                Button { selected = item } label: { row(item) }
                                    .buttonStyle(.plain)
                            }
                            .onDelete { items.remove(atOffsets: $0) }
                        }
                        Section {
                            Text("Les originaux importés sont copiés dans l'app et ne sont jamais modifiés. Les exports partent dans Documents/Exports avec le suffixe _developpe.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("RAW Studio")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink { AboutView() } label: { Image(systemName: "info.circle") }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { showCamera = true } label: { Image(systemName: "camera") }
                    PhotosPicker(selection: $photoItems, maxSelectionCount: 50,
                                 matching: .images) {
                        Image(systemName: "photo.on.rectangle")
                    }
                    Button { showImporter = true } label: { Image(systemName: "folder.badge.plus") }
                }
            }
            .overlay { if busy { ProgressView(busyText).padding().background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14)) } }
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: [.image, .data],
                          allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls): importURLs(urls)
                case .failure(let error): message = error.localizedDescription
                }
            }
            .onChange(of: photoItems) { _, newItems in
                guard !newItems.isEmpty else { return }
                Task { await importPhotos(newItems); photoItems = [] }
            }
            .sheet(isPresented: $showCamera) {
                CameraPicker { data in
                    showCamera = false
                    if let data { importCaptured(data) }
                }
                .ignoresSafeArea()
            }
            .navigationDestination(item: $selected) { item in
                EditorView(item: item, allItems: items)
            }
            .alert("RAW Studio", isPresented: Binding(get: { message != nil },
                                                     set: { if !$0 { message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(message ?? "") }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 18) {
            Image(systemName: "camera.aperture")
                .font(.system(size: 64)).foregroundStyle(.teal)
            Text("Développement RAW et photos")
                .font(.title2.bold())
            Text("Prends une photo ou ouvre des fichiers RAW (DNG, CR2, CR3, NEF, ARW, RAF, ORF, RW2…) ou des photos normales JPEG, HEIC et PNG. Aperçu, métadonnées, exposition, balance des blancs, recadrage, export JPEG, TIFF ou PNG, en lot si tu veux. À l'import, l'app analyse chaque photo et applique elle-même les meilleurs réglages, un par un, contre-jour compris.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button { showCamera = true } label: {
                Label("Prendre une photo, auto contre-jour", systemImage: "camera")
                    .font(.headline).padding(.horizontal, 8)
            }
            .buttonStyle(.borderedProminent)
            Button { showImporter = true } label: {
                Label("Ouvrir des photos", systemImage: "folder.badge.plus")
                    .font(.headline).padding(.horizontal, 8)
            }
            .buttonStyle(.bordered)
            Text("Moteur LibRaw \(LibRawBridge.version()) intégré. L'original n'est jamais écrasé.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(28)
    }

    private func row(_ item: RawItem) -> some View {
        HStack(spacing: 12) {
            if let thumb = item.thumbnail {
                Image(uiImage: thumb).resizable().scaledToFill()
                    .frame(width: 64, height: 48).clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                RoundedRectangle(cornerRadius: 8).fill(.quaternary)
                    .frame(width: 64, height: 48)
                    .overlay { Image(systemName: "photo").foregroundStyle(.secondary) }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(.headline).lineLimit(1)
                Text((item.kind == .raw ? "RAW · LibRaw" : item.kind == .image ? "Photo" : "Non pris en charge")
                     + (item.autoSettings != nil ? " · Auto appliqué" : ""))
                    .font(.caption2).foregroundStyle(.secondary)
                if let summary = item.autoSummary {
                    Text(summary).font(.caption2).foregroundStyle(.teal)
                }
                if let m = item.metadata {
                    Text("\(m.cameraName) · \(m.width)×\(m.height)")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("ISO \(Int(m.iso)) · \(m.shutterText) · f/\(String(format: "%.1f", m.aperture)) · \(Int(m.focalLength)) mm")
                        .font(.caption).foregroundStyle(.secondary)
                } else if let error = item.error {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
    }


    private func importCaptured(_ data: Data) {
        busy = true
        busyText = "Photo prise : analyse automatique…"
        let auto = autoOnImport
        Task.detached(priority: .userInitiated) {
            do {
                let ext = RawEngine.extensionForData(data, fallback: "jpg")
                let stamp = Int(Date().timeIntervalSince1970)
                let url = try RawEngine.importData(data, name: "photo-\(stamp).\(ext)")
                var item = RawEngine.inspect(url)
                if auto, item.isSupported,
                   let (analysis, settings) = try? AutoEngine.analyzeAndSettings(
                    url: url, base: DevelopSettings(), iso: item.metadata?.iso ?? 0, focalLength: item.metadata?.focalLength ?? 0, aperture: item.metadata?.aperture ?? 0, hasLensInfo: !(item.metadata?.lens.isEmpty ?? true)) {
                    item.autoSettings = settings
                    item.autoSummary = analysis.diagnostic
                }
                let final = item
                await MainActor.run {
                    items.append(final)
                    busy = false
                    busyText = "Import…"
                    if final.isSupported { selected = final }
                    else if let error = final.error { message = error }
                }
            } catch {
                await MainActor.run {
                    busy = false
                    busyText = "Import…"
                    message = error.localizedDescription
                }
            }
        }
    }

    private func importURLs(_ urls: [URL]) {
        busy = true
        let auto = autoOnImport
        Task { @MainActor in
            var imported: [RawItem] = []
            var failures: [String] = []
            for (index, url) in urls.enumerated() {
                busyText = auto
                    ? "Photo \(index + 1)/\(urls.count) : import, analyse, réglages auto…"
                    : "Photo \(index + 1)/\(urls.count) : import…"
                let outcome: Result<RawItem, Error> = await Task.detached(priority: .userInitiated) {
                    do {
                        let copy = try RawEngine.importCopy(from: url)
                        var item = RawEngine.inspect(copy)
                        if auto, item.isSupported,
                           let (analysis, settings) = try? AutoEngine.analyzeAndSettings(
                            url: copy, base: DevelopSettings(), iso: item.metadata?.iso ?? 0, focalLength: item.metadata?.focalLength ?? 0, aperture: item.metadata?.aperture ?? 0, hasLensInfo: !(item.metadata?.lens.isEmpty ?? true)) {
                            item.autoSettings = settings
                            item.autoSummary = analysis.diagnostic
                        }
                        return .success(item)
                    } catch { return .failure(error) }
                }.value
                switch outcome {
                case .success(let item): imported.append(item)
                case .failure(let error):
                    failures.append("\(url.lastPathComponent) : \(error.localizedDescription)")
                }
            }
            items.append(contentsOf: imported)
            busy = false
            busyText = "Import…"
            if true {
                if !failures.isEmpty { message = failures.joined(separator: "\n") }
                if imported.count == 1, let first = imported.first, first.isSupported {
                    selected = first
                } else if imported.count == 1, let error = imported.first?.error {
                    message = error
                }
            }
        }
    }

    private func importPhotos(_ picks: [PhotosPickerItem]) async {
        busy = true
        busyText = "Import…"
        var imported: [RawItem] = []
        var failures: [String] = []
        for (index, pick) in picks.enumerated() {
            busyText = autoOnImport
                ? "Photo \(index + 1)/\(picks.count) : import, analyse, réglages auto…"
                : "Photo \(index + 1)/\(picks.count) : import…"
            do {
                guard let data = try await pick.loadTransferable(type: Data.self), !data.isEmpty else {
                    failures.append("Photo \(index + 1) : données introuvables, peut-être pas encore téléchargée depuis iCloud.")
                    continue
                }
                // Vraie extension d'après le contenu : une photo normale
                // (HEIC/JPEG) ne doit jamais être renommée .dng ni passer
                // par LibRaw (crash de la 1.0).
                let announced = pick.supportedContentTypes.first?.preferredFilenameExtension ?? ""
                let ext = RawEngine.extensionForData(data, fallback: announced.lowercased())
                let name = "photo-\(index + 1).\(ext)"
                // Copie et inspection hors thread principal, une photo à
                // la fois pour borner la mémoire.
                let auto = autoOnImport
                let item = try await Task.detached(priority: .userInitiated) {
                    let url = try RawEngine.importData(data, name: name)
                    var inspected = RawEngine.inspect(url)
                    if auto, inspected.isSupported,
                       let (analysis, settings) = try? AutoEngine.analyzeAndSettings(
                        url: url, base: DevelopSettings(), iso: inspected.metadata?.iso ?? 0, focalLength: inspected.metadata?.focalLength ?? 0, aperture: inspected.metadata?.aperture ?? 0, hasLensInfo: !(inspected.metadata?.lens.isEmpty ?? true)) {
                        inspected.autoSettings = settings
                        inspected.autoSummary = analysis.diagnostic
                    }
                    return inspected
                }.value
                imported.append(item)
            } catch {
                failures.append("Photo \(index + 1) : \(error.localizedDescription)")
            }
        }
        items.append(contentsOf: imported)
        busy = false
        busyText = "Import…"
        if imported.isEmpty {
            message = failures.isEmpty
                ? "Aucune photo récupérée. Réessaie, ou passe par Fichiers."
                : failures.joined(separator: "\n")
        } else if imported.count == 1, let first = imported.first {
            if first.isSupported {
                selected = first
            } else if let error = first.error {
                message = error
            }
        } else if !failures.isEmpty {
            message = failures.joined(separator: "\n")
        }
    }
}

struct AboutView: View {
    @State private var search = ""
    private var cameras: [String] { LibRawBridge.supportedCameras() }
    private var filtered: [String] {
        search.isEmpty ? cameras : cameras.filter { $0.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        List {
            Section("À propos") {
                LabeledContent("App", value: "RAW Studio 1.4")
                LabeledContent("Moteur", value: "LibRaw \(LibRawBridge.version())")
                Text("Version améliorée et non officielle construite autour de LibRaw, bibliothèque libre de décodage RAW, double licence LGPL-2.1 ou CDDL-1.0. Le développement fin reste plus poussé dans darktable sur ordinateur ; ici, tout se fait sur l'iPhone, hors ligne.")
                    .font(.footnote).foregroundStyle(.secondary)
                Text("Aucun original n'est modifié : import en copie, export séparé.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Boîtiers reconnus par LibRaw (\(cameras.count))") {
                ForEach(filtered, id: \.self) { Text($0).font(.callout) }
            }
        }
        .navigationTitle("À propos")
        .searchable(text: $search, prompt: "Chercher un boîtier")
    }
}


/// Prise de photo dans l'app : la photo part ensuite en analyse auto.
struct CameraPicker: UIViewControllerRepresentable {
    let onCapture: (Data?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCapture: onCapture) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera)
            ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        picker.allowsEditing = false
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onCapture: (Data?) -> Void
        init(onCapture: @escaping (Data?) -> Void) { self.onCapture = onCapture }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            let image = info[.originalImage] as? UIImage
            onCapture(image?.jpegData(compressionQuality: 0.95))
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onCapture(nil)
        }
    }
}
