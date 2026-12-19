import AppKit
import AVFoundation
import CoreGraphics
import CoreImage
import CoreText
import Foundation

// MARK: - Config
let width = 1920
let height = 1080
let fps: Int32 = 30
let duration: Double = 15.0
let totalFrames = Int(duration * Double(fps))

let outputPath = "/Users/engjin/.gemini/antigravity/scratch/VoicePrompter/JPrompter-Promo-15s.mp4"
let iconPath = "/Users/engjin/.gemini/antigravity/scratch/VoicePrompter/VoicePrompter/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"

let outputURL = URL(fileURLWithPath: outputPath)
try? FileManager.default.removeItem(at: outputURL)

let appIcon = NSImage(contentsOfFile: iconPath)?.cgImage(forProposedRect: nil, context: nil, hints: nil)

// MARK: - Helpers
func clamp(_ x: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { max(lo, min(hi, x)) }
func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
func easeOutCubic(_ t: CGFloat) -> CGFloat {
    let x = clamp(t, 0, 1)
    return 1 - pow(1 - x, 3)
}
func easeInOutCubic(_ t: CGFloat) -> CGFloat {
    let x = clamp(t, 0, 1)
    return x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
}
func progress(_ t: Double, start: Double, end: Double) -> CGFloat {
    clamp(CGFloat((t - start) / max(0.0001, end - start)), 0, 1)
}

func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(red: r / 255.0, green: g / 255.0, blue: b / 255.0, alpha: a)
}

let colorAmber = rgba(255, 199, 56, 1)
let colorAmberSoft = rgba(255, 199, 56, 0.22)
let colorBlue = rgba(52, 120, 246, 1)
let colorWhite = rgba(255, 255, 255, 1)
let colorMuted = rgba(255, 255, 255, 0.58)
let colorDim = rgba(255, 255, 255, 0.28)
let colorRed = rgba(255, 69, 58, 1)
let colorGreen = rgba(48, 209, 88, 1)

func roundedRectPath(_ rect: CGRect, radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func drawRoundedRect(_ ctx: CGContext, rect: CGRect, radius: CGFloat, fill: CGColor? = nil, stroke: CGColor? = nil, lineWidth: CGFloat = 1.5) {
    let path = roundedRectPath(rect, radius: radius)
    ctx.addPath(path)
    if let fill {
        ctx.setFillColor(fill)
        if let stroke {
            ctx.drawPath(using: .fillStroke)
            ctx.addPath(path)
            ctx.setStrokeColor(stroke)
            ctx.setLineWidth(lineWidth)
            ctx.strokePath()
        } else {
            ctx.fillPath()
        }
    } else if let stroke {
        ctx.setStrokeColor(stroke)
        ctx.setLineWidth(lineWidth)
        ctx.strokePath()
    }
}

func drawText(
    _ ctx: CGContext,
    _ string: String,
    size: CGFloat,
    weight: NSFont.Weight = .bold,
    color: CGColor = colorWhite,
    x: CGFloat,
    y: CGFloat,
    align: CTTextAlignment = .left,
    maxWidth: CGFloat = 1400,
    tracking: CGFloat = 0
) {
    let font = NSFont.systemFont(ofSize: size, weight: weight)
    let paragraph = NSMutableParagraphStyle()
    switch align {
    case .center: paragraph.alignment = .center
    case .right: paragraph.alignment = .right
    default: paragraph.alignment = .left
    }

    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: NSColor(cgColor: color) ?? .white,
        .paragraphStyle: paragraph,
        .kern: tracking
    ]
    let attrStr = NSAttributedString(string: string, attributes: attrs)
    let line = CTLineCreateWithAttributedString(attrStr)
    let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)

    var drawX = x
    if align == .center {
        drawX = x - bounds.width / 2
    } else if align == .right {
        drawX = x - bounds.width
    }

    ctx.saveGState()
    ctx.textMatrix = .identity
    ctx.textPosition = CGPoint(x: drawX, y: y)
    CTLineDraw(line, ctx)
    ctx.restoreGState()
}

func drawWrappedHighlightedWords(
    _ ctx: CGContext,
    words: [String],
    activeIndex: Int,
    rect: CGRect,
    fontSize: CGFloat,
    lineHeight: CGFloat,
    wordGap: CGFloat
) {
    let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
    let boldFont = NSFont.systemFont(ofSize: fontSize, weight: .bold)

    var cursorX = rect.minX
    var cursorY = rect.maxY - fontSize

    for (idx, word) in words.enumerated() {
        let isCurrent = idx == activeIndex
        let isSpoken = idx < activeIndex
        let f = isCurrent ? boldFont : font
        let color = isCurrent ? rgba(15, 15, 18, 1) : (isSpoken ? colorDim : colorWhite)

        let attrs: [NSAttributedString.Key: Any] = [
            .font: f,
            .foregroundColor: NSColor(cgColor: color) ?? .white
        ]
        let attrStr = NSAttributedString(string: word, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attrStr)
        let wordWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))

        if cursorX + wordWidth > rect.maxX && cursorX > rect.minX {
            cursorX = rect.minX
            cursorY -= lineHeight
        }
        if cursorY < rect.minY { break }

        if isCurrent {
            let pillRect = CGRect(x: cursorX - 8, y: cursorY - 7, width: wordWidth + 16, height: fontSize + 13)
            drawRoundedRect(ctx, rect: pillRect, radius: 10, fill: colorAmber)
        }

        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: cursorX, y: cursorY)
        CTLineDraw(line, ctx)
        ctx.restoreGState()

        cursorX += wordWidth + wordGap
    }
}

func drawRadialGlow(_ ctx: CGContext, center: CGPoint, radius: CGFloat, color: CGColor) {
    let colors = [color, CGColor(red: 0, green: 0, blue: 0, alpha: 0)] as CFArray
    guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) else { return }
    ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [.drawsAfterEndLocation])
}

func drawBackground(_ ctx: CGContext, t: Double) {
    let colors = [rgba(14, 17, 26, 1), rgba(8, 9, 13, 1)] as CFArray
    if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
        ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: CGFloat(height)), end: CGPoint(x: CGFloat(width), y: 0), options: [])
    }

    let drift = CGFloat(sin(t * 0.55) * 80)
    drawRadialGlow(ctx, center: CGPoint(x: 460 + drift, y: 820), radius: 560, color: rgba(38, 102, 235, 0.22))
    drawRadialGlow(ctx, center: CGPoint(x: 1520 - drift * 0.7, y: 260), radius: 520, color: rgba(255, 184, 28, 0.16))
}

func drawBadge(_ ctx: CGContext, _ text: String, x: CGFloat, y: CGFloat, accent: CGColor = colorAmber) {
    let font = NSFont.systemFont(ofSize: 20, weight: .bold)
    let attr = NSAttributedString(string: text, attributes: [.font: font, .kern: 2.0])
    let line = CTLineCreateWithAttributedString(attr)
    let w = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    let rect = CGRect(x: x, y: y, width: w + 40, height: 42)
    drawRoundedRect(ctx, rect: rect, radius: 21, fill: rgba(255, 255, 255, 0.08), stroke: accent, lineWidth: 1.5)
    drawText(ctx, text, size: 20, weight: .bold, color: accent, x: x + 20, y: y + 13, tracking: 2.0)
}

func drawWaveform(_ ctx: CGContext, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, t: Double, color: CGColor) {
    let bars = 18
    let step = width / CGFloat(bars)
    for i in 0..<bars {
        let phase = t * 9.0 + Double(i) * 0.55
        let amp = CGFloat(0.28 + 0.72 * abs(sin(phase)))
        let h = max(6, height * amp)
        let bx = x + CGFloat(i) * step + 3
        let by = y + (height - h) / 2
        drawRoundedRect(ctx, rect: CGRect(x: bx, y: by, width: max(4, step - 7), height: h), radius: 3, fill: color)
    }
}

func drawIcon(_ ctx: CGContext, rect: CGRect, radius: CGFloat, alpha: CGFloat = 1.0) {
    guard let icon = appIcon else { return }
    ctx.saveGState()
    ctx.setAlpha(alpha)
    ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 50, color: rgba(0, 0, 0, 0.45))
    ctx.addPath(roundedRectPath(rect, radius: radius))
    ctx.clip()
    ctx.draw(icon, in: rect)
    ctx.restoreGState()
}

// MARK: - Scene Renderers
func drawScene1Hero(_ ctx: CGContext, t: Double) {
    let enter = easeOutCubic(progress(t, start: 0.0, end: 0.85))
    let exit = easeInOutCubic(progress(t, start: 2.35, end: 2.85))
    let alpha = enter * (1 - exit)

    ctx.saveGState()
    ctx.setAlpha(alpha)

    let scale = lerp(0.84, 1.0, enter) * lerp(1.0, 1.08, exit)
    let iconSize: CGFloat = 210 * scale
    let iconRect = CGRect(x: CGFloat(width) / 2 - iconSize / 2, y: 560 - iconSize / 2, width: iconSize, height: iconSize)
    drawIcon(ctx, rect: iconRect, radius: iconSize * 0.225, alpha: alpha)

    let titleY = lerp(320, 355, enter)
    drawText(ctx, "JPrompter", size: 112, weight: .heavy, color: colorWhite, x: CGFloat(width) / 2, y: titleY, align: .center, tracking: -2.0)

    let subEnter = easeOutCubic(progress(t, start: 0.35, end: 1.05))
    ctx.saveGState()
    ctx.setAlpha(alpha * subEnter)
    drawText(ctx, "Voice-Following Teleprompter for iOS, iPadOS & macOS", size: 34, weight: .medium, color: colorMuted, x: CGFloat(width) / 2, y: 278, align: .center)
    ctx.restoreGState()

    drawWaveform(ctx, x: CGFloat(width) / 2 - 140, y: 192, width: 280, height: 38, t: t, color: colorAmber)

    ctx.restoreGState()
}

func drawScene2PhoneVoice(_ ctx: CGContext, t: Double) {
    let enter = easeOutCubic(progress(t, start: 2.65, end: 3.35))
    let exit = easeInOutCubic(progress(t, start: 5.75, end: 6.25))
    let alpha = enter * (1 - exit)
    let localT = max(0, t - 2.65)

    ctx.saveGState()
    ctx.setAlpha(alpha)

    // Left: iPhone mockup
    let phoneX = lerp(120, 230, enter) - lerp(0, 60, exit)
    let phoneY: CGFloat = 120
    let phoneW: CGFloat = 410
    let phoneH: CGFloat = 840
    let phoneRect = CGRect(x: phoneX, y: phoneY, width: phoneW, height: phoneH)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -24), blur: 60, color: rgba(0, 0, 0, 0.55))
    drawRoundedRect(ctx, rect: phoneRect, radius: 58, fill: rgba(16, 18, 22, 1), stroke: rgba(255, 255, 255, 0.22), lineWidth: 3)
    ctx.restoreGState()

    let screenRect = phoneRect.insetBy(dx: 14, dy: 14)
    drawRoundedRect(ctx, rect: screenRect, radius: 46, fill: rgba(6, 7, 9, 1))

    // Dynamic Island
    let islandRect = CGRect(x: phoneRect.midX - 56, y: screenRect.maxY - 36, width: 112, height: 28)
    drawRoundedRect(ctx, rect: islandRect, radius: 14, fill: rgba(0, 0, 0, 1))

    // Highlighted reading band
    let bandRect = CGRect(x: screenRect.minX + 14, y: screenRect.maxY - 290, width: screenRect.width - 28, height: 118)
    drawRoundedRect(ctx, rect: bandRect, radius: 14, fill: rgba(255, 199, 56, 0.08), stroke: rgba(255, 199, 56, 0.35), lineWidth: 1.5)

    let words = "Speak naturally and JPrompter moves every single word right with your voice in real time.".split(separator: " ").map(String.init)
    let activeIdx = min(words.count - 1, Int(localT * 4.4))
    let textRect = CGRect(x: screenRect.minX + 26, y: screenRect.minY + 130, width: screenRect.width - 52, height: screenRect.height - 230)
    drawWrappedHighlightedWords(ctx, words: words, activeIndex: activeIdx, rect: textRect, fontSize: 31, lineHeight: 50, wordGap: 10)

    // Bottom live mic pill
    let micCircle = CGRect(x: phoneRect.midX - 30, y: screenRect.minY + 34, width: 60, height: 60)
    let pulse = CGFloat(10 + 10 * abs(sin(t * 8)))
    drawRoundedRect(ctx, rect: micCircle.insetBy(dx: -pulse / 2, dy: -pulse / 2), radius: (60 + pulse) / 2, fill: rgba(255, 199, 56, 0.22))
    drawRoundedRect(ctx, rect: micCircle, radius: 30, fill: colorAmber)
    drawText(ctx, "LIVE", size: 13, weight: .black, color: rgba(15, 15, 18, 1), x: phoneRect.midX, y: screenRect.minY + 59, align: .center)

    // Right: Kinetic callouts
    let textX = lerp(820, 770, enter)
    drawBadge(ctx, "IPHONE & IPAD", x: textX, y: 740, accent: colorAmber)
    drawText(ctx, "Speak.", size: 96, weight: .heavy, color: colorWhite, x: textX, y: 615, tracking: -2)
    drawText(ctx, "It follows.", size: 96, weight: .heavy, color: colorAmber, x: textX, y: 508, tracking: -2)
    drawText(ctx, "Real-time voice tracking with smart fuzzy", size: 32, weight: .medium, color: colorMuted, x: textX, y: 420)
    drawText(ctx, "matching — pause or skip, never lose your spot.", size: 32, weight: .medium, color: colorMuted, x: textX, y: 374)

    drawWaveform(ctx, x: textX, y: 270, width: 320, height: 48, t: t, color: colorAmber)

    ctx.restoreGState()
}

func drawScene3CameraMode(_ ctx: CGContext, t: Double) {
    let enter = easeOutCubic(progress(t, start: 6.05, end: 6.75))
    let exit = easeInOutCubic(progress(t, start: 9.15, end: 9.65))
    let alpha = enter * (1 - exit)
    let localT = max(0, t - 6.05)

    ctx.saveGState()
    ctx.setAlpha(alpha)

    // Left copy
    let textX: CGFloat = 150
    drawBadge(ctx, "BUILT-IN CAMERA", x: textX, y: 740, accent: colorRed)
    drawText(ctx, "Read right", size: 88, weight: .heavy, color: colorWhite, x: textX, y: 615, tracking: -2)
    drawText(ctx, "over the lens.", size: 88, weight: .heavy, color: colorAmber, x: textX, y: 512, tracking: -2)
    drawText(ctx, "Toggle front-camera recording anytime.", size: 32, weight: .medium, color: colorMuted, x: textX, y: 424)
    drawText(ctx, "Shared audio stream — zero mic conflicts.", size: 32, weight: .medium, color: colorMuted, x: textX, y: 378)

    // Feature pills
    drawBadge(ctx, "PORTRAIT & LANDSCAPE", x: textX, y: 268, accent: colorBlue)
    drawBadge(ctx, "AUTO-SAVE TO PHOTOS", x: textX + 350, y: 268, accent: colorGreen)

    // Right: Landscape iPad / iPhone camera prompter mockup
    let devW: CGFloat = 760
    let devH: CGFloat = 460
    let devX = lerp(1100, 1020, enter)
    let devY: CGFloat = 310
    let devRect = CGRect(x: devX, y: devY, width: devW, height: devH)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -20), blur: 55, color: rgba(0, 0, 0, 0.55))
    drawRoundedRect(ctx, rect: devRect, radius: 42, fill: rgba(20, 24, 34, 1), stroke: rgba(255, 255, 255, 0.24), lineWidth: 3)
    ctx.restoreGState()

    let screen = devRect.insetBy(dx: 14, dy: 14)
    // Simulated blurred camera scene gradient
    ctx.saveGState()
    ctx.addPath(roundedRectPath(screen, radius: 30))
    ctx.clip()
    let camColors = [rgba(48, 66, 98, 1), rgba(28, 32, 44, 1)] as CFArray
    if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: camColors, locations: [0, 1]) {
        ctx.drawLinearGradient(g, start: CGPoint(x: screen.minX, y: screen.maxY), end: CGPoint(x: screen.maxX, y: screen.minY), options: [])
    }
    // Stylized silhouette representing speaker
    drawRadialGlow(ctx, center: CGPoint(x: screen.midX, y: screen.midY + 20), radius: 220, color: rgba(255, 199, 56, 0.14))
    ctx.setFillColor(rgba(18, 22, 32, 0.6))
    ctx.fillEllipse(in: CGRect(x: screen.midX - 58, y: screen.midY + 24, width: 116, height: 116))
    ctx.fillEllipse(in: CGRect(x: screen.midX - 135, y: screen.minY - 80, width: 270, height: 220))
    // Scrim overlay
    ctx.setFillColor(rgba(0, 0, 0, 0.42))
    ctx.fill(screen)
    ctx.restoreGState()

    // REC indicator pill
    let sec = Int(localT * 2.2) + 4
    let recPill = CGRect(x: screen.maxX - 136, y: screen.maxY - 52, width: 112, height: 34)
    drawRoundedRect(ctx, rect: recPill, radius: 17, fill: rgba(255, 69, 58, 0.35), stroke: colorRed, lineWidth: 1.5)
    ctx.setFillColor(colorRed)
    ctx.fillEllipse(in: CGRect(x: recPill.minX + 14, y: recPill.midY - 5, width: 10, height: 10))
    drawText(ctx, String(format: "00:%02d", sec), size: 17, weight: .bold, color: colorWhite, x: recPill.minX + 34, y: recPill.minY + 10)

    // Overlaid prompter text
    let words = "Eyes stay close to the lens while JPrompter records smooth 1080p video directly to your Photos.".split(separator: " ").map(String.init)
    let activeIdx = min(words.count - 1, Int(localT * 4.2))
    drawWrappedHighlightedWords(ctx, words: words, activeIndex: activeIdx, rect: CGRect(x: screen.minX + 42, y: screen.minY + 105, width: screen.width - 84, height: screen.height - 175), fontSize: 33, lineHeight: 52, wordGap: 11)

    // Bottom red stop button
    let stopOuter = CGRect(x: screen.midX - 28, y: screen.minY + 20, width: 56, height: 56)
    drawRoundedRect(ctx, rect: stopOuter, radius: 28, stroke: colorWhite, lineWidth: 2.5)
    drawRoundedRect(ctx, rect: stopOuter.insetBy(dx: 16, dy: 16), radius: 6, fill: colorRed)

    ctx.restoreGState()
}

func drawScene4MacNotch(_ ctx: CGContext, t: Double) {
    let enter = easeOutCubic(progress(t, start: 9.45, end: 10.15))
    let exit = easeInOutCubic(progress(t, start: 12.4, end: 12.9))
    let alpha = enter * (1 - exit)
    let localT = max(0, t - 9.45)

    ctx.saveGState()
    ctx.setAlpha(alpha)

    // Title above MacBook
    drawBadge(ctx, "MACOS NOTCH MODE", x: CGFloat(width) / 2 - 142, y: 960, accent: colorAmber)
    drawText(ctx, "Look straight into the webcam.", size: 64, weight: .heavy, color: colorWhite, x: CGFloat(width) / 2, y: 882, align: .center, tracking: -1.5)

    // MacBook screen frame
    let macW: CGFloat = 1280
    let macH: CGFloat = 710
    let macX = CGFloat(width) / 2 - macW / 2
    let macY = lerp(40, 96, enter)
    let macRect = CGRect(x: macX, y: macY, width: macW, height: macH)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -28), blur: 65, color: rgba(0, 0, 0, 0.6))
    drawRoundedRect(ctx, rect: macRect, radius: 34, fill: rgba(18, 22, 32, 1), stroke: rgba(255, 255, 255, 0.2), lineWidth: 3)
    ctx.restoreGState()

    let screen = macRect.insetBy(dx: 16, dy: 16)
    ctx.saveGState()
    ctx.addPath(roundedRectPath(screen, radius: 22))
    ctx.clip()

    // Desktop / slide presentation mock inside MacBook
    let deskColors = [rgba(32, 46, 78, 1), rgba(16, 20, 32, 1)] as CFArray
    if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: deskColors, locations: [0, 1]) {
        ctx.drawLinearGradient(g, start: CGPoint(x: screen.minX, y: screen.maxY), end: CGPoint(x: screen.maxX, y: screen.minY), options: [])
    }

    // Subtle presentation slide card
    let slideRect = CGRect(x: screen.minX + 120, y: screen.minY + 95, width: screen.width - 240, height: 340)
    drawRoundedRect(ctx, rect: slideRect, radius: 20, fill: rgba(255, 255, 255, 0.06), stroke: rgba(255, 255, 255, 0.12), lineWidth: 1.5)
    drawText(ctx, "Quarterly Product Keynote", size: 46, weight: .bold, color: rgba(255, 255, 255, 0.72), x: slideRect.midX, y: slideRect.maxY - 95, align: .center)
    drawText(ctx, "Screen-sharing hidden · Only you see JPrompter", size: 24, weight: .medium, color: rgba(255, 255, 255, 0.42), x: slideRect.midX, y: slideRect.maxY - 148, align: .center)
    drawRoundedRect(ctx, rect: CGRect(x: slideRect.minX + 90, y: slideRect.minY + 60, width: 280, height: 90), radius: 14, fill: rgba(52, 120, 246, 0.25))
    drawRoundedRect(ctx, rect: CGRect(x: slideRect.minX + 410, y: slideRect.minY + 60, width: 280, height: 90), radius: 14, fill: rgba(255, 199, 56, 0.22))
    drawRoundedRect(ctx, rect: CGRect(x: slideRect.minX + 730, y: slideRect.minY + 60, width: 190, height: 90), radius: 14, fill: rgba(48, 209, 88, 0.22))

    // Top menu bar
    ctx.setFillColor(rgba(0, 0, 0, 0.35))
    ctx.fill(CGRect(x: screen.minX, y: screen.maxY - 36, width: screen.width, height: 36))

    // Physical camera notch
    let notchRect = CGRect(x: screen.midX - 95, y: screen.maxY - 34, width: 190, height: 34)
    drawRoundedRect(ctx, rect: notchRect, radius: 10, fill: rgba(0, 0, 0, 1))

    // Textream-style JPrompter floating island dropping straight under notch
    let islandW: CGFloat = 620
    let islandH: CGFloat = 290
    let islandRect = CGRect(x: screen.midX - islandW / 2, y: screen.maxY - islandH, width: islandW, height: islandH)
    drawRoundedRect(ctx, rect: islandRect, radius: 26, fill: rgba(9, 10, 13, 0.96), stroke: rgba(255, 255, 255, 0.18), lineWidth: 1.5)

    // Left / right ears
    ctx.setFillColor(colorRed)
    ctx.fillEllipse(in: CGRect(x: islandRect.minX + 24, y: islandRect.maxY - 26, width: 10, height: 10))
    drawText(ctx, "00:14", size: 15, weight: .bold, color: colorRed, x: islandRect.minX + 42, y: islandRect.maxY - 27)
    drawRoundedRect(ctx, rect: CGRect(x: islandRect.maxX - 94, y: islandRect.maxY - 32, width: 70, height: 24), radius: 12, fill: rgba(255, 69, 58, 0.35))
    drawText(ctx, "STOP", size: 12, weight: .black, color: colorWhite, x: islandRect.maxX - 59, y: islandRect.maxY - 24, align: .center)

    // Scrolling notch words right below camera
    let notchWords = "Welcome everyone! Presenting straight from my Mac notch feels completely natural.".split(separator: " ").map(String.init)
    let activeNotchIdx = min(notchWords.count - 1, Int(localT * 3.8))
    drawWrappedHighlightedWords(ctx, words: notchWords, activeIndex: activeNotchIdx, rect: CGRect(x: islandRect.minX + 34, y: islandRect.maxY - 148, width: islandRect.width - 68, height: 102), fontSize: 26, lineHeight: 40, wordGap: 9)

    // Mirrored live self-preview PiP inside notch island
    let pipRect = CGRect(x: islandRect.midX - 110, y: islandRect.minY + 24, width: 220, height: 112)
    drawRoundedRect(ctx, rect: pipRect, radius: 14, fill: rgba(40, 52, 76, 1), stroke: colorRed, lineWidth: 2)
    ctx.setFillColor(rgba(20, 24, 34, 0.7))
    ctx.fillEllipse(in: CGRect(x: pipRect.midX - 24, y: pipRect.midY - 2, width: 48, height: 48))
    ctx.fillEllipse(in: CGRect(x: pipRect.midX - 56, y: pipRect.minY - 32, width: 112, height: 86))
    drawRoundedRect(ctx, rect: CGRect(x: pipRect.minX + 10, y: pipRect.maxY - 26, width: 52, height: 18), radius: 9, fill: rgba(0, 0, 0, 0.6))
    drawText(ctx, "LIVE", size: 10, weight: .bold, color: colorWhite, x: pipRect.minX + 36, y: pipRect.maxY - 20, align: .center)

    // Bottom amber progress bar
    let prog = clamp(CGFloat(localT / 3.0), 0.15, 1.0)
    drawRoundedRect(ctx, rect: CGRect(x: islandRect.minX + 34, y: islandRect.minY + 8, width: (islandRect.width - 68) * prog, height: 4), radius: 2, fill: colorAmber)

    ctx.restoreGState()
    ctx.restoreGState()
}

func drawScene5Outro(_ ctx: CGContext, t: Double) {
    let enter = easeOutCubic(progress(t, start: 12.75, end: 13.4))
    let alpha = enter

    ctx.saveGState()
    ctx.setAlpha(alpha)

    let scale = lerp(0.9, 1.0, enter)
    let iconSize: CGFloat = 176 * scale
    let iconRect = CGRect(x: CGFloat(width) / 2 - iconSize / 2, y: 635 - iconSize / 2, width: iconSize, height: iconSize)
    drawIcon(ctx, rect: iconRect, radius: iconSize * 0.225, alpha: alpha)

    drawText(ctx, "JPrompter", size: 102, weight: .heavy, color: colorWhite, x: CGFloat(width) / 2, y: 425, align: .center, tracking: -2)
    drawText(ctx, "iPhone  ·  iPad  ·  Mac", size: 36, weight: .semibold, color: colorAmber, x: CGFloat(width) / 2, y: 345, align: .center)
    drawText(ctx, "Open Source  ·  MIT License  ·  SwiftUI", size: 28, weight: .medium, color: colorMuted, x: CGFloat(width) / 2, y: 278, align: .center)
    drawRoundedRect(ctx, rect: CGRect(x: CGFloat(width) / 2 - 300, y: 185, width: 600, height: 56), radius: 28, fill: rgba(255, 255, 255, 0.08), stroke: rgba(255, 255, 255, 0.2), lineWidth: 1.5)
    drawText(ctx, "github.com/engjin215/VoicePrompter", size: 24, weight: .semibold, color: colorWhite, x: CGFloat(width) / 2, y: 205, align: .center)

    ctx.restoreGState()
}

// MARK: - Video Writer
let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
let videoSettings: [String: Any] = [
    AVVideoCodecKey: AVVideoCodecType.h264,
    AVVideoWidthKey: width,
    AVVideoHeightKey: height,
    AVVideoCompressionPropertiesKey: [
        AVVideoAverageBitRateKey: 8_000_000,
        AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
    ]
]
let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
input.expectsMediaDataInRealTime = false

let adaptorAttrs: [String: Any] = [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
    kCVPixelBufferWidthKey as String: width,
    kCVPixelBufferHeightKey as String: height
]
let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: adaptorAttrs)

writer.add(input)
writer.startWriting()
writer.startSession(atSourceTime: .zero)

let colorSpace = CGColorSpaceCreateDeviceRGB()

for frame in 0..<totalFrames {
    while !input.isReadyForMoreMediaData {
        Thread.sleep(forTimeInterval: 0.005)
    }

    var pixelBuffer: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pixelBuffer)
    guard let pb = pixelBuffer else { continue }

    CVPixelBufferLockBaseAddress(pb, [])
    if let baseAddr = CVPixelBufferGetBaseAddress(pb),
       let ctx = CGContext(
           data: baseAddr,
           width: width,
           height: height,
           bitsPerComponent: 8,
           bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
           space: colorSpace,
           bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
       ) {
        let t = Double(frame) / Double(fps)
        drawBackground(ctx, t: t)

        if t < 2.9 { drawScene1Hero(ctx, t: t) }
        if t >= 2.6 && t < 6.3 { drawScene2PhoneVoice(ctx, t: t) }
        if t >= 6.0 && t < 9.7 { drawScene3CameraMode(ctx, t: t) }
        if t >= 9.4 && t < 12.95 { drawScene4MacNotch(ctx, t: t) }
        if t >= 12.7 { drawScene5Outro(ctx, t: t) }
    }
    CVPixelBufferUnlockBaseAddress(pb, [])

    let time = CMTime(value: Int64(frame), timescale: fps)
    adaptor.append(pb, withPresentationTime: time)
}

input.markAsFinished()
let sem = DispatchSemaphore(value: 0)
writer.finishWriting {
    sem.signal()
}
sem.wait()

if writer.status == .completed {
    print("SUCCESS: \(outputPath)")
} else {
    print("FAILED: \(String(describing: writer.error))")
    exit(1)
}
