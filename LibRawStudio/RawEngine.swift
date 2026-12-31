import Foundation
import UIKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers

struct DevelopSettings: Codable, Equatable, Hashable {
    var exposure: Double = 0          // EV -3...+3
    var temperature: Double = 0       // -100...+100, 0 = boîtier
    var tint: Double = 0
    var contrast: Double = 0          // -100...+100
    var saturation: Double = 0
    var vibrance: Double = 0
    var highlights: Double = 0        // -100...+100
    var shadows: Double = 0
    var sharpness: Double = 0         // 0...100
    var noiseReduction: Int = 0       // LibRaw FBDD 0...2
    var quality: Int = 2              // 0 rapide ... 3 maximale
    var highlightRecovery: Bool = true
    var cropRatio: String = "Original"
    var cropInset: Double = 0         // 0...40 %
    var rotation: Int = 0             // quarts de tour
    var monochrome: Bool = false
    // Réglages fins 1.2 (auto contre-jour et manuel)
    var clarity: Double = 0           // contraste local, -100...+100
    var blackPoint: Double = 0        // balance des noirs
    var whitePoint: Double = 0        // balance des blancs (point blanc)
    var midtones: Double = 0          // tons moyens
    var gamma: Double = 0
    var curve: Double = 0             // courbe en S
    var hue: Double = 0               // teinte globale, degrés
    var denoise: Double = 0           // 0...100, photos normales et finition RAW
    var satRed: Double = 0
    var satOrange: Double = 0
    var satYellow: Double = 0
    var satGreen: Double = 0
    var satBlue: Double = 0
    var satMagenta: Double = 0
    // Réglages professionnels 1.3, tous automatiques un par un et manuels
    var lensCorrection: Double = 0    // 0...100, d'après objectif/focale
    var distortion: Double = 0        // -100...+100
    var vignetting: Double = 0        // correction du vignettage
    var chromaticAberration: Double = 0 // 0...100
    var texture: Double = 0           // détail fin -100...+100
    var dehaze: Double = 0            // anti-voile -100...+100
    var curveRed: Double = 0          // courbe par canal RVB
    var curveGreen: Double = 0
    var curveBlue: Double = 0
    var hueRed: Double = 0; var lumRed: Double = 0
    var hueOrange: Double = 0; var lumOrange: Double = 0
    var hueYellow: Double = 0; var lumYellow: Double = 0
    var hueGreen: Double = 0; var lumGreen: Double = 0
    var hueBlue: Double = 0; var lumBlue: Double = 0
    var hueMagenta: Double = 0; var lumMagenta: Double = 0
    var noiseLuminance: Double = 0    // 0...100
    var noiseColor: Double = 0        // 0...100
    var sharpenMasking: Double = 0    // 0...100, protège les zones unies
    var grain: Double = 0             // 0...100, si adapté
    var straighten: Double = 0        // redressement horizon, degrés -10...+10
    // Halo du soleil 1.4 : intensité manuelle/auto et géométrie détectée.
    var sunHalo: Double = 0           // 0...100, réduction du halo
    var sunCenterX: Double = 0.5      // 0...1, origine bas-gauche CoreImage
    var sunCenterY: Double = 0.65
    var sunRadius: Double = 0.045     // rayon du disque, fraction du petit côté
    var sunHaloRadius: Double = 0.24  // rayon de la couronne, fraction du petit côté

    static let naturel = DevelopSettings()
    static let punchy = DevelopSettings(contrast: 14, saturation: 16, vibrance: 12, sharpness: 28)
    static let portrait = DevelopSettings(contrast: -6, saturation: -8, vibrance: 6, shadows: 18, sharpness: 15)
    static let paysage = DevelopSettings(contrast: 10, saturation: 13, vibrance: 13, highlights: -14, shadows: 9, sharpness: 32)
    static let noirBlanc = DevelopSettings(contrast: 28, sharpness: 40, monochrome: true)

    static let presets: [(String, DevelopSettings)] = [
        ("Naturel", .naturel), ("Punchy", .punchy), ("Portrait", .portrait),
        ("Paysage", .paysage), ("Noir et blanc", .noirBlanc)
    ]
}

enum PhotoKind: String, Hashable {
    case raw        // décodé par LibRaw
    case image      // JPEG / HEIC / PNG / TIFF… décodé par ImageIO, jamais par LibRaw
    case unsupported
}

struct RawItem: Identifiable, Hashable {
    let id = UUID()
    var url: URL
    var name: String { url.lastPathComponent }
    var kind: PhotoKind = .unsupported
    var metadata: LBRMetadata?
    var thumbnail: UIImage?
    var error: String?
    var autoSettings: DevelopSettings?
    var autoSummary: String?
    var isSupported: Bool { kind != .unsupported && error == nil }
}

enum RawEngine {
    static let rawExtensions: Set<String> = [
        "dng", "cr2", "cr3", "crw", "nef", "nrw", "arw", "srf", "sr2", "raf",
        "orf", "rw2", "pef", "srw", "x3f", "iiq", "3fr", "fff", "erf", "kdc",
        "dcr", "mos", "mrw", "rwl", "gpr", "bay", "cap", "eip", "mef",
        "obm", "pxn", "qtk", "raw", "rdc", "sti"
    ]
    static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "heic", "heif", "png", "tif", "tiff", "gif", "webp", "bmp"
    ]

    /// Garde-fous mémoire : au-delà, on refuse proprement au lieu de crasher.
    static let maxFileBytes: Int64 = 600 * 1024 * 1024
    static let maxPixels: Int64 = 120_000_000
    static let thumbnailMaxPixel = 512
    static let previewMaxPixel = 1600

    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    static var originalsDir: URL { documents.appendingPathComponent("Originaux", isDirectory: true) }
    static var exportsDir: URL { documents.appendingPathComponent("Exports", isDirectory: true) }

    private static func frenchError(_ message: String, code: Int = 10) -> NSError {
        NSError(domain: "RAWStudio", code: code,
                userInfo: [NSLocalizedDescriptionKey: message])
    }

    // MARK: - Détection du format réel (signature, pas le nom de fichier)
    //
    // Cause du crash 1.0 : une photo normale importée depuis Photos était
    // renommée « photo-1.dng » et envoyée à LibRaw. Un HEIC partage le
    // conteneur ISOBMFF du CR3 : LibRaw tentait de le parser comme un RAW.
    // Désormais on lit la signature du fichier et une photo normale ne
    // touche jamais LibRaw.

    static func sniffKind(of url: URL) -> PhotoKind {
        let ext = url.pathExtension.lowercased()
        var head = Data()
        if let handle = try? FileHandle(forReadingFrom: url) {
            head = (try? handle.read(upToCount: 32)) ?? Data()
            try? handle.close()
        }
        let b = [UInt8](head)
        func starts(_ bytes: [UInt8]) -> Bool {
            b.count >= bytes.count && Array(b.prefix(bytes.count)) == bytes
        }
        // Signatures de photos normales : prioritaires sur l'extension.
        if starts([0xFF, 0xD8, 0xFF]) { return .image }                       // JPEG
        if starts([0x89, 0x50, 0x4E, 0x47]) { return .image }                 // PNG
        if starts([0x47, 0x49, 0x46, 0x38]) { return .image }                 // GIF
        if b.count >= 12, Array(b[0..<4]) == [0x52, 0x49, 0x46, 0x46],
           Array(b[8..<12]) == [0x57, 0x45, 0x42, 0x50] { return .image }     // WebP
        if b.count >= 12, Array(b[4..<8]) == [0x66, 0x74, 0x79, 0x70] {       // ISOBMFF
            let brand = String(bytes: b[8..<12], encoding: .ascii) ?? ""
            if ["heic", "heix", "hevc", "hevx", "mif1", "mif2", "msf1", "heim", "heis"].contains(brand) {
                return .image                                                  // HEIC / HEIF
            }
            if brand.hasPrefix("crx") || ext == "cr3" { return .raw }          // Canon CR3
            // Autre ISOBMFF (vidéo MP4/MOV…) : pas une photo.
            if !rawExtensions.contains(ext) { return .unsupported }
        }
        if rawExtensions.contains(ext) { return .raw }
        if imageExtensions.contains(ext) { return .image }
        // Extension inconnue : laisser ImageIO trancher, sinon LibRaw.
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           CGImageSourceGetCount(source) > 0,
           let type = CGImageSourceGetType(source) as String?,
           UTType(type)?.conforms(to: .image) == true,
           UTType(type)?.conforms(to: .rawImage) != true {
            return .image
        }
        return .unsupported
    }

    /// Extension correcte pour des données venues de Photos, d'après leur signature.
    static func extensionForData(_ data: Data, fallback: String) -> String {
        let b = [UInt8](data.prefix(12))
        if b.count >= 3, Array(b.prefix(3)) == [0xFF, 0xD8, 0xFF] { return "jpg" }
        if b.count >= 4, Array(b.prefix(4)) == [0x89, 0x50, 0x4E, 0x47] { return "png" }
        if b.count >= 12, Array(b[4..<8]) == [0x66, 0x74, 0x79, 0x70] {
            let brand = String(bytes: b[8..<12], encoding: .ascii) ?? ""
            if brand.hasPrefix("crx") { return "cr3" }
            return "heic"
        }
        if b.count >= 4, (Array(b.prefix(4)) == [0x49, 0x49, 0x2A, 0x00]
                           || Array(b.prefix(4)) == [0x4D, 0x4D, 0x00, 0x2A]) {
            // TIFF ou RAW type DNG/NEF/CR2 : garder l'extension annoncée si RAW.
            return rawExtensions.contains(fallback) ? fallback : "tiff"
        }
        return fallback.isEmpty ? "jpg" : fallback
    }

    // MARK: - Import (copie, original jamais modifié)

    static func importCopy(from url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: originalsDir, withIntermediateDirectories: true)
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        if values?.isRegularFile == false {
            throw frenchError("« \(url.lastPathComponent) » n'est pas un fichier photo.")
        }
        if let size = values?.fileSize, Int64(size) > maxFileBytes {
            throw frenchError("« \(url.lastPathComponent) » est trop gros (\(size / 1_048_576) Mo). Limite : 600 Mo.")
        }
        if let size = values?.fileSize, size == 0 {
            throw frenchError("« \(url.lastPathComponent) » est vide.")
        }
        var dest = originalsDir.appendingPathComponent(url.lastPathComponent)
        var index = 2
        while FileManager.default.fileExists(atPath: dest.path) {
            let base = url.deletingPathExtension().lastPathComponent
            let ext = url.pathExtension
            dest = originalsDir.appendingPathComponent(ext.isEmpty ? "\(base)-\(index)" : "\(base)-\(index).\(ext)")
            index += 1
        }
        do {
            try FileManager.default.copyItem(at: url, to: dest)
        } catch {
            throw frenchError("Copie de « \(url.lastPathComponent) » impossible : \(error.localizedDescription)")
        }
        return dest
    }

    static func importData(_ data: Data, name: String) throws -> URL {
        guard !data.isEmpty else { throw frenchError("Photo vide, rien à importer.") }
        guard Int64(data.count) <= maxFileBytes else {
            throw frenchError("Photo trop grosse (\(data.count / 1_048_576) Mo). Limite : 600 Mo.")
        }
        try FileManager.default.createDirectory(at: originalsDir, withIntermediateDirectories: true)
        var dest = originalsDir.appendingPathComponent(name)
        var index = 2
        while FileManager.default.fileExists(atPath: dest.path) {
            let base = (name as NSString).deletingPathExtension
            let ext = (name as NSString).pathExtension
            dest = originalsDir.appendingPathComponent(ext.isEmpty ? "\(base)-\(index)" : "\(base)-\(index).\(ext)")
            index += 1
        }
        try data.write(to: dest, options: .atomic)
        return dest
    }

    // MARK: - Inspection (à appeler hors thread principal)

    static func inspect(_ url: URL) -> RawItem {
        var item = RawItem(url: url)
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else {
            item.error = "Fichier vide ou illisible."
            return item
        }
        guard size <= maxFileBytes else {
            item.error = "Fichier trop gros (\(size / 1_048_576) Mo). Limite : 600 Mo."
            return item
        }

        item.kind = sniffKind(of: url)
        switch item.kind {
        case .image:
            inspectImage(&item)
        case .raw:
            var error: NSString?
            item.metadata = LibRawBridge.metadata(forPath: url.path, errorMessage: &error)
            if item.metadata == nil {
                // RAW illisible par LibRaw : peut-être une photo normale
                // déguisée. Dernier recours ImageIO, sinon refus propre.
                var fallback = RawItem(url: url)
                fallback.kind = .image
                inspectImage(&fallback)
                if fallback.error == nil {
                    return fallback
                }
                item.kind = .unsupported
                item.error = "Format non reconnu : ni RAW lisible par LibRaw, ni photo JPEG/HEIC/PNG. Fichier laissé intact."
                return item
            }
            if let m = item.metadata,
               Int64(m.width) * Int64(m.height) > maxPixels {
                item.error = "Image trop grande (\(m.width)×\(m.height))."
                item.kind = .unsupported
                return item
            }
            if let data = LibRawBridge.thumbnailJPEG(forPath: url.path) {
                item.thumbnail = downscaledThumbnail(from: data)
            }
        case .unsupported:
            item.error = "Format non pris en charge. RAW Studio accepte les RAW (DNG, CR2, CR3, NEF, ARW, RAF…) et les photos JPEG, HEIC et PNG."
        }
        return item
    }

    private static func inspectImage(_ item: inout RawItem) {
        guard let source = CGImageSourceCreateWithURL(item.url as CFURL, nil),
              CGImageSourceGetCount(source) > 0,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            item.kind = .unsupported
            item.error = "Photo illisible : le fichier semble corrompu ou dans un format non pris en charge."
            return
        }
        let width = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let height = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        guard width > 0, height > 0 else {
            item.kind = .unsupported
            item.error = "Photo illisible : dimensions introuvables."
            return
        }
        guard Int64(width) * Int64(height) <= maxPixels else {
            item.kind = .unsupported
            item.error = "Photo trop grande (\(width)×\(height))."
            return
        }
        item.metadata = imageMetadata(props: props, width: width, height: height)
        item.thumbnail = thumbnail(source: source, maxPixel: thumbnailMaxPixel)
        if item.thumbnail == nil {
            item.kind = .unsupported
            item.error = "Photo illisible : aperçu impossible à décoder."
        }
    }

    private static func imageMetadata(props: [CFString: Any], width: Int, height: Int) -> LBRMetadata {
        let m = LBRMetadata()
        m.make = ""; m.model = ""; m.lens = ""; m.software = ""
        m.width = width; m.height = height
        m.rawWidth = width; m.rawHeight = height
        m.iso = 0; m.shutter = 0; m.aperture = 0
        m.focalLength = 0; m.focalLength35 = 0; m.timestamp = 0
        m.hasGPS = false; m.latitude = 0; m.longitude = 0
        m.libRawVersion = LibRawBridge.version()
        if let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            m.make = (tiff[kCGImagePropertyTIFFMake] as? String) ?? ""
            m.model = (tiff[kCGImagePropertyTIFFModel] as? String) ?? ""
            m.software = (tiff[kCGImagePropertyTIFFSoftware] as? String) ?? ""
            if let date = tiff[kCGImagePropertyTIFFDateTime] as? String {
                m.timestamp = parseExifDate(date)
            }
        }
        if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            if let iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first {
                m.iso = iso.doubleValue
            }
            m.shutter = (exif[kCGImagePropertyExifExposureTime] as? NSNumber)?.doubleValue ?? 0
            m.aperture = (exif[kCGImagePropertyExifFNumber] as? NSNumber)?.doubleValue ?? 0
            m.focalLength = (exif[kCGImagePropertyExifFocalLength] as? NSNumber)?.doubleValue ?? 0
            m.focalLength35 = (exif[kCGImagePropertyExifFocalLenIn35mmFilm] as? NSNumber)?.doubleValue ?? 0
            if let lens = exif[kCGImagePropertyExifLensModel] as? String { m.lens = lens }
            if m.timestamp == 0, let date = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
                m.timestamp = parseExifDate(date)
            }
        }
        if let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any],
           let lat = (gps[kCGImagePropertyGPSLatitude] as? NSNumber)?.doubleValue,
           let lon = (gps[kCGImagePropertyGPSLongitude] as? NSNumber)?.doubleValue {
            m.hasGPS = true
            m.latitude = (gps[kCGImagePropertyGPSLatitudeRef] as? String) == "S" ? -lat : lat
            m.longitude = (gps[kCGImagePropertyGPSLongitudeRef] as? String) == "W" ? -lon : lon
        }
        return m
    }

    private static func parseExifDate(_ text: String) -> TimeInterval {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return f.date(from: text)?.timeIntervalSince1970 ?? 0
    }

    /// Aperçu réduit via ImageIO : ne décode jamais la pleine résolution
    /// pour une vignette (l'aperçu intégré d'un RAW peut faire 6000 px).
    static func thumbnail(source: CGImageSource, maxPixel: Int) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cg)
    }

    static func downscaledThumbnail(from data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return thumbnail(source: source, maxPixel: thumbnailMaxPixel)
    }

    // MARK: - Développement

    /// Développe un RAW avec LibRaw, ou une photo normale avec ImageIO,
    /// puis applique les réglages fins CoreImage. Ne crashe pas sur un
    /// format inattendu : erreur française à la place.
    static func develop(url: URL, settings: DevelopSettings, halfSize: Bool) throws -> UIImage {
        switch sniffKind(of: url) {
        case .image:
            return try developImage(url: url, settings: settings, halfSize: halfSize)
        case .raw:
            return try developRaw(url: url, settings: settings, halfSize: halfSize)
        case .unsupported:
            throw frenchError("Format non pris en charge. RAW Studio accepte les RAW et les photos JPEG, HEIC et PNG.")
        }
    }

    private static func developImage(url: URL, settings: DevelopSettings, halfSize: Bool) throws -> UIImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0 else {
            throw frenchError("Photo illisible : le fichier semble corrompu.")
        }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let height = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        guard width > 0, height > 0, Int64(width) * Int64(height) <= maxPixels else {
            throw frenchError("Photo trop grande ou dimensions illisibles (\(width)×\(height)).")
        }
        // Aperçu borné à 1600 px ; export borné à 10000 px de côté.
        let maxPixel = halfSize ? previewMaxPixel : 10_000
        guard let thumb = thumbnail(source: source, maxPixel: maxPixel),
              let cg = thumb.cgImage else {
            throw frenchError("Décodage de la photo impossible.")
        }
        return apply(settings: settings, to: cg, exposureAndWhiteBalance: true)
    }

    private static func developRaw(url: URL, settings: DevelopSettings, halfSize: Bool) throws -> UIImage {
        let result = LibRawBridge.decodePath(
            url.path, halfSize: halfSize, exposureEV: settings.exposure,
            temperature: settings.temperature, tint: settings.tint,
            quality: settings.quality, highlightRecovery: settings.highlightRecovery,
            noiseReduction: settings.noiseReduction)
        guard let data = result.rgbData, result.width > 0, result.height > 0 else {
            throw frenchError(result.errorMessage ?? "Décodage impossible.", code: 1)
        }
        guard let cg = cgImage(rgb: data, width: Int(result.width),
                               height: Int(result.height), colors: Int(result.colors)) else {
            throw frenchError("Image décodée inexploitable.", code: 2)
        }
        return apply(settings: settings, to: cg, exposureAndWhiteBalance: false)
    }

    static func cgImage(rgb data: Data, width: Int, height: Int, colors: Int) -> CGImage? {
        guard width > 0, height > 0, colors >= 3, colors <= 4 else { return nil }
        let pixels = Int64(width) * Int64(height)
        guard pixels <= maxPixels else { return nil }
        // Le tampon doit contenir au moins width × height × colors octets,
        // sinon la boucle lirait hors limites.
        guard Int64(data.count) >= pixels * Int64(colors) else { return nil }
        let bytesPerRow = width * 4
        var rgba = Data(count: bytesPerRow * height)
        rgba.withUnsafeMutableBytes { dstRaw in
            data.withUnsafeBytes { srcRaw in
                guard let dst = dstRaw.baseAddress?.assumingMemoryBound(to: UInt8.self),
                      let src = srcRaw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
                for i in 0..<(width * height) {
                    dst[i * 4] = src[i * colors]
                    dst[i * 4 + 1] = src[i * colors + 1]
                    dst[i * 4 + 2] = src[i * colors + 2]
                    dst[i * 4 + 3] = 255
                }
            }
        }
        guard let provider = CGDataProvider(data: rgba as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true,
                       intent: .defaultIntent)
    }

    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    static func apply(settings s: DevelopSettings, to cg: CGImage,
                      exposureAndWhiteBalance: Bool = false) -> UIImage {
        var image = CIImage(cgImage: cg)
        let baseExtent = image.extent

        // 1. Correction d'objectif et distorsion (d'après focale/métadonnées,
        //    valeur calculée par l'auto, curseur manuel ensuite).
        let distortionAmount = s.distortion + s.lensCorrection * 0.35
        if distortionAmount != 0, let f = CIFilter(name: "CIBumpDistortion") {
            f.setValue(image, forKey: kCIInputImageKey)
            f.setValue(CIVector(x: baseExtent.midX, y: baseExtent.midY), forKey: kCIInputCenterKey)
            f.setValue(max(baseExtent.width, baseExtent.height) * 0.75, forKey: kCIInputRadiusKey)
            f.setValue(distortionAmount / 100 * 0.16, forKey: kCIInputScaleKey)
            if let out = f.outputImage { image = out.cropped(to: baseExtent) }
        }
        // 2. Vignettage : éclaircit les coins assombris par l'objectif
        //    (valeur négative = vignettage créatif).
        if s.vignetting != 0, let f = CIFilter(name: "CIVignette") {
            f.setValue(image, forKey: kCIInputImageKey)
            f.setValue(-s.vignetting / 100 * 0.75, forKey: "inputIntensity")
            f.setValue(1.6, forKey: "inputRadius")
            if let out = f.outputImage { image = out.cropped(to: baseExtent) }
        }
        // 3. Aberration chromatique : atténue les franges colorées des
        //    bords à fort contraste (désaturation ciblée des hautes
        //    fréquences via mélange avec une version adoucie).
        if s.chromaticAberration > 0 {
            image = chromaticAberrationFix(image, amount: s.chromaticAberration / 100)
        }
        // Redressement de l'horizon (degrés, détecté par l'auto).
        if s.straighten != 0, let f = CIFilter(name: "CIStraightenFilter") {
            f.setValue(image, forKey: kCIInputImageKey)
            f.setValue(s.straighten * Double.pi / 180, forKey: "inputAngle")
            if let out = f.outputImage { image = out.cropped(to: baseExtent) }
        }

        // Pour les photos normales, exposition et balance des blancs se
        // font ici ; pour les RAW, LibRaw les a déjà appliquées.
        if exposureAndWhiteBalance, s.exposure != 0,
           let f = CIFilter(name: "CIExposureAdjust") {
            f.setValue(image, forKey: kCIInputImageKey)
            f.setValue(s.exposure, forKey: kCIInputEVKey)
            if let out = f.outputImage { image = out }
        }
        if exposureAndWhiteBalance, s.temperature != 0 || s.tint != 0,
           let f = CIFilter(name: "CITemperatureAndTint") {
            f.setValue(image, forKey: kCIInputImageKey)
            f.setValue(CIVector(x: 6500, y: 0), forKey: "inputNeutral")
            // Température positive = plus chaud ; teinte positive = magenta.
            f.setValue(CIVector(x: 6500 - s.temperature * 13, y: s.tint * 0.28),
                       forKey: "inputTargetNeutral")
            if let out = f.outputImage { image = out }
        }
        if s.contrast != 0 || s.saturation != 0 || s.monochrome,
           let f = CIFilter(name: "CIColorControls") {
            f.setValue(image, forKey: kCIInputImageKey)
            f.setValue(1 + s.contrast / 280, forKey: kCIInputContrastKey)
            f.setValue(s.monochrome ? 0 : max(0, 1 + s.saturation / 150), forKey: kCIInputSaturationKey)
            if let out = f.outputImage { image = out }
        }
        // Déhaze / anti-voile : perce le voile atmosphérique ou le
        // contre-jour voilé (noirs resserrés, contraste et couleur).
        if s.dehaze != 0 {
            if let f = CIFilter(name: "CIColorControls") {
                f.setValue(image, forKey: kCIInputImageKey)
                f.setValue(1 + s.dehaze / 100 * 0.10, forKey: kCIInputContrastKey)
                f.setValue(s.monochrome ? 0 : 1 + s.dehaze / 100 * 0.07, forKey: kCIInputSaturationKey)
                f.setValue(-s.dehaze / 100 * 0.02, forKey: kCIInputBrightnessKey)
                if let out = f.outputImage { image = out }
            }
        }
        if s.vibrance != 0 && !s.monochrome,
           let f = CIFilter(name: "CIVibrance") {
            f.setValue(image, forKey: kCIInputImageKey)
            f.setValue(s.vibrance / 100 * 0.55, forKey: "inputAmount")
            if let out = f.outputImage { image = out }
        }
        if s.highlights != 0 || s.shadows != 0,
           let f = CIFilter(name: "CIHighlightShadowAdjust") {
            f.setValue(image, forKey: kCIInputImageKey)
            f.setValue(1 + s.highlights / 165, forKey: "inputHighlightAmount")
            f.setValue(s.shadows / 155, forKey: "inputShadowAmount")
            if let out = f.outputImage { image = out }
        }
        // Halo du soleil : compression locale et douce du disque et de la
        // couronne, seulement dans les hautes lumières autour du soleil
        // détecté, pour récupérer le ciel sans assombrir un sujet en
        // contre-jour ni créer de frange.
        if s.sunHalo > 0 {
            image = sunHaloReduction(image, settings: s)
        }
        // Balance des noirs / des blancs, tons moyens, gamma, courbe en S.
        if s.blackPoint != 0 || s.whitePoint != 0 || s.midtones != 0
            || s.gamma != 0 || s.curve != 0,
           let f = CIFilter(name: "CIToneCurve") {
            f.setValue(image, forKey: kCIInputImageKey)
            func pt(_ x: Double, _ y: Double) -> CIVector {
                CIVector(x: x, y: min(1, max(0, y)))
            }
            var y1 = 0.25 - s.blackPoint / 100 * 0.045 - s.curve / 100 * 0.03
            var y2 = 0.5 + s.midtones / 100 * 0.07 + s.gamma / 100 * 0.05
            var y3 = 0.75 + s.whitePoint / 100 * 0.035 + s.curve / 100 * 0.03
            y1 = min(0.45, max(0.02, y1)); y2 = min(0.72, max(0.28, y2)); y3 = min(0.98, max(0.55, y3))
            if y2 < y1 + 0.05 { y2 = y1 + 0.05 }
            if y3 < y2 + 0.05 { y3 = y2 + 0.05 }
            f.setValue(pt(0, 0), forKey: "inputPoint0")
            f.setValue(pt(0.25, y1), forKey: "inputPoint1")
            f.setValue(pt(0.5, y2), forKey: "inputPoint2")
            f.setValue(pt(0.75, y3), forKey: "inputPoint3")
            f.setValue(pt(1, 1), forKey: "inputPoint4")
            if let out = f.outputImage { image = out }
        }
        // Teinte globale.
        if s.hue != 0, let f = CIFilter(name: "CIHueAdjust") {
            f.setValue(image, forKey: kCIInputImageKey)
            f.setValue(s.hue * Double.pi / 180, forKey: "inputAngle")
            if let out = f.outputImage { image = out }
        }
        // Courbe par canal RVB + HSL complet par couleur
        // (teinte / saturation / luminance, 6 familles) en un cube.
        if s.curveRed != 0 || s.curveGreen != 0 || s.curveBlue != 0
            || (!s.monochrome && (s.satRed != 0 || s.satOrange != 0 || s.satYellow != 0
            || s.satGreen != 0 || s.satBlue != 0 || s.satMagenta != 0
            || s.hueRed != 0 || s.hueOrange != 0 || s.hueYellow != 0
            || s.hueGreen != 0 || s.hueBlue != 0 || s.hueMagenta != 0
            || s.lumRed != 0 || s.lumOrange != 0 || s.lumYellow != 0
            || s.lumGreen != 0 || s.lumBlue != 0 || s.lumMagenta != 0)) {
            image = proColorCube(image, settings: s)
        }
        // Réduction du bruit luminance et couleur, séparées comme en pro.
        let noiseLum = max(s.denoise, s.noiseLuminance)
        if noiseLum > 0, let f = CIFilter(name: "CINoiseReduction") {
            f.setValue(image, forKey: kCIInputImageKey)
            f.setValue(noiseLum / 100 * 0.09, forKey: "inputNoiseLevel")
            f.setValue(0.45, forKey: "inputSharpness")
            if let out = f.outputImage { image = out }
        }
        if s.noiseColor > 0 {
            // Bruit couleur : chroma adoucie, luminance d'origine conservée
            // par mélange partiel avec une version floue désaturée partielle.
            if let blur = CIFilter(name: "CIGaussianBlur") {
                blur.setValue(image, forKey: kCIInputImageKey)
                blur.setValue(2.0 + s.noiseColor / 100 * 4.0, forKey: kCIInputRadiusKey)
                if let blurred = blur.outputImage?.cropped(to: image.extent) {
                    image = dissolve(from: image, to: blurred,
                                     fraction: s.noiseColor / 100 * 0.35)
                }
            }
        }
        // Clarté : contraste local qui fait « piquer » le contre-jour.
        if s.clarity != 0, let f = CIFilter(name: "CIUnsharpMask") {
            f.setValue(image, forKey: kCIInputImageKey)
            f.setValue(7.0, forKey: kCIInputRadiusKey)
            f.setValue(s.clarity / 100 * 0.36, forKey: kCIInputIntensityKey)
            if let out = f.outputImage { image = out }
        }
        // Texture : détail fin (peau, matière), rayon court.
        if s.texture != 0, let f = CIFilter(name: "CIUnsharpMask") {
            f.setValue(image, forKey: kCIInputImageKey)
            f.setValue(2.2, forKey: kCIInputRadiusKey)
            f.setValue(s.texture / 100 * 0.32, forKey: kCIInputIntensityKey)
            if let out = f.outputImage { image = out.cropped(to: baseExtent) }
        }
        // Netteté avec masquage : le masquage protège les zones unies
        // (ciel, peau) en ne gardant qu'une part de l'accentuation.
        if s.sharpness > 0,
           let f = CIFilter(name: "CISharpenLuminance") {
            f.setValue(image, forKey: kCIInputImageKey)
            f.setValue(s.sharpness / 100 * 0.62, forKey: kCIInputSharpnessKey)
            if let out = f.outputImage {
                if s.sharpenMasking > 0 {
                    image = dissolve(from: image, to: out,
                                     fraction: 1 - s.sharpenMasking / 100 * 0.55)
                } else {
                    image = out
                }
            }
        }
        // Grain argentique, seulement si adapté (auto) ou demandé.
        if s.grain > 0 {
            image = addGrain(image, amount: s.grain / 100)
        }

        let extent = image.extent
        guard extent.width > 0, extent.height > 0,
              Int64(extent.width) * Int64(extent.height) <= maxPixels,
              let out = ciContext.createCGImage(image, from: extent) else {
            return UIImage(cgImage: cg)
        }
        var ui = UIImage(cgImage: out)
        ui = crop(ui, ratio: s.cropRatio, insetPercent: s.cropInset)
        if s.rotation % 4 != 0 { ui = rotate(ui, quarterTurns: s.rotation) }
        return ui
    }


    /// Réduit le halo lumineux du soleil, version 1.5 douce et naturelle.
    ///
    /// Leçon du test réel 1.4 (lever de soleil de david) : trois masques
    /// forts empilés, refroidissement et saturation renforcée créaient un
    /// disque gris-blanc au centre, un anneau jaune-vert et un dôme visible.
    /// Ici : aucune correction de couleur (ni refroidissement, ni saturation
    /// ajoutée), seulement une très légère compression des hautes lumières,
    /// masques radiaux extrêmement progressifs et fortement floutés, centre
    /// du soleil presque intact pour garder sa chaleur. Même curseur à 100,
    /// le résultat reste naturel.
    static func sunHaloReduction(_ image: CIImage, settings s: DevelopSettings) -> CIImage {
        let extent = image.extent
        guard extent.width > 8, extent.height > 8 else { return image }
        // Courbe douce : l'auto (12-34) agit à peine, le manuel reste borné.
        let raw = min(1, max(0, s.sunHalo / 100))
        let amount = pow(raw, 1.25)
        let shortSide = min(extent.width, extent.height)
        let center = CIVector(x: extent.minX + min(1, max(0, s.sunCenterX)) * extent.width,
                              y: extent.minY + min(1, max(0, s.sunCenterY)) * extent.height)
        let coreRadius = max(6, shortSide * CGFloat(min(0.16, max(0.012, s.sunRadius))))
        let haloRadius = max(coreRadius * 2.4,
                             shortSide * CGFloat(min(0.38, max(0.08, s.sunHaloRadius))))

        // Masque des très hautes lumières seulement : rien sous 62 % de
        // luminance, montée lente, plafond à 0,75, gros flou. Le sujet en
        // contre-jour et le ciel normal ne sont pas touchés.
        var highlightMask = image
        if let mono = CIFilter(name: "CIColorControls") {
            mono.setValue(highlightMask, forKey: kCIInputImageKey)
            mono.setValue(0, forKey: kCIInputSaturationKey)
            mono.setValue(1, forKey: kCIInputContrastKey)
            if let out = mono.outputImage { highlightMask = out }
        }
        if let curve = CIFilter(name: "CIToneCurve") {
            curve.setValue(highlightMask, forKey: kCIInputImageKey)
            curve.setValue(CIVector(x: 0, y: 0), forKey: "inputPoint0")
            curve.setValue(CIVector(x: 0.62, y: 0), forKey: "inputPoint1")
            curve.setValue(CIVector(x: 0.82, y: 0.22), forKey: "inputPoint2")
            curve.setValue(CIVector(x: 0.94, y: 0.55), forKey: "inputPoint3")
            curve.setValue(CIVector(x: 1, y: 0.75), forKey: "inputPoint4")
            if let out = curve.outputImage { highlightMask = out }
        }
        if let blur = CIFilter(name: "CIGaussianBlur") {
            blur.setValue(highlightMask, forKey: kCIInputImageKey)
            blur.setValue(max(4, shortSide * 0.014), forKey: kCIInputRadiusKey)
            if let out = blur.outputImage { highlightMask = out.cropped(to: extent) }
        }

        func radialMask(inner: CGFloat, outer: CGFloat, strength: Double) -> CIImage? {
            guard let gradient = CIFilter(name: "CIRadialGradient") else { return nil }
            gradient.setValue(center, forKey: kCIInputCenterKey)
            gradient.setValue(inner, forKey: "inputRadius0")
            gradient.setValue(max(inner + 1, outer), forKey: "inputRadius1")
            gradient.setValue(CIColor(red: 1, green: 1, blue: 1, alpha: 1), forKey: "inputColor0")
            gradient.setValue(CIColor(red: 0, green: 0, blue: 0, alpha: 1), forKey: "inputColor1")
            guard var mask = gradient.outputImage?.cropped(to: extent) else { return nil }
            // Adoucissement supplémentaire : aucun bord de masque visible,
            // donc aucun anneau.
            if let blur = CIFilter(name: "CIGaussianBlur") {
                blur.setValue(mask, forKey: kCIInputImageKey)
                blur.setValue(max(6, shortSide * 0.02), forKey: kCIInputRadiusKey)
                if let out = blur.outputImage { mask = out.cropped(to: extent) }
            }
            if let multiply = CIFilter(name: "CIMultiplyCompositing") {
                multiply.setValue(mask, forKey: kCIInputImageKey)
                multiply.setValue(highlightMask, forKey: kCIInputBackgroundImageKey)
                if let out = multiply.outputImage { mask = out.cropped(to: extent) }
            }
            if let scale = CIFilter(name: "CIColorMatrix") {
                let k = CGFloat(min(1, max(0, strength)))
                scale.setValue(mask, forKey: kCIInputImageKey)
                scale.setValue(CIVector(x: k, y: 0, z: 0, w: 0), forKey: "inputRVector")
                scale.setValue(CIVector(x: 0, y: k, z: 0, w: 0), forKey: "inputGVector")
                scale.setValue(CIVector(x: 0, y: 0, z: k, w: 0), forKey: "inputBVector")
                scale.setValue(CIVector(x: 0, y: 0, z: 0, w: 1), forKey: "inputAVector")
                if let out = scale.outputImage { mask = out.cropped(to: extent) }
            }
            return mask
        }

        // Correction volontairement sans couleur : hautes lumières et
        // exposition seulement, saturation inchangée ou à peine calmée.
        // C'est le refroidissement + saturation de la 1.4 qui peignait
        // le disque en gris et l'anneau en jaune-vert.
        func corrected(_ source: CIImage, exposure: Double, highlight: Double,
                       saturation: Double) -> CIImage {
            var out = source
            if let f = CIFilter(name: "CIHighlightShadowAdjust") {
                f.setValue(out, forKey: kCIInputImageKey)
                f.setValue(highlight, forKey: "inputHighlightAmount")
                f.setValue(0, forKey: "inputShadowAmount")
                if let next = f.outputImage { out = next }
            }
            if exposure != 0, let f = CIFilter(name: "CIExposureAdjust") {
                f.setValue(out, forKey: kCIInputImageKey)
                f.setValue(exposure, forKey: kCIInputEVKey)
                if let next = f.outputImage { out = next }
            }
            if saturation != 1, !s.monochrome, let f = CIFilter(name: "CIColorControls") {
                f.setValue(out, forKey: kCIInputImageKey)
                f.setValue(1, forKey: kCIInputContrastKey)
                f.setValue(saturation, forKey: kCIInputSaturationKey)
                f.setValue(0, forKey: kCIInputBrightnessKey)
                if let next = f.outputImage { out = next }
            }
            return out.cropped(to: extent)
        }

        func blend(_ base: CIImage, corrected: CIImage, mask: CIImage?) -> CIImage {
            guard let mask, let f = CIFilter(name: "CIBlendWithMask") else { return base }
            f.setValue(corrected, forKey: kCIInputImageKey)
            f.setValue(base, forKey: kCIInputBackgroundImageKey)
            f.setValue(mask, forKey: kCIInputMaskImageKey)
            return f.outputImage?.cropped(to: extent) ?? base
        }

        var result = image
        // 1. Voile large : à peine perceptible, très étalé.
        result = blend(result,
                       corrected: corrected(result, exposure: -0.10 * amount,
                                            highlight: 1 - 0.10 * amount,
                                            saturation: 1 - 0.02 * amount),
                       mask: radialMask(inner: haloRadius * 0.7,
                                        outer: haloRadius * 2.3,
                                        strength: 0.30 * amount))
        // 2. Couronne : atténuation principale, mais le masque commence
        //    hors du disque pour ne jamais griser le centre du soleil.
        result = blend(result,
                       corrected: corrected(result, exposure: -0.26 * amount,
                                            highlight: 1 - 0.24 * amount,
                                            saturation: 1 - 0.04 * amount),
                       mask: radialMask(inner: coreRadius * 1.5,
                                        outer: haloRadius * 1.3,
                                        strength: 0.48 * amount))
        // 3. Disque : compression infime, chaleur et blanc du soleil gardés.
        result = blend(result,
                       corrected: corrected(result, exposure: -0.14 * amount,
                                            highlight: 1 - 0.12 * amount,
                                            saturation: 1),
                       mask: radialMask(inner: coreRadius * 0.15,
                                        outer: coreRadius * 2.6,
                                        strength: 0.28 * amount))
        return result
    }

    private static var cubeCacheKey = ""
    private static var cubeCacheData = Data()

    /// Mélange deux images (0 = première, 1 = seconde).
    static func dissolve(from a: CIImage, to b: CIImage, fraction: Double) -> CIImage {
        guard fraction > 0.001 else { return a }
        guard fraction < 0.999 else { return b }
        guard let f = CIFilter(name: "CIDissolveTransition") else { return b }
        f.setValue(a, forKey: "inputImage")
        f.setValue(b, forKey: "inputTargetImage")
        f.setValue(min(1, max(0, fraction)), forKey: "inputTime")
        return f.outputImage?.cropped(to: a.extent) ?? b
    }

    static func chromaticAberrationFix(_ image: CIImage, amount: Double) -> CIImage {
        // Version adoucie et partiellement désaturée, mélangée à faible
        // dose : les franges magenta/vertes des bords perdent leur couleur
        // sans toucher au reste de l'image.
        guard let blur = CIFilter(name: "CIGaussianBlur") else { return image }
        blur.setValue(image, forKey: kCIInputImageKey)
        blur.setValue(1.6, forKey: kCIInputRadiusKey)
        guard var soft = blur.outputImage?.cropped(to: image.extent) else { return image }
        if let cc = CIFilter(name: "CIColorControls") {
            cc.setValue(soft, forKey: kCIInputImageKey)
            cc.setValue(0.35, forKey: kCIInputSaturationKey)
            if let out = cc.outputImage { soft = out }
        }
        return dissolve(from: image, to: soft, fraction: amount * 0.16)
    }

    static func addGrain(_ image: CIImage, amount: Double) -> CIImage {
        guard let random = CIFilter(name: "CIRandomGenerator")?.outputImage else { return image }
        let noise = random.cropped(to: image.extent)
        guard let mono = CIFilter(name: "CIColorControls") else { return image }
        mono.setValue(noise, forKey: kCIInputImageKey)
        mono.setValue(0, forKey: kCIInputSaturationKey)
        mono.setValue(1.0, forKey: kCIInputContrastKey)
        guard let grainImage = mono.outputImage else { return image }
        // Mélange doux : le grain se voit dans les tons moyens.
        return dissolve(from: image, to: grainImage, fraction: amount * 0.16)
    }

    /// Cube couleur pro : courbe par canal RVB + HSL complet
    /// (teinte, saturation, luminance) pour 6 familles de couleur.
    static func proColorCube(_ image: CIImage, settings s: DevelopSettings) -> CIImage {
        let sats = [s.satRed, s.satOrange, s.satYellow, s.satGreen, s.satBlue, s.satMagenta]
        let hues = [s.hueRed, s.hueOrange, s.hueYellow, s.hueGreen, s.hueBlue, s.hueMagenta]
        let lums = [s.lumRed, s.lumOrange, s.lumYellow, s.lumGreen, s.lumBlue, s.lumMagenta]
        let curves = [s.curveRed, s.curveGreen, s.curveBlue]
        let key = (sats + hues + lums + curves).map { String(format: "%.1f", $0) }
            .joined(separator: ",") + (s.monochrome ? "|nb" : "")
        let dimension = 24
        if key != cubeCacheKey {
            let centers: [Double] = [0, 30, 60, 120, 240, 300]
            func channelCurve(_ v: Double, _ amount: Double) -> Double {
                // Courbe en S par canal : amount > 0 renforce ce canal
                // dans les tons moyens-hauts, < 0 le calme.
                let sCurve = v + sin((v - 0.5) * Double.pi) * 0.5 * (amount / 100) * 0.16
                return min(1, max(0, sCurve))
            }
            var cube = [Float]()
            cube.reserveCapacity(dimension * dimension * dimension * 4)
            for bi in 0..<dimension {
                for gi in 0..<dimension {
                    for ri in 0..<dimension {
                        var r = channelCurve(Double(ri) / Double(dimension - 1), curves[0])
                        var g = channelCurve(Double(gi) / Double(dimension - 1), curves[1])
                        var b = channelCurve(Double(bi) / Double(dimension - 1), curves[2])
                        let mx = max(r, g, b), mn = min(r, g, b)
                        if !s.monochrome, mx > mn, mx > 0 {
                            var hue = 0.0
                            if mx == r { hue = 60 * ((g - b) / (mx - mn)).truncatingRemainder(dividingBy: 6) }
                            else if mx == g { hue = 60 * ((b - r) / (mx - mn) + 2) }
                            else { hue = 60 * ((r - g) / (mx - mn) + 4) }
                            if hue < 0 { hue += 360 }
                            var satFactor = 1.0, hueShift = 0.0, lumFactor = 1.0
                            for idx in 0..<6 {
                                var d = abs(hue - centers[idx]); d = min(d, 360 - d)
                                let weight = max(0, 1 - d / 55)
                                satFactor += weight * sats[idx] / 170
                                hueShift += weight * hues[idx] * 0.25 // degrés
                                lumFactor += weight * lums[idx] / 100 * 0.32
                            }
                            satFactor = min(1.38, max(0.55, satFactor))
                            lumFactor = min(1.32, max(0.68, lumFactor))
                            // Rotation de teinte approximée par permutation
                            // douce des canaux selon l'angle demandé.
                            if hueShift != 0 {
                                let a = hueShift * Double.pi / 180
                                let cosA = cos(a), sinA = sin(a)
                                let lum0 = 0.2126 * r + 0.7152 * g + 0.0722 * b
                                let nr = lum0 + (r - lum0) * cosA + (g - b) * sinA * 0.5
                                let ng = lum0 + (g - lum0) * cosA + (b - r) * sinA * 0.5
                                let nb = lum0 + (b - lum0) * cosA + (r - g) * sinA * 0.5
                                r = nr; g = ng; b = nb
                            }
                            let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
                            r = min(1, max(0, (lum + (r - lum) * satFactor) * lumFactor))
                            g = min(1, max(0, (lum + (g - lum) * satFactor) * lumFactor))
                            b = min(1, max(0, (lum + (b - lum) * satFactor) * lumFactor))
                        }
                        cube.append(Float(min(1, max(0, r))))
                        cube.append(Float(min(1, max(0, g))))
                        cube.append(Float(min(1, max(0, b))))
                        cube.append(1)
                    }
                }
            }
            cubeCacheData = cube.withUnsafeBufferPointer { Data(buffer: $0) }
            cubeCacheKey = key
        }
        guard let f = CIFilter(name: "CIColorCubeWithColorSpace") else { return image }
        f.setValue(image, forKey: kCIInputImageKey)
        f.setValue(dimension, forKey: "inputCubeDimension")
        f.setValue(cubeCacheData, forKey: "inputCubeData")
        f.setValue(CGColorSpaceCreateDeviceRGB(), forKey: "inputColorSpace")
        return f.outputImage ?? image
    }

    static func crop(_ image: UIImage, ratio: String, insetPercent: Double) -> UIImage {
        guard let cg = image.cgImage else { return image }
        var rect = CGRect(x: 0, y: 0, width: cg.width, height: cg.height)
        let ratios: [String: CGFloat] = ["1:1": 1, "4:3": 4.0 / 3.0, "3:2": 3.0 / 2.0,
                                         "16:9": 16.0 / 9.0, "4:5": 4.0 / 5.0, "9:16": 9.0 / 16.0]
        if let target = ratios[ratio] {
            let current = rect.width / rect.height
            if current > target {
                let w = rect.height * target
                rect.origin.x = (rect.width - w) / 2; rect.size.width = w
            } else {
                let h = rect.width / target
                rect.origin.y = (rect.height - h) / 2; rect.size.height = h
            }
        }
        if insetPercent > 0 {
            let dx = rect.width * insetPercent / 200
            let dy = rect.height * insetPercent / 200
            rect = rect.insetBy(dx: dx, dy: dy)
        }
        guard rect.width >= 16, rect.height >= 16,
              let cropped = cg.cropping(to: rect.integral) else { return image }
        return UIImage(cgImage: cropped)
    }

    static func rotate(_ image: UIImage, quarterTurns: Int) -> UIImage {
        let turns = ((quarterTurns % 4) + 4) % 4
        guard turns != 0, let cg = image.cgImage else { return image }
        guard Int64(cg.width) * Int64(cg.height) <= maxPixels else { return image }
        let swap = turns % 2 == 1
        let size = swap ? CGSize(width: cg.height, height: cg.width)
                        : CGSize(width: cg.width, height: cg.height)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let c = ctx.cgContext
            c.translateBy(x: size.width / 2, y: size.height / 2)
            c.rotate(by: CGFloat(turns) * .pi / 2)
            c.translateBy(x: -CGFloat(cg.width) / 2, y: -CGFloat(cg.height) / 2)
            c.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        }
    }

    enum ExportFormat: String, CaseIterable { case jpeg = "JPEG", tiff = "TIFF", png = "PNG" }

    /// Exporte dans Documents/Exports, suffixe _developpe, sans jamais toucher l'original.
    static func export(image: UIImage, sourceName: String, format: ExportFormat,
                       quality: Double = 0.92) throws -> URL {
        try FileManager.default.createDirectory(at: exportsDir, withIntermediateDirectories: true)
        let base = (sourceName as NSString).deletingPathExtension
        let ext = format == .jpeg ? "jpg" : format.rawValue.lowercased()
        var dest = exportsDir.appendingPathComponent("\(base)_developpe.\(ext)")
        var index = 2
        while FileManager.default.fileExists(atPath: dest.path) {
            dest = exportsDir.appendingPathComponent("\(base)_developpe-\(index).\(ext)")
            index += 1
        }
        guard let cg = image.cgImage else {
            throw frenchError("Image à exporter introuvable.", code: 3)
        }
        let type: UTType = format == .jpeg ? .jpeg : (format == .tiff ? .tiff : .png)
        guard let destRef = CGImageDestinationCreateWithURL(dest as CFURL, type.identifier as CFString, 1, nil) else {
            throw frenchError("Création du fichier impossible.", code: 4)
        }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(destRef, cg, options as CFDictionary)
        guard CGImageDestinationFinalize(destRef) else {
            throw frenchError("Écriture du fichier impossible.", code: 5)
        }
        return dest
    }
}

extension LBRMetadata {
    var cameraName: String {
        let parts = [make, model].filter { !$0.isEmpty }
        return parts.isEmpty ? "Boîtier inconnu" : parts.joined(separator: " ")
    }
    var shutterText: String {
        guard shutter > 0 else { return "—" }
        if shutter >= 1 { return String(format: "%.1f s", shutter) }
        return "1/\(Int((1 / shutter).rounded())) s"
    }
    var dateText: String {
        guard timestamp > 0 else { return "—" }
        let f = DateFormatter(); f.locale = Locale(identifier: "fr_FR")
        f.dateStyle = .medium; f.timeStyle = .short
        return f.string(from: Date(timeIntervalSince1970: timestamp))
    }
}
