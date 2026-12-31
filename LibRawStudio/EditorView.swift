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
    @State private var analysis: PhotoAnalysis?
    @State private var autoStep: String?
    @State private var autoProgress: Double = 0
    @State private var autoRunning = false
    @State private var batchAuto = true
    @State private var busyText = "Développement…"
    @AppStorage("autoOnImport") private var autoOnImport = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                previewArea
                autoSection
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
        .overlay { if busy { ProgressView(busyText).padding().background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14)) } }
        .task {
            if let auto = item.autoSettings {
                settings = auto
                await render()
            } else if autoOnImport, item.isSupported {
                await runAuto()
            } else {
                await render()
            }
        }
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


    private var autoSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Auto contre-jour").font(.headline)
                Spacer()
                if let analysis {
                    Text(analysis.diagnostic).font(.caption)
                        .foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                }
            }
            if autoRunning {
                ProgressView(value: autoProgress)
                Text(autoStep ?? "Analyse de la photo…")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Button { Task { await runAuto() } } label: {
                Label("Analyser et appliquer les meilleurs réglages, un par un",
                      systemImage: "wand.and.stars")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(autoRunning || !item.isSupported)
            Toggle("Appliquer automatiquement à l'import et à la prise de photo",
                   isOn: $autoOnImport)
                .font(.callout)
            Text("L'app analyse histogramme, contre-jour, hautes lumières, ombres, balance des blancs, bruit et netteté, puis applique chaque réglage fin un par un. Les curseurs restent modifiables ensuite, avant/après en haut à droite.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding()
        .background(.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
    }

    /// Analyse puis application réglage par réglage, visible étape par étape.
    private func runAuto() async {
        guard item.isSupported, !autoRunning else { return }
        autoRunning = true
        autoProgress = 0.03
        autoStep = "Analyse de la photo : histogramme, contre-jour, hautes lumières, ombres…"
        let url = item.url
        let base = settings
        let iso = item.metadata?.iso ?? 0
        let result = await Task.detached(priority: .userInitiated) {
            try? AutoEngine.analyzeAndSettings(url: url, base: base, iso: iso)
        }.value
        guard let (found, target) = result else {
            autoRunning = false
            autoStep = nil
            message = "Analyse automatique impossible sur cette photo."
            await render()
            return
        }
        analysis = found
        autoStep = found.diagnostic
        autoProgress = 0.12
        try? await Task.sleep(nanoseconds: 450_000_000)

        // Application un par un, aux petits oignons : chaque réglage se
        // pose, l'aperçu se met à jour, puis on passe au suivant.
        let steps: [(String, (inout DevelopSettings) -> Void)] = [
            ("Exposition", { $0.exposure = target.exposure }),
            ("Récupération des hautes lumières", { $0.highlights = target.highlights; $0.highlightRecovery = true }),
            ("Débouchage des ombres", { $0.shadows = target.shadows }),
            ("Balance des blancs : température", { $0.temperature = target.temperature }),
            ("Balance des blancs : teinte", { $0.tint = target.tint }),
            ("Balance des noirs", { $0.blackPoint = target.blackPoint }),
            ("Balance des blancs : point blanc", { $0.whitePoint = target.whitePoint }),
            ("Tons moyens", { $0.midtones = target.midtones }),
            ("Gamma", { $0.gamma = target.gamma }),
            ("Courbe", { $0.curve = target.curve }),
            ("Contraste", { $0.contrast = target.contrast }),
            ("Clarté, ça pique", { $0.clarity = target.clarity }),
            ("Vibrance", { $0.vibrance = target.vibrance }),
            ("Saturation", { $0.saturation = target.saturation }),
            ("Saturation par couleur", {
                $0.satRed = target.satRed; $0.satOrange = target.satOrange
                $0.satYellow = target.satYellow; $0.satGreen = target.satGreen
                $0.satBlue = target.satBlue; $0.satMagenta = target.satMagenta
                $0.hue = target.hue
            }),
            ("Réduction du bruit", { $0.denoise = target.denoise; $0.noiseReduction = target.noiseReduction }),
            ("Netteté", { $0.sharpness = target.sharpness; $0.quality = target.quality })
        ]
        for (index, step) in steps.enumerated() {
            autoStep = "Réglage \(index + 1)/\(steps.count) : \(step.0)…"
            var next = settings
            step.1(&next)
            settings = next
            autoProgress = 0.12 + 0.88 * Double(index + 1) / Double(steps.count)
            await render()
            try? await Task.sleep(nanoseconds: 160_000_000)
        }
        autoStep = "Terminé : \(found.diagnostic). Curseurs modifiables ci-dessous."
        autoProgress = 1
        try? await Task.sleep(nanoseconds: 600_000_000)
        autoRunning = false
        autoStep = nil
        autoProgress = 0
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
            slider("Clarté (contraste local)", value: $settings.clarity, range: -100...100)
            slider("Balance des noirs", value: $settings.blackPoint, range: -100...100)
            slider("Point blanc", value: $settings.whitePoint, range: -100...100)
            slider("Tons moyens", value: $settings.midtones, range: -100...100)
            slider("Gamma", value: $settings.gamma, range: -100...100)
            slider("Courbe", value: $settings.curve, range: -100...100)
            slider("Teinte globale", value: $settings.hue, range: -180...180)
            slider("Réduction du bruit (finition)", value: $settings.denoise, range: 0...100)
            DisclosureGroup("Saturation par couleur") {
                slider("Rouge", value: $settings.satRed, range: -100...100)
                slider("Orange", value: $settings.satOrange, range: -100...100)
                slider("Jaune", value: $settings.satYellow, range: -100...100)
                slider("Vert", value: $settings.satGreen, range: -100...100)
                slider("Bleu", value: $settings.satBlue, range: -100...100)
                slider("Magenta", value: $settings.satMagenta, range: -100...100)
            }
            .font(.callout)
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
                Toggle("Auto par photo dans le lot (analyse un par un)", isOn: $batchAuto)
                    .font(.callout)
                Button { exportBatch() } label: {
                    Label("Exporter le lot (\(allItems.count) fichiers)",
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
        busyText = "Export du lot…"
        let targets = allItems, current = settings, format = exportFormat, auto = batchAuto
        Task { @MainActor in
            var done: [URL] = []
            var failures: [String] = []
            for (index, target) in targets.enumerated() {
                busyText = auto
                    ? "Photo \(index + 1)/\(targets.count) : analyse et réglages auto…"
                    : "Photo \(index + 1)/\(targets.count) : export…"
                let outcome: Result<URL, Error> = await Task.detached(priority: .userInitiated) {
                    do {
                        var use = current
                        if auto, target.isSupported {
                            if let saved = target.autoSettings {
                                use = saved
                            } else if let (_, autoSettings) = try? AutoEngine.analyzeAndSettings(
                                url: target.url, base: current, iso: target.metadata?.iso ?? 0) {
                                use = autoSettings
                            }
                        }
                        let image = try RawEngine.develop(url: target.url, settings: use, halfSize: false)
                        return .success(try RawEngine.export(image: image, sourceName: target.name, format: format))
                    } catch { return .failure(error) }
                }.value
                switch outcome {
                case .success(let url): done.append(url)
                case .failure(let error): failures.append("\(target.name) : \(error.localizedDescription)")
                }
            }
            busy = false
            busyText = "Développement…"
            if true {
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
