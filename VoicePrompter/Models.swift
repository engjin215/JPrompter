import Foundation
import SwiftUI

enum LineRole: String, Codable {
    case speak      // Lines spoken by the user (tracked by voice)
    case cue        // Other characters' lines / stage cues (shown dimmed, skipped by tracker)
    case heading    // Section / transition marker (shown as subtle pill, skipped by tracker)
}

struct ScriptToken: Identifiable, Hashable {
    let id: Int                 // Unique sequential index across the entire script
    let lineIndex: Int          // Index into lines array
    let text: String            // Original display word
    let normalized: String      // Normalized word for matching (empty if non-speakable)
    let isTrackable: Bool       // True only for spoken user words
}

struct ScriptLine: Identifiable, Hashable {
    let id: Int
    let role: LineRole
    let speakerTag: String?     // e.g. "LUKE", "MARCUS", "TRANSITION"
    let rawText: String
    let tokens: [ScriptToken]
}

struct ScriptPreset: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let badge: String
    let rawScript: String
}

struct SavedScript: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var title: String
    var body: String
    var updatedAt: Date = Date()
}

struct PrompterSettings: Codable, Equatable {
    var fontSize: Double = 32
    var lineSpacing: Double = 14
    var horizontalPadding: Double = 22
    var readingBandPosition: Double = 0.28  // 0.15 (near top/camera) to 0.50 (middle)
    var localeIdentifier: String = "en-US"
    var mirrorHorizontally: Bool = false
    var showTranscriptBar: Bool = true
    var showCueLines: Bool = true
    var fallbackSpeedWPM: Double = 135      // Gentle manual fallback scroll speed
    var keepAwake: Bool = true
    var autoHighlightWords: Bool = true
    var cameraOverlayDim: Double = 0.48
    var notchWidth: Double = 520
    var notchFontSize: Double = 22
    var notchHideFromScreenShare: Bool = true
}

enum ScriptParser {
    /// Parses a structured script where:
    /// - Lines starting with `## ` are headings
    /// - Lines starting with `[CUE] ` are dimmed cue lines (skipped by voice tracker)
    /// - Empty lines create breathing room
    /// - All other lines are spoken lines tracked by voice
    static func parse(_ raw: String) -> (lines: [ScriptLine], trackableTokens: [ScriptToken]) {
        let rawLines = raw.components(separatedBy: .newlines)
        var parsedLines: [ScriptLine] = []
        var trackable: [ScriptToken] = []
        var nextTokenID = 0

        for rawLine in rawLines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }

            let lineIndex = parsedLines.count

            if trimmed.hasPrefix("## ") {
                let title = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                parsedLines.append(ScriptLine(
                    id: lineIndex,
                    role: .heading,
                    speakerTag: nil,
                    rawText: title,
                    tokens: []
                ))
                continue
            }

            if trimmed.hasPrefix("[CUE]") {
                let body = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                var tag: String? = "CUE"
                var content = body
                if let colonIdx = body.firstIndex(of: ":"), body.distance(from: body.startIndex, to: colonIdx) <= 24 {
                    tag = String(body[..<colonIdx]).trimmingCharacters(in: .whitespaces).uppercased()
                    content = String(body[body.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
                }
                parsedLines.append(ScriptLine(
                    id: lineIndex,
                    role: .cue,
                    speakerTag: tag,
                    rawText: content,
                    tokens: []
                ))
                continue
            }

            // Spoken line: optional "LUKE: " prefix kept only as a small speaker tag
            var tag: String? = nil
            var spokenText = trimmed
            if let colonIdx = trimmed.firstIndex(of: ":"),
               trimmed.distance(from: trimmed.startIndex, to: colonIdx) <= 18 {
                let candidate = String(trimmed[..<colonIdx]).trimmingCharacters(in: .whitespaces)
                if candidate == candidate.uppercased() && candidate.count >= 2 && candidate.allSatisfy({ $0.isLetter || $0.isWhitespace }) {
                    tag = candidate
                    spokenText = String(trimmed[trimmed.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
                }
            }

            let words = spokenText.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            var lineTokens: [ScriptToken] = []

            for word in words {
                let norm = TextNormalizer.normalize(word)
                let isTrack = !norm.isEmpty
                let token = ScriptToken(
                    id: nextTokenID,
                    lineIndex: lineIndex,
                    text: word,
                    normalized: norm,
                    isTrackable: isTrack
                )
                nextTokenID += 1
                lineTokens.append(token)
                if isTrack {
                    trackable.append(token)
                }
            }

            parsedLines.append(ScriptLine(
                id: lineIndex,
                role: .speak,
                speakerTag: tag,
                rawText: spokenText,
                tokens: lineTokens
            ))
        }

        return (parsedLines, trackable)
    }
}

enum TextNormalizer {
    static func normalize(_ raw: String) -> String {
        let lower = raw
            .lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "‘", with: "'")
            .replacingOccurrences(of: "“", with: "")
            .replacingOccurrences(of: "”", with: "")
            .replacingOccurrences(of: "—", with: " ")
            .replacingOccurrences(of: "–", with: " ")
            .replacingOccurrences(of: "-", with: " ")

        let allowed = lower.unicodeScalars.filter { scalar in
            CharacterSet.alphanumerics.contains(scalar)
        }
        return String(String.UnicodeScalarView(allowed))
    }

    static func tokenizeSpeech(_ text: String) -> [String] {
        text
            .replacingOccurrences(of: "—", with: " ")
            .replacingOccurrences(of: "–", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .map { normalize(String($0)) }
            .filter { !$0.isEmpty }
    }
}
