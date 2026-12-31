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
    // Analyse professionnelle 1.3
    var cornerLuminance: Double = 0
    var vignetteScore: Double = 0     // coins plus sombres que le centre
    var blackLift: Double = 0         // noirs voilés (p1 élevé)
    var hazeScore: Double = 0         // voile atmosphérique / contre-jour voilé
    var tiltDegrees: Double = 0       // horizon penché estimé
    var tiltConfidence: Double = 0
    var hueLuminances: [Double] = [0, 0, 0, 0, 0, 0]
    var skinWeight: Double = 0        // tons chair probables (orange)
    // Soleil et halo 1.4
    var sunDetected: Bool = false
    var sunConfidence: Double = 0     // 0...1
    var sunHaloScore: Double = 0      // force de la couronne lumineuse
    var sunCenterX: Double = 0.5      // 0...1, origine bas-gauche
    var sunCenterY: Double = 0.65
    var sunRadius: Double = 0.045     // fraction du petit côté
    var sunHaloRadius: Double = 0.24

    var diagnostic: String {
        var parts: [String] = []
        if backlightScore > 0.45 {
            parts.append("Contre-jour marqué")
        } else if backlightScore > 0.22 {
            parts.append("Contre-jour léger")
        }
        if sunDetected {
            parts.append("halo du soleil détecté")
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
        if hazeScore > 0.45 { parts.append("voile à percer") }
        if vignetteScore > 0.18 { parts.append("vignettage d'objectif") }
        if tiltConfidence > 0.35, abs(tiltDegrees) > 0.6 {
            parts.append("horizon penché de \(String(format: "%.1f", abs(tiltDegrees)))°")
        }
        if meanSaturation < 0.05 { parts.append("quasi monochrome d'origine") }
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
        var lumGrid: [Double] = []
        var satGrid: [Double] = []
        var warmGrid: [Double] = []
        lumGrid.reserveCapacity(w * h); satGrid.reserveCapacity(w * h); warmGrid.reserveCapacity(w * h)
        var sumL = 0.0, sumSat = 0.0
        var clipHigh = 0, clipLow = 0
        var centerSum = 0.0, centerCount = 0
        var borderSum = 0.0, borderCount = 0
        var neutralR = 0.0, neutralG = 0.0, neutralB = 0.0, neutralCount = 0
        var hueSatSum = [Double](repeating: 0, count: 6)
        var hueLumSum = [Double](repeating: 0, count: 6)
        var hueCount = [Double](repeating: 0, count: 6)
        var cornerSum = 0.0, cornerCount = 0
        var skinCount = 0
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
                lumGrid.append(lum); satGrid.append(sat); warmGrid.append(r - b)
                sumSat += sat
                // Centre (sujet probable) contre bords (fond, ciel).
                let fx = Double(x) / Double(w), fy = Double(y) / Double(h)
                if fx > 0.25, fx < 0.75, fy > 0.25, fy < 0.75 {
                    centerSum += lum; centerCount += 1
                }
                if fx < 0.12 || fx > 0.88 || fy < 0.12 || fy > 0.88 {
                    borderSum += lum; borderCount += 1
                }
                if (fx < 0.14 || fx > 0.86) && (fy < 0.14 || fy > 0.86) {
                    cornerSum += lum; cornerCount += 1
                }
                // Tons chair probables : orange peu saturé, luminance moyenne.
                if r > g, g > b, sat > 0.12, sat < 0.55, lum > 0.18, lum < 0.82 {
                    skinCount += 1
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
                    hueSatSum[best] += sat; hueLumSum[best] += lum; hueCount[best] += 1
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
            a.hueLuminances[i] = hueCount[i] > 20 ? hueLumSum[i] / hueCount[i] : 0
        }
        a.cornerLuminance = cornerCount > 0 ? cornerSum / Double(cornerCount) : a.meanLuminance
        a.vignetteScore = clamp((a.centerLuminance - a.cornerLuminance) * 2.4, 0, 1)
        a.blackLift = percentile(0.01)
        a.hazeScore = clamp(a.blackLift * 2.6 + max(0, 0.62 - a.dynamicRange) * 0.9
                            + a.backlightScore * 0.25, 0, 1)
        a.skinWeight = Double(skinCount) / count
        // Contre-jour : fond nettement plus lumineux que le centre,
        // hautes lumières cramées et ombres présentes en même temps.
        let centerGap = max(0, a.borderLuminance - a.centerLuminance)
        a.backlightScore = clamp(centerGap * 2.2
                                 + min(0.35, a.clippedHighlights * 3)
                                 + min(0.2, a.clippedShadows * 1.2), 0, 1)

        // Soleil et halo : disque quasi cramé, compact, entouré d'une
        // couronne dont la luminance retombe progressivement avec la
        // distance. Ces trois signes ensemble évitent de confondre le
        // soleil avec un ciel blanc, une fenêtre ou un reflet isolé.
        if let maxLum = luminances.last, maxLum > 0.94 {
            let threshold = max(0.94, maxLum - 0.04)
            var coreCount = 0
            var weightedX = 0.0, weightedY = 0.0, weightSum = 0.0, warmSum = 0.0, satSum = 0.0
            var minX = w, maxX = -1, minY = h, maxY = -1
            var brightestIndex = 0
            for idx in lumGrid.indices {
                if lumGrid[idx] > lumGrid[brightestIndex] { brightestIndex = idx }
                guard lumGrid[idx] >= threshold else { continue }
                let x = idx % w, y = idx / w
                let weight = pow(max(0.001, lumGrid[idx] - 0.88), 3)
                coreCount += 1
                weightedX += Double(x) * weight
                weightedY += Double(y) * weight
                weightSum += weight
                warmSum += warmGrid[idx]; satSum += satGrid[idx]
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
            if coreCount >= 3, weightSum > 0, maxX >= minX, maxY >= minY {
                let cx = weightedX / weightSum
                let cy = weightedY / weightSum
                let shortSide = Double(min(w, h))
                let areaFraction = Double(coreCount) / count
                let boxW = Double(maxX - minX + 1)
                let boxH = Double(maxY - minY + 1)
                let compactness = Double(coreCount) / max(1, boxW * boxH)
                let aspect = max(boxW, boxH) / max(1, min(boxW, boxH))
                let warmCore = warmSum / Double(coreCount)

                // Profil radial : couronne proche contre ciel lointain.
                let bounds: [Double] = [0, 0.03, 0.06, 0.10, 0.16, 0.25, 0.38, 0.58]
                var binLum = [Double](repeating: 0, count: bounds.count - 1)
                var binCount = [Double](repeating: 0, count: bounds.count - 1)
                for y in 0..<h {
                    for x in 0..<w {
                        let dx = (Double(x) - cx) / shortSide
                        let dy = (Double(y) - cy) / shortSide
                        let dist = sqrt(dx * dx + dy * dy)
                        for bin in 0..<(bounds.count - 1)
                        where dist >= bounds[bin] && dist < bounds[bin + 1] {
                            binLum[bin] += lumGrid[y * w + x]
                            binCount[bin] += 1
                            break
                        }
                    }
                }
                let profile = (0..<binLum.count).map {
                    binCount[$0] > 0 ? binLum[$0] / binCount[$0] : 0
                }
                let near = max(profile[1], profile[2])
                let farValues = [profile[4], profile[5], profile[6]].filter { $0 > 0 }
                let far = farValues.isEmpty ? a.medianLuminance
                    : farValues.reduce(0, +) / Double(farValues.count)
                let falloff = max(0, near - far)
                a.sunHaloScore = clamp((falloff - 0.035) * 2.7
                                       + min(0.22, a.clippedHighlights * 1.4), 0, 1)

                let peakScore = clamp((maxLum - 0.94) / 0.06, 0, 1)
                let areaScore = areaFraction < 0.0002 ? areaFraction / 0.0002 * 0.6
                    : areaFraction <= 0.05 ? 1
                    : clamp(1 - (areaFraction - 0.05) / 0.09, 0, 1)
                let compactScore = clamp((compactness - 0.16) / 0.55, 0, 1)
                let aspectScore = clamp((3.2 - aspect) / 2.2, 0, 1)
                let falloffScore = clamp((falloff - 0.025) / 0.28, 0, 1)
                let coreSaturation = satSum / Double(coreCount)
                let colorScore = clamp(1 - abs(warmCore - 0.07) * 1.7 - max(0, coreSaturation - 0.38) * 0.8, 0, 1)
                a.sunConfidence = peakScore * 0.22 + areaScore * 0.18
                    + compactScore * 0.18 + aspectScore * 0.12
                    + falloffScore * 0.22 + colorScore * 0.08
                a.sunDetected = a.sunConfidence >= 0.46
                    && a.sunHaloScore >= 0.16
                    && maxLum > 0.962
                    && areaFraction < 0.10
                a.sunCenterX = clamp(cx / Double(max(1, w - 1)), 0, 1)
                // L'analyse lit les lignes du haut vers le bas ; CoreImage
                // compte depuis le bas.
                a.sunCenterY = clamp(1 - cy / Double(max(1, h - 1)), 0, 1)
                a.sunRadius = clamp(sqrt(Double(coreCount) / Double.pi) / shortSide,
                                    0.012, 0.18)
                var haloRadius = clamp(a.sunRadius * 3.6, 0.11, 0.32)
                if falloff > 0.03 {
                    let target = far + falloff * 0.32
                    for bin in 2..<profile.count where profile[bin] > 0 && profile[bin] <= target {
                        haloRadius = clamp(bounds[bin + 1], 0.10, 0.34)
                        break
                    }
                }
                a.sunHaloRadius = max(haloRadius, a.sunRadius * 2.3)
            } else {
                // Point le plus lumineux : géométrie de secours pour le
                // curseur manuel, sans appliquer l'auto à tort.
                a.sunCenterX = Double(brightestIndex % w) / Double(max(1, w - 1))
                a.sunCenterY = 1 - Double(brightestIndex / w) / Double(max(1, h - 1))
            }
        }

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

        // Horizon : les lignes horizontales fortes (horizon, architecture)
        // ont un gradient vertical ; leur écart donne la penchaison.
        var tiltSum = 0.0, tiltWeight = 0.0
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                func lumAt(_ xx: Int, _ yy: Int) -> Double {
                    let i = (yy * w + xx) * 4
                    return (0.2126 * Double(pixels[i]) + 0.7152 * Double(pixels[i + 1])
                            + 0.0722 * Double(pixels[i + 2])) / 255
                }
                let gx = lumAt(x + 1, y) - lumAt(x - 1, y)
                let gy = lumAt(x, y + 1) - lumAt(x, y - 1)
                let mag = abs(gy)
                // Ligne quasi horizontale : gradient surtout vertical.
                if mag > 0.10, abs(gx) < mag * 0.45 {
                    let angle = atan2(gx, gy) * 180 / Double.pi
                    if abs(angle) < 12 {
                        tiltSum += angle * mag
                        tiltWeight += mag
                    }
                }
            }
        }
        if tiltWeight > 0 {
            a.tiltDegrees = tiltSum / tiltWeight
            a.tiltConfidence = clamp(tiltWeight / Double(w * h) * 55, 0, 1)
        }
        return a
    }

    // MARK: - Réglages fins automatiques, adaptés à la photo

    static func settings(for a: PhotoAnalysis, base: DevelopSettings,
                         isRaw: Bool, iso: Double,
                         focalLength: Double = 0, aperture: Double = 0,
                         hasLensInfo: Bool = false) -> DevelopSettings {
        var s = base
        let backlight = a.backlightScore

        // Exposition : viser une médiane équilibrée, sans cramer davantage.
        // En contre-jour on reste modéré, ce sont les ombres qui travaillent.
        let target = 0.42
        var ev = log2(target / max(0.03, a.medianLuminance))
        ev *= (1 - backlight * 0.45)
        if a.clippedHighlights > 0.08 { ev -= 0.35 }
        if a.clippedHighlights > 0.2 { ev -= 0.3 }
        s.exposure = clamp(ev * 0.72, -0.65, 0.75)

        // Contre-jour : déboucher fort les ombres, récupérer les hautes lumières.
        s.shadows = clamp(8 + backlight * 32 + a.clippedShadows * 42, 0, 46)
        s.highlights = clamp(-(6 + backlight * 24 + a.clippedHighlights * 72), -46, 0)
        s.highlightRecovery = true

        // Halo du soleil : intensité calculée depuis la force de la
        // couronne et la confiance de détection. Sans soleil net, zéro,
        // pour ne pas assombrir un ciel ou une lampe par erreur.
        s.sunCenterX = a.sunCenterX
        s.sunCenterY = a.sunCenterY
        s.sunRadius = a.sunRadius
        s.sunHaloRadius = a.sunHaloRadius
        // 1.5 : plafond bas volontaire. En 1.4, 45-96 empilé sur trois
        // masques créait disque gris et anneau jaune-vert sur le soleil.
        s.sunHalo = a.sunDetected
            ? clamp(10 + a.sunHaloScore * 15 + a.sunConfidence * 7
                    + min(4, a.clippedHighlights * 18), 12, 34)
            : 0

        // Balance des noirs et des blancs, tons moyens, gamma, courbe.
        // Noir profond seulement si les ombres ne sont pas déjà bouchées.
        s.blackPoint = a.clippedShadows > 0.12 ? -8 : (a.dynamicRange < 0.5 ? 10 : 5)
        s.whitePoint = a.clippedHighlights > 0.06 ? -7 : (a.dynamicRange < 0.5 ? 9 : 4)
        s.midtones = clamp((0.42 - a.medianLuminance) * 48 + backlight * 10, -16, 26)
        s.gamma = clamp((0.40 - a.meanLuminance) * 28, -14, 18)
        s.curve = clamp(6 + (0.75 - a.dynamicRange) * 20 + backlight * 4, 0, 24)

        // Contraste et clarté : « ça pique », surtout en contre-jour voilé.
        s.contrast = clamp(4 + (0.8 - a.dynamicRange) * 18 + backlight * 3, -3, 18)
        s.clarity = clamp(8 + backlight * 15 + (0.7 - a.dynamicRange) * 10, 4, 26)

        // Balance des blancs d'après les pixels neutres.
        let g = max(0.02, a.neutralGreen)
        let warmCast = (a.neutralRed - a.neutralBlue) / g   // >0 : dominante chaude
        let greenCast = (a.neutralGreen - (a.neutralRed + a.neutralBlue) / 2) / g
        s.temperature = clamp(-warmCast * 52, -17, 17)
        s.tint = clamp(greenCast * 66, -15, 15)

        // Couleurs : vibrance d'abord, saturation ensuite, puis par couleur.
        s.vibrance = clamp((0.38 - a.meanSaturation) * 52 + 4, 0, 22)
        s.saturation = clamp((0.34 - a.meanSaturation) * 34, -8, 12)
        s.hue = 0
        let hueAdj = a.hueSaturations.map { sat -> Double in
            sat <= 0 ? 0 : clamp((0.42 - sat) * 30, -12, 12)
        }
        s.satRed = hueAdj[0]; s.satOrange = hueAdj[1]; s.satYellow = hueAdj[2]
        s.satGreen = hueAdj[3]; s.satBlue = hueAdj[4]; s.satMagenta = hueAdj[5]
        // Ciel cramé en contre-jour : calmer le bleu pour garder de la matière.
        if backlight > 0.35 { s.satBlue = clamp(s.satBlue - 6, -16, 12) }

        // Netteté et bruit : piquer sans amplifier le grain.
        let noisy = a.noiseEstimate > 0.018 || iso >= 1600
        s.sharpness = clamp(noisy ? 16 : 34 - a.sharpnessEstimate * 110, 12, 38)
        s.denoise = clamp((a.noiseEstimate - 0.008) * 1800 + (iso >= 3200 ? 34 : iso >= 1600 ? 22 : iso >= 800 ? 10 : 0), 0, 55)
        if isRaw {
            s.noiseReduction = iso >= 3200 || a.noiseEstimate > 0.028 ? 2
                : (iso >= 800 || a.noiseEstimate > 0.016 ? 1 : 0)
            s.quality = max(s.quality, 2)
        }
        // --- Niveau professionnel 1.3, chaque réglage depuis l'analyse ---

        // Objectif : correction d'après focale et objectif connu.
        if focalLength > 0 || hasLensInfo {
            s.lensCorrection = hasLensInfo ? 45 : 25
            // Grand-angle : distorsion en barillet à corriger ; télé : faible.
            s.distortion = focalLength > 0 && focalLength < 20 ? 11
                : focalLength < 28 ? 6 : focalLength > 85 ? -2 : 2
        } else {
            s.lensCorrection = 12
            s.distortion = 0
        }
        // Vignettage mesuré dans les coins + grande ouverture.
        s.vignetting = clamp(a.vignetteScore * 42
                             + (aperture > 0 && aperture <= 2.8 ? 8 : 0), 0, 42)
        // Aberration chromatique : bords durs et hautes lumières cramées.
        s.chromaticAberration = clamp(14 + a.clippedHighlights * 110
                                      + (focalLength > 0 && focalLength < 24 ? 10 : 0), 8, 42)
        // Texture : détail fin, douceur si peau probable ou bruit.
        s.texture = a.skinWeight > 0.10 ? -7
            : clamp(7 + (0.55 - a.dynamicRange) * 10 - (noisy ? 10 : 0), -6, 18)
        // Déhaze : voile mesuré (noirs relevés, dynamique écrasée).
        s.dehaze = clamp(a.hazeScore * 27 + backlight * 6, 0, 30)
        // Courbe par canal RVB : équilibre les dominantes résiduelles.
        s.curveRed = clamp(-warmCast * 24, -13, 13)
        s.curveBlue = clamp(warmCast * 24, -13, 13)
        s.curveGreen = clamp(-greenCast * 26, -13, 13)
        // HSL complet : teinte et luminance par famille, en plus de la
        // saturation déjà calculée. Ciel bleu trop clair assombri,
        // verdure relevée, peau protégée.
        let lumAdj = a.hueLuminances.map { lum -> Double in
            lum <= 0 ? 0 : clamp((0.46 - lum) * 28, -13, 13)
        }
        s.lumRed = lumAdj[0]; s.lumOrange = a.skinWeight > 0.08 ? clamp(lumAdj[1], -5, 7) : lumAdj[1]
        s.lumYellow = lumAdj[2]; s.lumGreen = lumAdj[3]
        s.lumBlue = backlight > 0.3 ? clamp(lumAdj[4] - 7, -17, 11) : lumAdj[4]
        s.lumMagenta = lumAdj[5]
        s.hueRed = clamp(-warmCast * 8, -6, 6)
        s.hueOrange = a.skinWeight > 0.08 ? -2 : 0
        s.hueYellow = clamp(-warmCast * 5, -5, 5)
        s.hueGreen = clamp(greenCast * 10, -7, 7)
        s.hueBlue = backlight > 0.3 ? 3 : 0
        s.hueMagenta = clamp(-greenCast * 7, -6, 6)
        // Bruit luminance et couleur séparés, masquage de netteté.
        s.noiseLuminance = s.denoise
        s.noiseColor = clamp(s.denoise * 0.8 + (iso >= 1600 ? 12 : 0), 0, 60)
        s.sharpenMasking = clamp(noisy ? 68 : (a.skinWeight > 0.10 ? 58 : 42), 25, 80)
        // Noir et blanc seulement si la photo est quasi monochrome.
        s.monochrome = a.meanSaturation < 0.05
        // Grain argentique si adapté : hauts ISO ou noir et blanc.
        s.grain = s.monochrome ? 12 : (iso >= 3200 ? 8 : (noisy ? 4 : 0))
        // Horizon : redressement seulement si la détection est sûre.
        if a.tiltConfidence > 0.35, abs(a.tiltDegrees) > 0.6, abs(a.tiltDegrees) < 8 {
            s.straighten = clamp(-a.tiltDegrees, -8, 8)
            // Recadrage suggéré pour absorber les coins du redressement.
            s.cropInset = max(s.cropInset, min(9, abs(a.tiltDegrees) * 2.2))
        } else {
            s.straighten = 0
        }
        return s
    }

    /// Analyse une photo (RAW via LibRaw, normale via ImageIO) et renvoie
    /// le diagnostic et les réglages automatiques. Hors thread principal.
    static func analyzeAndSettings(url: URL, base: DevelopSettings,
                                   iso: Double, focalLength: Double = 0,
                                   aperture: Double = 0,
                                   hasLensInfo: Bool = false) throws -> (PhotoAnalysis, DevelopSettings) {
        let neutral = DevelopSettings()
        let image = try RawEngine.develop(url: url, settings: neutral, halfSize: true)
        guard let analysis = analyze(image: image) else {
            throw NSError(domain: "RAWStudio", code: 20,
                          userInfo: [NSLocalizedDescriptionKey: "Analyse automatique impossible sur cette photo."])
        }
        let isRaw = RawEngine.sniffKind(of: url) == .raw
        return (analysis, settings(for: analysis, base: base, isRaw: isRaw, iso: iso,
                                   focalLength: focalLength, aperture: aperture,
                                   hasLensInfo: hasLensInfo))
    }

    static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double {
        min(hi, max(lo, v))
    }
}
