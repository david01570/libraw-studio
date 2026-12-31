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

    var body: some View {
        NavigationStack {
            Group {
                if items.isEmpty {
                    emptyState
                } else {
                    List {
                        Section("Fichiers RAW (\(items.count))") {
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
                    PhotosPicker(selection: $photoItems, maxSelectionCount: 50,
                                 matching: .images) {
                        Image(systemName: "photo.on.rectangle")
                    }
                    Button { showImporter = true } label: { Image(systemName: "folder.badge.plus") }
                }
            }
            .overlay { if busy { ProgressView("Import…").padding().background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14)) } }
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
            Text("Développement RAW avec LibRaw")
                .font(.title2.bold())
            Text("Ouvre un ou plusieurs fichiers RAW : DNG, CR2, CR3, NEF, ARW, RAF, ORF, RW2 et bien d'autres. Aperçu intégré, métadonnées, exposition, balance des blancs, recadrage, export JPEG, TIFF ou PNG, en lot si tu veux.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button { showImporter = true } label: {
                Label("Ouvrir des fichiers RAW", systemImage: "folder.badge.plus")
                    .font(.headline).padding(.horizontal, 8)
            }
            .buttonStyle(.borderedProminent)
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

    private func importURLs(_ urls: [URL]) {
        busy = true
        Task.detached(priority: .userInitiated) {
            var imported: [RawItem] = []
            var failures: [String] = []
            for url in urls {
                do {
                    let copy = try RawEngine.importCopy(from: url)
                    imported.append(RawEngine.inspect(copy))
                } catch {
                    failures.append("\(url.lastPathComponent) : \(error.localizedDescription)")
                }
            }
            await MainActor.run {
                items.append(contentsOf: imported)
                busy = false
                if !failures.isEmpty { message = failures.joined(separator: "\n") }
                if imported.count == 1 { selected = imported.first }
            }
        }
    }

    private func importPhotos(_ picks: [PhotosPickerItem]) async {
        busy = true
        var imported: [RawItem] = []
        for (index, pick) in picks.enumerated() {
            if let data = try? await pick.loadTransferable(type: Data.self) {
                let name = "photo-\(index + 1).dng"
                if let url = try? RawEngine.importData(data, name: name) {
                    imported.append(RawEngine.inspect(url))
                }
            }
        }
        items.append(contentsOf: imported)
        busy = false
        if imported.isEmpty {
            message = "Aucune photo récupérée. Pour un vrai RAW, passe par Fichiers : Photos peut livrer un JPEG."
        } else if imported.count == 1 {
            selected = imported.first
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
                LabeledContent("App", value: "RAW Studio 1.0")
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
