import Foundation
import UIKit

/// Analyse automatique d'une photo et calcul des meilleurs réglages fins,
/// adaptés à cette photo précise. Pensé d'abord pour le contre-jour :
/// sujet sombre devant un fond lumineux, hautes lumières cramées et
/// ombres bouchées en même temps.
struct PhotoAnalysis: Equatable {
    var medianLuminance: Double = 0
    var meanLuminance: Double = 0
    var clippedHighlights: Double = 0   // proportion 0...1
    var clippedShadows: Double = 0
    var dynamicRange: Double = 0        // p99 - p1
    var backlightScore: Double = 0      // 0...1
    var centerLuminance: Double = 0
    var borderLuminance: Double = 0
    var neutralRed: Double = 1
    var neutralGreen: Double = 1
    var neutralBlue: Double = 1
    var meanSaturation: Double = 0
    var noiseEstimate: Double = 0
    var sharpnessEstimate: Double = 0
    var hueSaturations: [Double] = [0, 0, 0, 0, 0, 0] // rouge, orange, jaune, vert, bleu, magenta
    var hueWeights: [Double] = [0, 0, 0, 0, 0, 0]

    var diagnostic: String {
        var parts: [String] = []
        if backlightScore > 0.45 {
            parts.append("Contre-jour marqué")
        } else if backlightScore > 0.22 {
            parts.append("Contre-jour léger")
        }
        if clippedHighlights > 0.04 {
            parts.append("hautes lumières cramées (\(Int(clippedHighlights * 100)) %)")
        }
        if clippedShadows > 0.08 {
            parts.append("ombres bouchées (\(Int(clippedShadows * 100)) %)")
        }
        if medianLuminance < 0.28 {
            parts.append("photo sombre")
        } else if medianLuminance > 0.62 {
            parts.append("photo très lumineuse")
        }
        if dynamicRange < 0.45 {
            parts.append("contraste faible")
        }
        if parts.isEmpty { parts.append("Exposition déjà équilibrée") }
        return parts.joined(separator: " · ")
    }
}

enum AutoEngine {

    // MARK: - Analyse (histogramme, contre-jour, balance des blancs, bruit, netteté)

    static func analyze(image: UIImage) -> PhotoAnalysis? {
        guard let cg = image.cgImage else { return nil }
        let maxSide = 320
        let scale = min(1.0, Double(maxSide) / Double(max(cg.width, cg.height)))
        let w = max(8, Int(Double(cg.width) * scale))
        let h = max(8, Int(Double(cg.height) * scale))
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &pixels, width: w, height: h,
                                  bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

        var a = PhotoAnalysis()
        var luminances: [Double] = []
        luminances.reserveCapacity(w * h)
        var sumL = 0.0, sumSat = 0.0
        var clipHigh = 0, clipLow = 0
        var centerSum = 0.0, centerCount = 0
        var borderSum = 0.0, borderCount = 0
        var neutralR = 0.0, neutralG = 0.0, neutralB = 0.0, neutralCount = 0
        var hueSatSum = [Double](repeating: 0, count: 6)
        var hueCount = [Double](repeating: 0, count: 6)
        let hueCenters: [Double] = [0, 30, 60, 120, 240, 300]

        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                let r = Double(pixels[i]) / 255
                let g = Double(pixels[i + 1]) / 255
                let b = Double(pixels[i + 2]) / 255
                let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
                luminances.append(lum)
                sumL += lum
                if lum > 0.985 { clipHigh += 1 }
                if lum < 0.015 { clipLow += 1 }
                let mx = max(r, g, b), mn = min(r, g, b)
                let sat = mx > 0 ? (mx - mn) / mx : 0
                sumSat += sat
                // Centre (sujet probable) contre bords (fond, ciel).
                let fx = Double(x) / Double(w), fy = Double(y) / Double(h)
                if fx > 0.25, fx < 0.75, fy > 0.25, fy < 0.75 {
                    centerSum += lum; centerCount += 1
                }
                if fx < 0.12 || fx > 0.88 || fy < 0.12 || fy > 0.88 {
                    borderSum += lum; borderCount += 1
                }
                // Pixels quasi neutres : ils révèlent la dominante de couleur.
                if sat < 0.14, lum > 0.12, lum < 0.88 {
                    neutralR += r; neutralG += g; neutralB += b; neutralCount += 1
                }
                if sat > 0.18, mx > 0.08 {
                    var hue = 0.0
                    if mx == r { hue = 60 * ((g - b) / (mx - mn)).truncatingRemainder(dividingBy: 6) }
                    else if mx == g { hue = 60 * ((b - r) / (mx - mn) + 2) }
                    else { hue = 60 * ((r - g) / (mx - mn) + 4) }
                    if hue < 0 { hue += 360 }
                    var best = 0, bestDist = 999.0
                    for (idx, center) in hueCenters.enumerated() {
                        var d = abs(hue - center); d = min(d, 360 - d)
                        if d < bestDist { bestDist = d; best = idx }
                    }
                    hueSatSum[best] += sat; hueCount[best] += 1
                }
            }
        }
        let count = Double(w * h)
        luminances.sort()
        func percentile(_ p: Double) -> Double {
            guard !luminances.isEmpty else { return 0 }
            let idx = min(luminances.count - 1, max(0, Int(p * Double(luminances.count - 1))))
            return luminances[idx]
        }
        a.medianLuminance = percentile(0.5)
        a.meanLuminance = sumL / count
        a.clippedHighlights = Double(clipHigh) / count
        a.clippedShadows = Double(clipLow) / count
        a.dynamicRange = percentile(0.99) - percentile(0.01)
        a.centerLuminance = centerCount > 0 ? centerSum / Double(centerCount) : a.meanLuminance
        a.borderLuminance = borderCount > 0 ? borderSum / Double(borderCount) : a.meanLuminance
        a.meanSaturation = sumSat / count
        if neutralCount > 50 {
            a.neutralRed = neutralR / Double(neutralCount)
            a.neutralGreen = neutralG / Double(neutralCount)
            a.neutralBlue = neutralB / Double(neutralCount)
        }
        for i in 0..<6 {
            a.hueWeights[i] = hueCount[i] / count
            a.hueSaturations[i] = hueCount[i] > 20 ? hueSatSum[i] / hueCount[i] : 0
        }
        // Contre-jour : fond nettement plus lumineux que le centre,
        // hautes lumières cramées et ombres présentes en même temps.
        let centerGap = max(0, a.borderLuminance - a.centerLuminance)
        a.backlightScore = clamp(centerGap * 2.2
                                 + min(0.35, a.clippedHighlights * 3)
                                 + min(0.2, a.clippedShadows * 1.2), 0, 1)

        // Bruit et netteté : gradients entre pixels voisins.
        var gradSum = 0.0, gradCount = 0
        var gradients: [Double] = []
        for y in 0..<h {
            for x in 0..<(w - 1) {
                let i = (y * w + x) * 4
                let l1 = 0.2126 * Double(pixels[i]) + 0.7152 * Double(pixels[i + 1]) + 0.0722 * Double(pixels[i + 2])
                let l2 = 0.2126 * Double(pixels[i + 4]) + 0.7152 * Double(pixels[i + 5]) + 0.0722 * Double(pixels[i + 6])
                let d = abs(l2 - l1) / 255
                gradSum += d; gradCount += 1
                if gradients.count < 20000 { gradients.append(d) }
            }
        }
        gradients.sort()
        a.noiseEstimate = gradients.isEmpty ? 0 : gradients[gradients.count / 2]
        a.sharpnessEstimate = gradCount > 0 ? gradSum / Double(gradCount) : 0
        return a
    }

    // MARK: - Réglages fins automatiques, adaptés à la photo

    static func settings(for a: PhotoAnalysis, base: DevelopSettings,
                         isRaw: Bool, iso: Double) -> DevelopSettings {
        var s = base
        let backlight = a.backlightScore

        // Exposition : viser une médiane équilibrée, sans cramer davantage.
        // En contre-jour on reste modéré, ce sont les ombres qui travaillent.
        let target = 0.42
        var ev = log2(target / max(0.03, a.medianLuminance))
        ev *= (1 - backlight * 0.45)
        if a.clippedHighlights > 0.08 { ev -= 0.35 }
        if a.clippedHighlights > 0.2 { ev -= 0.3 }
        s.exposure = clamp(ev, -1.2, 1.4)

        // Contre-jour : déboucher fort les ombres, récupérer les hautes lumières.
        s.shadows = clamp(18 + backlight * 62 + a.clippedShadows * 90, 0, 88)
        s.highlights = clamp(-(12 + backlight * 48 + a.clippedHighlights * 160), -88, 0)
        s.highlightRecovery = true

        // Balance des noirs et des blancs, tons moyens, gamma, courbe.
        // Noir profond seulement si les ombres ne sont pas déjà bouchées.
        s.blackPoint = a.clippedShadows > 0.12 ? -18 : (a.dynamicRange < 0.5 ? 22 : 10)
        s.whitePoint = a.clippedHighlights > 0.06 ? -14 : (a.dynamicRange < 0.5 ? 20 : 8)
        s.midtones = clamp((0.42 - a.medianLuminance) * 90 + backlight * 22, -35, 55)
        s.gamma = clamp((0.40 - a.meanLuminance) * 55, -30, 40)
        s.curve = clamp(14 + (0.75 - a.dynamicRange) * 45 + backlight * 10, 0, 55)

        // Contraste et clarté : « ça pique », surtout en contre-jour voilé.
        s.contrast = clamp(8 + (0.8 - a.dynamicRange) * 42 + backlight * 8, -5, 42)
        s.clarity = clamp(22 + backlight * 34 + (0.7 - a.dynamicRange) * 25, 10, 62)

        // Balance des blancs d'après les pixels neutres.
        let g = max(0.02, a.neutralGreen)
        let warmCast = (a.neutralRed - a.neutralBlue) / g   // >0 : dominante chaude
        let greenCast = (a.neutralGreen - (a.neutralRed + a.neutralBlue) / 2) / g
        s.temperature = clamp(-warmCast * 130, -45, 45)
        s.tint = clamp(greenCast * 160, -40, 40)

        // Couleurs : vibrance d'abord, saturation ensuite, puis par couleur.
        s.vibrance = clamp((0.42 - a.meanSaturation) * 95 + 12, 0, 55)
        s.saturation = clamp((0.38 - a.meanSaturation) * 55, -12, 30)
        s.hue = 0
        let hueAdj = a.hueSaturations.map { sat -> Double in
            sat <= 0 ? 0 : clamp((0.48 - sat) * 60, -22, 26)
        }
        s.satRed = hueAdj[0]; s.satOrange = hueAdj[1]; s.satYellow = hueAdj[2]
        s.satGreen = hueAdj[3]; s.satBlue = hueAdj[4]; s.satMagenta = hueAdj[5]
        // Ciel cramé en contre-jour : calmer le bleu pour garder de la matière.
        if backlight > 0.35 { s.satBlue = clamp(s.satBlue - 12, -35, 26) }

        // Netteté et bruit : piquer sans amplifier le grain.
        let noisy = a.noiseEstimate > 0.018 || iso >= 1600
        s.sharpness = clamp(noisy ? 26 : 48 - a.sharpnessEstimate * 160, 18, 62)
        s.denoise = clamp((a.noiseEstimate - 0.008) * 2600 + (iso >= 3200 ? 45 : iso >= 1600 ? 30 : iso >= 800 ? 15 : 0), 0, 75)
        if isRaw {
            s.noiseReduction = iso >= 3200 || a.noiseEstimate > 0.028 ? 2
                : (iso >= 800 || a.noiseEstimate > 0.016 ? 1 : 0)
            s.quality = max(s.quality, 2)
        }
        s.monochrome = false
        return s
    }

    /// Analyse une photo (RAW via LibRaw, normale via ImageIO) et renvoie
    /// le diagnostic et les réglages automatiques. Hors thread principal.
    static func analyzeAndSettings(url: URL, base: DevelopSettings,
                                   iso: Double) throws -> (PhotoAnalysis, DevelopSettings) {
        let neutral = DevelopSettings()
        let image = try RawEngine.develop(url: url, settings: neutral, halfSize: true)
        guard let analysis = analyze(image: image) else {
            throw NSError(domain: "RAWStudio", code: 20,
                          userInfo: [NSLocalizedDescriptionKey: "Analyse automatique impossible sur cette photo."])
        }
        let isRaw = RawEngine.sniffKind(of: url) == .raw
        return (analysis, settings(for: analysis, base: base, isRaw: isRaw, iso: iso))
    }

    static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double {
        min(hi, max(lo, v))
    }
}
