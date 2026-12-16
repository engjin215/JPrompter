import Foundation

enum WordAligner {
    /// Common speech-to-text variants for numbers, acronyms, and assignment names
    private static let synonyms: [String: Set<String>] = [
        "1": ["one", "first"],
        "2": ["two", "second"],
        "3": ["three", "third"],
        "4": ["four", "fourth"],
        "5": ["five", "fifth"],
        "7": ["seven"],
        "10": ["ten"],
        "100": ["hundred"],
        "150": ["hundred", "fifty", "percent"],
        "800": ["eight", "hundred"],
        "2000": ["two", "thousand"],
        "12000": ["twelve", "thousand"],
        "22000": ["twenty", "two", "thousand"],
        "25000": ["twenty", "five", "thousand"],
        "30000": ["thirty", "thousand"],
        "50000": ["fifty", "thousand"],
        "150000": ["hundred", "fifty", "thousand"],
        "lamora": ["lumora", "lamoura", "lamorra", "la", "mora", "laura", "amore"],
        "lumora": ["lamora", "lamoura", "lamorra", "la", "mora"],
        "coso": ["koso", "ko", "so", "course", "corso", "cosco", "console", "also"],
        "bai04": ["bai", "04", "four", "o", "zero"],
        "eticket": ["ticket", "e", "tickets", "etickets"],
        "rm12000": ["twelve", "thousand", "ringgit", "rm", "12000"],
        "rm150000": ["hundred", "fifty", "thousand", "ringgit", "rm"],
        "rm450": ["four", "fifty", "ringgit", "rm", "450"],
        "1000": ["ten", "oclock", "am"],
        "luke": ["look", "luck", "luke"],
        "it": ["eye", "tea", "information", "technology"]
    ]

    /// Finds the best new index into `trackableTokens` using the most recent spoken words.
    /// Designed to be responsive, tolerant of misrecognitions, and resistant to wild backward jumps.
    static func findBestIndex(
        currentIndex: Int,
        spokenWords: [String],
        trackableTokens: [ScriptToken]
    ) -> Int? {
        guard !trackableTokens.isEmpty, !spokenWords.isEmpty else { return nil }

        let total = trackableTokens.count
        let safeCurrent = max(0, min(currentIndex, total - 1))

        // Take trailing up to 8 spoken words so we always have plenty of context
        let tail = Array(spokenWords.suffix(8))
        let windowStart = max(0, safeCurrent - 1)
        let windowEnd = min(total - 1, safeCurrent + 30)

        var bestIndex: Int? = nil
        var bestScore: Double = 0.0

        // Try aligning each of the last 4 spoken words (so a weird final token never stalls tracking)
        let maxTailOffset = min(3, tail.count - 1)

        for tailOffset in 0...maxTailOffset {
            let anchorPos = tail.count - 1 - tailOffset
            let anchorWord = tail[anchorPos]
            let recencyBonus = Double(maxTailOffset - tailOffset) * 0.25

            for idx in windowStart...windowEnd {
                let targetWord = trackableTokens[idx].normalized
                let baseSim = wordSimilarity(anchorWord, targetWord)

                if baseSim < 0.65 { continue }

                // Count matching consecutive preceding words
                var contextBonus = 0.0
                var matchedContext = 0
                let lookbackLimit = min(anchorPos, 3)
                if lookbackLimit >= 1 {
                    for offset in 1...lookbackLimit {
                        let sWord = tail[anchorPos - offset]
                        let tIdx = idx - offset
                        if tIdx >= 0 {
                            let sim = wordSimilarity(sWord, trackableTokens[tIdx].normalized)
                            if sim >= 0.65 {
                                contextBonus += sim * (1.0 - Double(offset) * 0.1)
                                matchedContext += 1
                            }
                        }
                    }
                }

                let distance = idx - safeCurrent
                let distancePenalty: Double
                if distance < 0 {
                    distancePenalty = 1.2
                } else if distance <= 6 {
                    distancePenalty = Double(distance) * 0.04
                } else {
                    distancePenalty = 0.24 + Double(distance - 6) * 0.065
                }

                let finalScore = baseSim * 1.6 + contextBonus + recencyBonus - distancePenalty

                // Acceptance rules:
                // - Immediate step forward (0..6 words): very responsive
                // - Medium/far jump (7..30 words): needs multi-word context OR exact unique-ish word
                let isPlausible: Bool
                if distance >= 0 && distance <= 6 {
                    isPlausible = baseSim >= 0.72 || matchedContext >= 1
                } else if distance > 6 {
                    isPlausible = (baseSim >= 0.80 && matchedContext >= 1) || (baseSim == 1.0 && anchorWord.count >= 6)
                } else {
                    isPlausible = matchedContext >= 2 && baseSim >= 0.88
                }

                if isPlausible && finalScore > bestScore {
                    bestScore = finalScore
                    bestIndex = idx
                }
            }
        }

        // Only advance forward (never jump backward unless user taps a word)
        if let candidate = bestIndex, candidate > safeCurrent {
            return candidate
        }

        // Wide recovery pass: if the user skipped a sentence or audio dropped briefly,
        // search further ahead (up to +120 words) for a confident 2+ word phrase match.
        let wideStart = min(total - 1, windowEnd + 1)
        let wideEnd = min(total - 1, safeCurrent + 120)
        if wideStart <= wideEnd && tail.count >= 2 {
            var recoveryIdx: Int? = nil
            var recoveryScore: Double = 0.0

            for idx in wideStart...wideEnd {
                let target = trackableTokens[idx].normalized
                let lastSim = wordSimilarity(tail[tail.count - 1], target)
                if lastSim < 0.78 { continue }

                var hits = 0
                var score = lastSim
                let lookback = min(tail.count - 1, 3)
                for offset in 1...lookback {
                    let tIdx = idx - offset
                    if tIdx >= 0 {
                        let sim = wordSimilarity(tail[tail.count - 1 - offset], trackableTokens[tIdx].normalized)
                        if sim >= 0.72 {
                            hits += 1
                            score += sim
                        }
                    }
                }
                if hits >= 2 && score > recoveryScore {
                    recoveryScore = score
                    recoveryIdx = idx
                }
            }
            if let recovered = recoveryIdx {
                return recovered
            }
        }

        return nil
    }

    static func wordSimilarity(_ spoken: String, _ target: String) -> Double {
        if spoken.isEmpty || target.isEmpty { return 0 }
        if spoken == target { return 1.0 }

        // Check synonym table (handles "Lamora"/"Lumora", "1"/"one", "COSO"/"koso", etc.)
        if let variants = synonyms[target], variants.contains(spoken) {
            return 0.94
        }
        if let variants = synonyms[spoken], variants.contains(target) {
            return 0.94
        }

        // Prefix match for streaming partial results
        let minLen = min(spoken.count, target.count)
        let maxLen = max(spoken.count, target.count)
        if minLen >= 3 && (spoken.hasPrefix(target) || target.hasPrefix(spoken)) {
            return Double(minLen) / Double(maxLen) * 0.92
        }

        if abs(spoken.count - target.count) > max(2, maxLen / 2) {
            return 0
        }

        let dist = levenshtein(spoken, target)
        return max(0.0, 1.0 - Double(dist) / Double(maxLen))
    }

    private static func levenshtein(_ a: String, _ b: String) -> Int {
        let aChars = Array(a)
        let bChars = Array(b)
        let m = aChars.count
        let n = bChars.count
        if m == 0 { return n }
        if n == 0 { return m }

        var prev = Array(0...n)
        var curr = Array(repeating: 0, count: n + 1)

        for i in 1...m {
            curr[0] = i
            for j in 1...n {
                let cost = aChars[i - 1] == bChars[j - 1] ? 0 : 1
                curr[j] = min(
                    prev[j] + 1,
                    curr[j - 1] + 1,
                    prev[j - 1] + cost
                )
            }
            swap(&prev, &curr)
        }
        return prev[n]
    }
}
