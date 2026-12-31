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
    @State private var autoStatus: String?
    @State private var batchAuto = true
    @State private var autoReport: [String] = []
    @State private var preAutoSettings: DevelopSettings?
    @State private var lastAutoSettings: DevelopSettings?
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
                autoStatus = "Auto déjà appliqué à l'import. Touchez « Analyser… » pour le refaire un par un, depuis zéro."
                await render()
            } else if autoOnImport, item.isSupported {
                await runAuto()
            } else {
                await render()
            }
        }
        .onChange(of: settings) { _, _ in
            // Pendant l'auto, chaque étape rend l'aperçu elle-même :
            // ne pas lancer en plus des rendus concurrents qui se
            // marchent dessus et peuvent figer la progression.
            if !autoRunning { scheduleRender() }
        }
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
                Text("Auto professionnel, un par un").font(.headline)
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
            } else if let autoStatus {
                Text(autoStatus)
                    .font(.callout).foregroundStyle(.secondary)
            }
            // Jamais désactivé en silence : le clic produit toujours un
            // effet visible (progression immédiate ou message clair).
            // En 1.5, un état autoRunning resté bloqué ou une photo
            // déjà analysée donnaient l'impression que rien ne se passe.
            Button { startAuto() } label: {
                Label(autoRunning
                      ? "Analyse en cours…"
                      : "Analyser et appliquer tous les réglages pro, un par un",
                      systemImage: "wand.and.stars")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            if preAutoSettings != nil || lastAutoSettings != nil {
                HStack {
                    Button { undoAuto() } label: {
                        Label("Annuler l'auto", systemImage: "arrow.uturn.backward")
                    }
                    .disabled(preAutoSettings == nil || autoRunning)
                    Spacer()
                    Button { redoAuto() } label: {
                        Label("Refaire l'auto", systemImage: "arrow.uturn.forward")
                    }
                    .disabled(lastAutoSettings == nil || autoRunning)
                }
                .buttonStyle(.bordered)
                .font(.callout)
            }
            if !autoReport.isEmpty {
                DisclosureGroup("Rapport pro, réglage par réglage (\(autoReport.count))") {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(autoReport.enumerated()), id: \.offset) { _, line in
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.teal).font(.caption)
                                Text(line).font(.caption)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.callout)
            }
            Toggle("Appliquer automatiquement à l'import et à la prise de photo",
                   isOn: $autoOnImport)
                .font(.callout)
            Text("Comme un professionnel : objectif, distorsion, vignettage, aberration chromatique, exposition, hautes lumières, halo du soleil, ombres, balances, courbes RVB, contraste, clarté, texture, déhaze, HSL par couleur, bruit luminance et couleur, netteté masquée, grain, horizon et recadrage, calculés depuis l'analyse et appliqués un par un. Valeurs affichées, curseurs modifiables, avant/après en haut à droite.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding()
        .background(.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
    }

    /// Clic sur « Analyser… » : effet visible immédiat, sur le thread
    /// principal, avant même de lancer la tâche d'analyse.
    @MainActor
    private func startAuto() {
        if autoRunning {
            message = "Analyse déjà en cours, laisse-la finir : la progression est affichée au-dessus du bouton."
            return
        }
        guard item.isSupported else {
            message = item.error ?? "Cette photo n'est pas prise en charge : analyse impossible."
            return
        }
        autoRunning = true
        autoProgress = 0.02
        autoStep = "Analyse de la photo…"
        autoStatus = nil
        Task { @MainActor in await runAuto() }
    }

    /// Analyse puis application réglage par réglage, visible étape par étape.
    /// Tout l'état d'interface est touché sur le thread principal : en 1.5,
    /// des mutations d'état hors thread principal pouvaient laisser le
    /// bouton apparemment actif alors que l'auto était bloqué, et le clic
    /// ne produisait alors aucun effet visible.
    @MainActor
    private func runAuto() async {
        guard item.isSupported else {
            autoRunning = false
            autoStep = nil
            autoProgress = 0
            message = item.error ?? "Cette photo n'est pas prise en charge : analyse impossible."
            return
        }
        autoRunning = true
        autoProgress = 0.03
        autoStep = "Analyse de la photo : histogramme, contre-jour, soleil et halo, hautes lumières, ombres…"
        autoStatus = nil
        let url = item.url
        // Refaire l'auto repart d'une base neutre (cadrage conservé) :
        // sur une photo déjà analysée, les réglages se voient alors
        // se poser un par un au lieu de rester identiques à l'écran.
        var base = DevelopSettings()
        base.cropRatio = settings.cropRatio
        base.cropInset = settings.cropInset
        base.rotation = settings.rotation
        base.quality = settings.quality
        let iso = item.metadata?.iso ?? 0
        let focal = item.metadata?.focalLength ?? 0
        let aperture = item.metadata?.aperture ?? 0
        let hasLens = !(item.metadata?.lens.isEmpty ?? true)
        preAutoSettings = settings
        autoReport = []
        // Erreur remontée telle quelle, jamais avalée en silence.
        let result: Result<(PhotoAnalysis, DevelopSettings), Error> =
            await Task.detached(priority: .userInitiated) {
                Result {
                    try AutoEngine.analyzeAndSettings(url: url, base: base, iso: iso,
                                                      focalLength: focal, aperture: aperture,
                                                      hasLensInfo: hasLens)
                }
            }.value
        let found: PhotoAnalysis
        let target: DevelopSettings
        switch result {
        case .failure(let error):
            autoRunning = false
            autoStep = nil
            autoProgress = 0
            autoStatus = "Analyse impossible sur cette photo."
            message = "Analyse automatique impossible : \(error.localizedDescription)"
            await render()
            return
        case .success(let pair):
            found = pair.0
            target = pair.1
        }
        // Repartir visiblement de zéro avant de poser les réglages.
        settings = base
        await render()
        analysis = found
        autoStep = found.diagnostic
        autoProgress = 0.12
        try? await Task.sleep(nanoseconds: 450_000_000)

        // Application un par un, comme un professionnel : chaque réglage
        // se pose dans l'ordre du métier, avec son diagnostic et sa
        // valeur, l'aperçu se met à jour, puis on passe au suivant.
        func v(_ x: Double) -> String { String(format: "%+.0f", x) }
        let steps: [(String, String, (inout DevelopSettings) -> Void)] = [
            ("Correction d'objectif", "objectif \(hasLens ? "reconnu" : "estimé"), focale \(focal > 0 ? "\(Int(focal)) mm" : "inconnue") → \(v(target.lensCorrection))",
             { $0.lensCorrection = target.lensCorrection }),
            ("Distorsion", "géométrie \(v(target.distortion))", { $0.distortion = target.distortion }),
            ("Vignettage", "coins \(Int(found.vignetteScore * 100)) % plus sombres → correction \(v(target.vignetting))",
             { $0.vignetting = target.vignetting }),
            ("Aberration chromatique", "franges des bords durs → \(v(target.chromaticAberration))",
             { $0.chromaticAberration = target.chromaticAberration }),
            ("Exposition", "médiane \(Int(found.medianLuminance * 100)) % → \(String(format: "%+.2f", target.exposure)) EV",
             { $0.exposure = target.exposure }),
            ("Récupération des hautes lumières", "\(Int(found.clippedHighlights * 100)) % cramées → \(v(target.highlights))",
             { $0.highlights = target.highlights; $0.highlightRecovery = true }),
            ("Halo du soleil", found.sunDetected
                ? "soleil détecté, couronne \(Int(found.sunHaloScore * 100)) % → réduction locale \(v(target.sunHalo)), ciel récupéré"
                : "aucun halo net détecté → 0, curseur manuel disponible",
             { $0.sunHalo = target.sunHalo; $0.sunCenterX = target.sunCenterX
               $0.sunCenterY = target.sunCenterY; $0.sunRadius = target.sunRadius
               $0.sunHaloRadius = target.sunHaloRadius }),
            ("Débouchage des ombres", "\(Int(found.clippedShadows * 100)) % bouchées → \(v(target.shadows))",
             { $0.shadows = target.shadows }),
            ("Balance des blancs : température", "dominante mesurée sur les neutres → \(v(target.temperature))",
             { $0.temperature = target.temperature }),
            ("Balance des blancs : teinte", "axe vert/magenta → \(v(target.tint))",
             { $0.tint = target.tint }),
            ("Balance des noirs", "point noir \(v(target.blackPoint))", { $0.blackPoint = target.blackPoint }),
            ("Point blanc", "point blanc \(v(target.whitePoint))", { $0.whitePoint = target.whitePoint }),
            ("Tons moyens", "tons moyens \(v(target.midtones))", { $0.midtones = target.midtones }),
            ("Gamma", "gamma \(v(target.gamma))", { $0.gamma = target.gamma }),
            ("Courbe générale", "dynamique \(Int(found.dynamicRange * 100)) % → courbe \(v(target.curve))",
             { $0.curve = target.curve }),
            ("Courbe par canal RVB", "rouge \(v(target.curveRed)), vert \(v(target.curveGreen)), bleu \(v(target.curveBlue))",
             { $0.curveRed = target.curveRed; $0.curveGreen = target.curveGreen; $0.curveBlue = target.curveBlue }),
            ("Contraste", "contraste \(v(target.contrast))", { $0.contrast = target.contrast }),
            ("Clarté, ça pique", "contraste local \(v(target.clarity))", { $0.clarity = target.clarity }),
            ("Texture", "détail fin \(v(target.texture))\(found.skinWeight > 0.10 ? ", peau protégée" : "")",
             { $0.texture = target.texture }),
            ("Déhaze, anti-voile", "voile \(Int(found.hazeScore * 100)) % → \(v(target.dehaze))",
             { $0.dehaze = target.dehaze }),
            ("Vibrance", "vibrance \(v(target.vibrance))", { $0.vibrance = target.vibrance }),
            ("Saturation globale", "saturation moyenne \(Int(found.meanSaturation * 100)) % → \(v(target.saturation))",
             { $0.saturation = target.saturation }),
            ("HSL rouge", "teinte \(v(target.hueRed)), saturation \(v(target.satRed)), luminance \(v(target.lumRed))",
             { $0.hueRed = target.hueRed; $0.satRed = target.satRed; $0.lumRed = target.lumRed }),
            ("HSL orange", "teinte \(v(target.hueOrange)), saturation \(v(target.satOrange)), luminance \(v(target.lumOrange))",
             { $0.hueOrange = target.hueOrange; $0.satOrange = target.satOrange; $0.lumOrange = target.lumOrange }),
            ("HSL jaune", "teinte \(v(target.hueYellow)), saturation \(v(target.satYellow)), luminance \(v(target.lumYellow))",
             { $0.hueYellow = target.hueYellow; $0.satYellow = target.satYellow; $0.lumYellow = target.lumYellow }),
            ("HSL vert", "teinte \(v(target.hueGreen)), saturation \(v(target.satGreen)), luminance \(v(target.lumGreen))",
             { $0.hueGreen = target.hueGreen; $0.satGreen = target.satGreen; $0.lumGreen = target.lumGreen }),
            ("HSL bleu", "teinte \(v(target.hueBlue)), saturation \(v(target.satBlue)), luminance \(v(target.lumBlue))",
             { $0.hueBlue = target.hueBlue; $0.satBlue = target.satBlue; $0.lumBlue = target.lumBlue }),
            ("HSL magenta", "teinte \(v(target.hueMagenta)), saturation \(v(target.satMagenta)), luminance \(v(target.lumMagenta))",
             { $0.hueMagenta = target.hueMagenta; $0.satMagenta = target.satMagenta; $0.lumMagenta = target.lumMagenta }),
            ("Teinte globale", "teinte \(v(target.hue))°", { $0.hue = target.hue }),
            ("Noir et blanc si adapté", target.monochrome ? "photo quasi monochrome : noir et blanc appliqué" : "couleur conservée",
             { $0.monochrome = target.monochrome }),
            ("Bruit luminance", "ISO \(Int(iso)), bruit mesuré → \(v(target.noiseLuminance))",
             { $0.noiseLuminance = target.noiseLuminance; $0.denoise = target.denoise; $0.noiseReduction = target.noiseReduction }),
            ("Bruit couleur", "chroma → \(v(target.noiseColor))", { $0.noiseColor = target.noiseColor }),
            ("Netteté et masquage", "netteté \(v(target.sharpness)), masquage \(v(target.sharpenMasking))",
             { $0.sharpness = target.sharpness; $0.sharpenMasking = target.sharpenMasking; $0.quality = target.quality }),
            ("Grain si adapté", target.grain > 0 ? "grain argentique \(v(target.grain))" : "pas de grain, photo propre",
             { $0.grain = target.grain }),
            ("Redressement de l'horizon", target.straighten != 0
                ? "penchaison \(String(format: "%.1f", found.tiltDegrees))° → correction \(String(format: "%+.1f", target.straighten))°"
                : "horizon déjà droit",
             { $0.straighten = target.straighten }),
            ("Recadrage suggéré", target.cropInset > base.cropInset
                ? "resserrement \(v(target.cropInset)) % pour absorber le redressement"
                : "cadrage d'origine conservé",
             { $0.cropInset = target.cropInset })
        ]
        for (index, step) in steps.enumerated() {
            if Task.isCancelled {
                autoRunning = false
                autoStep = nil
                autoProgress = 0
                autoStatus = "Analyse interrompue à l'étape \(index + 1)/\(steps.count). Touchez « Analyser… » pour recommencer."
                return
            }
            autoStep = "Réglage \(index + 1)/\(steps.count) : \(step.0) — \(step.1)"
            var next = settings
            step.2(&next)
            settings = next
            autoReport.append("\(index + 1). \(step.0) : \(step.1)")
            autoProgress = 0.12 + 0.88 * Double(index + 1) / Double(steps.count)
            await render()
            try? await Task.sleep(nanoseconds: 130_000_000)
        }
        lastAutoSettings = settings
        autoStep = "Terminé : \(found.diagnostic). Curseurs modifiables ci-dessous."
        autoProgress = 1
        try? await Task.sleep(nanoseconds: 600_000_000)
        autoRunning = false
        autoStep = nil
        autoProgress = 0
        autoStatus = "Terminé : \(found.diagnostic). Curseurs modifiables ci-dessous, ou touchez « Analyser… » pour refaire."
    }

    @MainActor
    private func undoAuto() {
        guard let pre = preAutoSettings else {
            message = "Rien à annuler : aucun auto à défaire."
            return
        }
        lastAutoSettings = settings
        settings = pre
        preAutoSettings = nil
        autoStatus = "Auto annulé, réglages d'avant restaurés."
        scheduleRender()
    }

    @MainActor
    private func redoAuto() {
        guard let last = lastAutoSettings else {
            message = "Rien à refaire : lance d'abord une analyse."
            return
        }
        preAutoSettings = settings
        settings = last
        autoStatus = "Auto refait : réglages automatiques réappliqués."
        scheduleRender()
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
            slider("Halo du soleil", value: $settings.sunHalo, range: 0...100)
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
            DisclosureGroup("Objectif et géométrie") {
                slider("Correction d'objectif", value: $settings.lensCorrection, range: 0...100)
                slider("Distorsion", value: $settings.distortion, range: -100...100)
                slider("Vignettage", value: $settings.vignetting, range: -100...100)
                slider("Aberration chromatique", value: $settings.chromaticAberration, range: 0...100)
                slider("Redressement horizon (°)", value: $settings.straighten, range: -10...10, format: "%+.1f")
            }
            DisclosureGroup("Texture, déhaze, courbes RVB") {
                slider("Texture", value: $settings.texture, range: -100...100)
                slider("Déhaze (anti-voile)", value: $settings.dehaze, range: -100...100)
                slider("Courbe rouge", value: $settings.curveRed, range: -100...100)
                slider("Courbe verte", value: $settings.curveGreen, range: -100...100)
                slider("Courbe bleue", value: $settings.curveBlue, range: -100...100)
            }
            DisclosureGroup("HSL par couleur (teinte / saturation / luminance)") {
                Group {
                    slider("Rouge teinte", value: $settings.hueRed, range: -100...100)
                    slider("Rouge saturation", value: $settings.satRed, range: -100...100)
                    slider("Rouge luminance", value: $settings.lumRed, range: -100...100)
                    slider("Orange teinte", value: $settings.hueOrange, range: -100...100)
                    slider("Orange saturation", value: $settings.satOrange, range: -100...100)
                    slider("Orange luminance", value: $settings.lumOrange, range: -100...100)
                    slider("Jaune teinte", value: $settings.hueYellow, range: -100...100)
                    slider("Jaune saturation", value: $settings.satYellow, range: -100...100)
                    slider("Jaune luminance", value: $settings.lumYellow, range: -100...100)
                }
                Group {
                    slider("Vert teinte", value: $settings.hueGreen, range: -100...100)
                    slider("Vert saturation", value: $settings.satGreen, range: -100...100)
                    slider("Vert luminance", value: $settings.lumGreen, range: -100...100)
                    slider("Bleu teinte", value: $settings.hueBlue, range: -100...100)
                    slider("Bleu saturation", value: $settings.satBlue, range: -100...100)
                    slider("Bleu luminance", value: $settings.lumBlue, range: -100...100)
                    slider("Magenta teinte", value: $settings.hueMagenta, range: -100...100)
                    slider("Magenta saturation", value: $settings.satMagenta, range: -100...100)
                    slider("Magenta luminance", value: $settings.lumMagenta, range: -100...100)
                }
            }
            DisclosureGroup("Bruit, masquage, grain") {
                slider("Bruit luminance", value: $settings.noiseLuminance, range: 0...100)
                slider("Bruit couleur", value: $settings.noiseColor, range: 0...100)
                slider("Masquage de netteté", value: $settings.sharpenMasking, range: 0...100)
                slider("Grain argentique", value: $settings.grain, range: 0...100)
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

    /// Aperçu avec délai maximal : un développement lent ne doit jamais
    /// figer la progression de l'auto (impression que rien ne se passe).
    @MainActor
    private func render() async {
        guard item.isSupported else {
            if preview == nil { message = item.error ?? "Format non pris en charge." }
            return
        }
        let url = item.url
        let current = settings
        let image: UIImage? = await withTaskGroup(of: UIImage?.self) { group in
            group.addTask(priority: .userInitiated) {
                try? RawEngine.develop(url: url, settings: current, halfSize: true)
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        if let image { preview = image }
        else if preview == nil, !autoRunning {
            message = item.error ?? "Développement de l'aperçu impossible."
        }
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
                                url: target.url, base: current, iso: target.metadata?.iso ?? 0,
                                focalLength: target.metadata?.focalLength ?? 0,
                                aperture: target.metadata?.aperture ?? 0,
                                hasLensInfo: !(target.metadata?.lens.isEmpty ?? true)) {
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
