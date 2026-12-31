import SwiftUI
import Photos

struct EditorView: View {
    let item: RawItem
    let allItems: [RawItem]

    @State private var settings = DevelopSettings()
    @State private var preview: UIImage?
    @State private var showBefore = false
    @State private var busy = false
    @State private var message: String?
    @State private var shareURLs: [URL] = []
    @State private var showShare = false
    @State private var exportFormat: RawEngine.ExportFormat = .jpeg
    @State private var renderTask: Task<Void, Never>?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                previewArea
                presets
                adjustments
                cropSection
                metadataSection
                exportSection
            }
            .padding()
        }
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(showBefore ? "Après" : "Avant") { showBefore.toggle() }
            }
        }
        .overlay { if busy { ProgressView("Développement…").padding().background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14)) } }
        .task { await render() }
        .onChange(of: settings) { _, _ in scheduleRender() }
        .sheet(isPresented: $showShare) { ShareSheet(urls: shareURLs) }
        .alert("RAW Studio", isPresented: Binding(get: { message != nil },
                                                 set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(message ?? "") }
    }

    private var previewArea: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16).fill(.black.opacity(0.85))
            if showBefore, let thumb = item.thumbnail {
                Image(uiImage: thumb).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                VStack { Spacer(); Text(item.kind == .raw ? "Aperçu intégré au RAW" : "Photo d'origine").font(.caption.bold())
                    .padding(6).background(.thinMaterial, in: Capsule()).padding(.bottom, 10) }
            } else if let preview {
                Image(uiImage: preview).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 16))
            } else if let thumb = item.thumbnail {
                Image(uiImage: thumb).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 16))
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "photo").font(.largeTitle).foregroundStyle(.secondary)
                    Text(item.error ?? "Aperçu en cours de développement…")
                        .font(.callout).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).padding(.horizontal)
                }
                .frame(minHeight: 240)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var presets: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Styles").font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(DevelopSettings.presets, id: \.0) { name, preset in
                        Button(name) {
                            var next = preset
                            next.cropRatio = settings.cropRatio
                            next.cropInset = settings.cropInset
                            next.rotation = settings.rotation
                            next.quality = settings.quality
                            settings = next
                        }
                        .buttonStyle(.bordered)
                    }
                    Button("Réinitialiser", role: .destructive) { settings = DevelopSettings() }
                        .buttonStyle(.bordered)
                }
            }
        }
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>,
                        format: String = "%.0f") -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: format, value.wrappedValue))
                    .foregroundStyle(.secondary).monospacedDigit()
            }
            .font(.callout)
            Slider(value: value, in: range)
        }
    }

    private var adjustments: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Développement").font(.headline)
            slider("Exposition (EV)", value: $settings.exposure, range: -3...3, format: "%+.2f")
            slider("Température", value: $settings.temperature, range: -100...100)
            slider("Teinte", value: $settings.tint, range: -100...100)
            slider("Contraste", value: $settings.contrast, range: -100...100)
            slider("Saturation", value: $settings.saturation, range: -100...100)
            slider("Vibrance", value: $settings.vibrance, range: -100...100)
            slider("Hautes lumières", value: $settings.highlights, range: -100...100)
            slider("Ombres", value: $settings.shadows, range: -100...100)
            slider("Netteté", value: $settings.sharpness, range: 0...100)
            Toggle("Noir et blanc", isOn: $settings.monochrome)
            if item.kind == .raw {
                Toggle("Récupération des hautes lumières", isOn: $settings.highlightRecovery)
                Picker("Qualité de dématriçage", selection: $settings.quality) {
                    Text("Rapide").tag(0); Text("Standard").tag(1)
                    Text("Haute").tag(2); Text("Maximale").tag(3)
                }
                Picker("Réduction du bruit", selection: $settings.noiseReduction) {
                    Text("Aucune").tag(0); Text("Légère").tag(1); Text("Forte").tag(2)
                }
            }
        }
        .padding()
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 16))
    }

    private var cropSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Recadrage").font(.headline)
            Picker("Format", selection: $settings.cropRatio) {
                ForEach(["Original", "1:1", "4:3", "3:2", "16:9", "4:5", "9:16"], id: \.self) {
                    Text($0).tag($0)
                }
            }
            .pickerStyle(.segmented)
            slider("Resserrement (%)", value: $settings.cropInset, range: 0...40)
            HStack {
                Button { settings.rotation -= 1 } label: {
                    Label("Pivoter à gauche", systemImage: "rotate.left")
                }
                Spacer()
                Button { settings.rotation += 1 } label: {
                    Label("Pivoter à droite", systemImage: "rotate.right")
                }
            }
            .buttonStyle(.bordered)
        }
        .padding()
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder
    private var metadataSection: some View {
        if let m = item.metadata {
            VStack(alignment: .leading, spacing: 6) {
                Text("Métadonnées").font(.headline)
                row("Boîtier", m.cameraName)
                if !m.lens.isEmpty { row("Objectif", m.lens) }
                row("Dimensions", "\(m.width)×\(m.height) px (capteur \(m.rawWidth)×\(m.rawHeight))")
                row("ISO", m.iso > 0 ? "\(Int(m.iso))" : "—")
                row("Vitesse", m.shutterText)
                row("Ouverture", m.aperture > 0 ? "f/\(String(format: "%.1f", m.aperture))" : "—")
                row("Focale", m.focalLength > 0 ? "\(Int(m.focalLength)) mm" : "—")
                if m.focalLength35 > 0 { row("Équivalent 24×36", "\(Int(m.focalLength35)) mm") }
                row("Date", m.dateText)
                if m.hasGPS {
                    row("GPS", String(format: "%.5f, %.5f", m.latitude, m.longitude))
                }
                if !m.software.isEmpty { row("Logiciel", m.software) }
            }
            .padding()
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).multilineTextAlignment(.trailing)
        }
        .font(.callout)
    }

    private var exportSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Export").font(.headline)
            Picker("Format", selection: $exportFormat) {
                ForEach(RawEngine.ExportFormat.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            Button { exportCurrent(fullResolution: true) } label: {
                Label("Exporter en pleine résolution", systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            Button { saveToPhotos() } label: {
                Label("Enregistrer dans Photos", systemImage: "photo.badge.plus")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            if allItems.count > 1 {
                Button { exportBatch() } label: {
                    Label("Exporter le lot (\(allItems.count) fichiers, mêmes réglages)",
                          systemImage: "square.stack.3d.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            Text("Export séparé, suffixe _developpe. L'original n'est jamais écrasé.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding()
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 16))
    }

    private func scheduleRender() {
        renderTask?.cancel()
        renderTask = Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            if Task.isCancelled { return }
            await render()
        }
    }

    private func render() async {
        guard item.isSupported else {
            if preview == nil { message = item.error ?? "Format non pris en charge." }
            return
        }
        let url = item.url
        let current = settings
        let image = await Task.detached(priority: .userInitiated) {
            try? RawEngine.develop(url: url, settings: current, halfSize: true)
        }.value
        if let image { preview = image }
        else if preview == nil { message = item.error ?? "Développement de l'aperçu impossible." }
    }

    private func exportCurrent(fullResolution: Bool) {
        busy = true
        let url = item.url, name = item.name, current = settings, format = exportFormat
        Task.detached(priority: .userInitiated) {
            do {
                let image = try RawEngine.develop(url: url, settings: current,
                                                  halfSize: !fullResolution)
                let dest = try RawEngine.export(image: image, sourceName: name, format: format)
                await MainActor.run {
                    busy = false; shareURLs = [dest]; showShare = true
                }
            } catch {
                await MainActor.run { busy = false; message = error.localizedDescription }
            }
        }
    }

    private func saveToPhotos() {
        busy = true
        let url = item.url, current = settings
        Task.detached(priority: .userInitiated) {
            do {
                let image = try RawEngine.develop(url: url, settings: current, halfSize: false)
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAsset(from: image)
                }
                await MainActor.run { busy = false; message = "Photo développée enregistrée dans Photos." }
            } catch {
                await MainActor.run { busy = false; message = error.localizedDescription }
            }
        }
    }

    private func exportBatch() {
        busy = true
        let targets = allItems, current = settings, format = exportFormat
        Task.detached(priority: .userInitiated) {
            var done: [URL] = []
            var failures: [String] = []
            for target in targets {
                do {
                    let image = try RawEngine.develop(url: target.url, settings: current, halfSize: false)
                    done.append(try RawEngine.export(image: image, sourceName: target.name, format: format))
                } catch {
                    failures.append("\(target.name) : \(error.localizedDescription)")
                }
            }
            await MainActor.run {
                busy = false
                if done.isEmpty {
                    message = failures.joined(separator: "\n")
                } else {
                    shareURLs = done; showShare = true
                    if !failures.isEmpty {
                        message = "\(done.count) export(s) réussi(s).\n" + failures.joined(separator: "\n")
                    }
                }
            }
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let urls: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: urls, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
