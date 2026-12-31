import Foundation
import UIKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers

struct DevelopSettings: Codable, Equatable {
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

    static let naturel = DevelopSettings()
    static let punchy = DevelopSettings(contrast: 22, saturation: 28, vibrance: 18, sharpness: 35)
    static let portrait = DevelopSettings(contrast: -6, saturation: -8, vibrance: 6, shadows: 18, sharpness: 15)
    static let paysage = DevelopSettings(contrast: 16, saturation: 24, vibrance: 22, highlights: -20, shadows: 12, sharpness: 45)
    static let noirBlanc = DevelopSettings(contrast: 28, sharpness: 40, monochrome: true)

    static let presets: [(String, DevelopSettings)] = [
        ("Naturel", .naturel), ("Punchy", .punchy), ("Portrait", .portrait),
        ("Paysage", .paysage), ("Noir et blanc", .noirBlanc)
    ]
}

struct RawItem: Identifiable, Hashable {
    let id = UUID()
    var url: URL
    var name: String { url.lastPathComponent }
    var metadata: LBRMetadata?
    var thumbnail: UIImage?
    var error: String?
}

enum RawEngine {
    static let rawExtensions: Set<String> = [
        "dng", "cr2", "cr3", "crw", "nef", "nrw", "arw", "srf", "sr2", "raf",
        "orf", "rw2", "pef", "srw", "x3f", "iiq", "3fr", "fff", "erf", "kdc",
        "dcr", "mos", "mrw", "rwl", "gpr", "bay", "cap", "eip", "fff", "mef",
        "obm", "pxn", "qtk", "raw", "rdc", "sti"
    ]

    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    static var originalsDir: URL { documents.appendingPathComponent("Originaux", isDirectory: true) }
    static var exportsDir: URL { documents.appendingPathComponent("Exports", isDirectory: true) }

    /// Copie le fichier importé dans l'app. L'original n'est jamais modifié.
    static func importCopy(from url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: originalsDir, withIntermediateDirectories: true)
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var dest = originalsDir.appendingPathComponent(url.lastPathComponent)
        var index = 2
        while FileManager.default.fileExists(atPath: dest.path) {
            let base = url.deletingPathExtension().lastPathComponent
            dest = originalsDir.appendingPathComponent("\(base)-\(index).\(url.pathExtension)")
            index += 1
        }
        try FileManager.default.copyItem(at: url, to: dest)
        return dest
    }

    static func importData(_ data: Data, name: String) throws -> URL {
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

    static func inspect(_ url: URL) -> RawItem {
        var item = RawItem(url: url)
        var error: NSString?
        item.metadata = LibRawBridge.metadata(forPath: url.path, errorMessage: &error)
        if item.metadata == nil { item.error = error as String? }
        if let data = LibRawBridge.thumbnailJPEG(forPath: url.path) {
            item.thumbnail = UIImage(data: data)
        }
        return item
    }

    /// Développe avec LibRaw puis applique les réglages fins CoreImage.
    static func develop(url: URL, settings: DevelopSettings, halfSize: Bool) throws -> UIImage {
        let result = LibRawBridge.decodePath(
            url.path, halfSize: halfSize, exposureEV: settings.exposure,
            temperature: settings.temperature, tint: settings.tint,
            quality: settings.quality, highlightRecovery: settings.highlightRecovery,
            noiseReduction: settings.noiseReduction)
        guard let data = result.rgbData, result.width > 0, result.height > 0 else {
            throw NSError(domain: "RAWStudio", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: result.errorMessage ?? "Décodage impossible."])
        }
        guard let cg = cgImage(rgb: data, width: Int(result.width),
                               height: Int(result.height), colors: Int(result.colors)) else {
            throw NSError(domain: "RAWStudio", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "Image décodée inexploitable."])
        }
        return apply(settings: settings, to: cg)
    }

    static func cgImage(rgb data: Data, width: Int, height: Int, colors: Int) -> CGImage? {
        guard colors >= 3 else { return nil }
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

    static func apply(settings s: DevelopSettings, to cg: CGImage) -> UIImage {
        var image = CIImage(cgImage: cg)

        if s.contrast != 0 || s.saturation != 0 || s.monochrome {
            let f = CIFilter(name: "CIColorControls")!
            f.setValue(image, forKey: kCIInputImageKey)
            f.setValue(1 + s.contrast / 200, forKey: kCIInputContrastKey)
            f.setValue(s.monochrome ? 0 : max(0, 1 + s.saturation / 100), forKey: kCIInputSaturationKey)
            if let out = f.outputImage { image = out }
        }
        if s.vibrance != 0 && !s.monochrome {
            let f = CIFilter(name: "CIVibrance")!
            f.setValue(image, forKey: kCIInputImageKey)
            f.setValue(s.vibrance / 100, forKey: "inputAmount")
            if let out = f.outputImage { image = out }
        }
        if s.highlights != 0 || s.shadows != 0 {
            let f = CIFilter(name: "CIHighlightShadowAdjust")!
            f.setValue(image, forKey: kCIInputImageKey)
            f.setValue(1 + s.highlights / 100, forKey: "inputHighlightAmount")
            f.setValue(s.shadows / 100, forKey: "inputShadowAmount")
            if let out = f.outputImage { image = out }
        }
        if s.sharpness > 0 {
            let f = CIFilter(name: "CISharpenLuminance")!
            f.setValue(image, forKey: kCIInputImageKey)
            f.setValue(s.sharpness / 100 * 1.2, forKey: kCIInputSharpnessKey)
            if let out = f.outputImage { image = out }
        }

        let extent = image.extent
        if let out = ciContext.createCGImage(image, from: extent) {
            var ui = UIImage(cgImage: out)
            ui = crop(ui, ratio: s.cropRatio, insetPercent: s.cropInset)
            if s.rotation % 4 != 0 { ui = rotate(ui, quarterTurns: s.rotation) }
            return ui
        }
        return UIImage(cgImage: cg)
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
            throw NSError(domain: "RAWStudio", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: "Image à exporter introuvable."])
        }
        let type: UTType = format == .jpeg ? .jpeg : (format == .tiff ? .tiff : .png)
        guard let destRef = CGImageDestinationCreateWithURL(dest as CFURL, type.identifier as CFString, 1, nil) else {
            throw NSError(domain: "RAWStudio", code: 4,
                          userInfo: [NSLocalizedDescriptionKey: "Création du fichier impossible."])
        }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(destRef, cg, options as CFDictionary)
        guard CGImageDestinationFinalize(destRef) else {
            throw NSError(domain: "RAWStudio", code: 5,
                          userInfo: [NSLocalizedDescriptionKey: "Écriture du fichier impossible."])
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
