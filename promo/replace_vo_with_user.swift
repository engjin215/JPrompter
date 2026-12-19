import AVFoundation
import Foundation

let baseDir = "/Users/engjin/.gemini/antigravity/scratch/VoicePrompter"
let videoPath = "\(baseDir)/JPrompter-Promo-15s.mp4"
let tempOutPath = "\(baseDir)/JPrompter-Promo-15s-uservo.mp4"
let userAudioM4A = "/Users/engjin/.gemini/antigravity/brain/0cf20c27-45c6-49e0-bba2-41197558788a/.user_uploaded/uploaded_media_1797676226761.m4a"
let userWavPath = "/tmp/jp_user_vo.wav"
let masterWavPath = "/tmp/jp_user_master.wav"
let masterM4APath = "/tmp/jp_user_master.m4a"

let sampleRate: Double = 44100
let duration: Double = 15.0
let totalSamples = Int(sampleRate * duration)

// 1. Convert uploaded M4A to clean 44.1kHz mono float WAV via afconvert
try? FileManager.default.removeItem(atPath: userWavPath)
let cnv = Process()
cnv.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
cnv.arguments = ["-f", "WAVE", "-d", "LEI16@44100", "-c", "1", userAudioM4A, userWavPath]
try cnv.run()
cnv.waitUntilExit()

// 2. Read user audio samples
let inFile = try AVAudioFile(forReading: URL(fileURLWithPath: userWavPath))
let readFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
let inCount = AVAudioFrameCount(inFile.length)
let inBuf = AVAudioPCMBuffer(pcmFormat: readFmt, frameCapacity: inCount)!
try inFile.read(into: inBuf)
let rawPtr = inBuf.floatChannelData![0]
let n = Int(inBuf.frameLength)
var userSamples = [Float](repeating: 0, count: n)
memcpy(&userSamples, rawPtr, n * MemoryLayout<Float>.size)

print("Loaded user recording: \(String(format: "%.2f", Double(n) / sampleRate))s (\(n) samples)")

// Gentle peak normalization + compute short-term RMS envelope for trimming leading/trailing silence
var maxAbs: Float = 0.001
for s in userSamples { maxAbs = max(maxAbs, abs(s)) }
let gain = min(3.5, 0.88 / maxAbs)
for i in 0..<n { userSamples[i] *= gain }

// Slice manually by the 5 spoken lines with silence-snapped trim
let roughSlices: [(start: Double, end: Double, targetStart: Double, maxDur: Double, label: String)] = [
    (0.60, 2.70, 0.25, 2.35, "Meet JPrompter"),
    (2.75, 7.20, 2.65, 3.35, "Speak naturally..."),
    (7.25, 11.10, 6.08, 3.30, "Read right over the lens..."),
    (11.15, 15.80, 9.45, 3.20, "On Mac, present from the notch..."),
    (15.85, 20.10, 12.72, 2.22, "JPrompter. Open source on GitHub.")
]

func trimSilence(_ slice: [Float], threshold: Float = 0.025) -> [Float] {
    guard !slice.isEmpty else { return slice }
    var first = 0
    var last = slice.count - 1
    while first < last && abs(slice[first]) < threshold { first += 1 }
    while last > first && abs(slice[last]) < threshold { last -= 1 }
    let pad = Int(0.05 * sampleRate)
    first = max(0, first - pad)
    last = min(slice.count - 1, last + pad)
    return Array(slice[first...last])
}

func timeStretchPreservePitch(_ input: [Float], targetLength: Int) -> [Float] {
    guard input.count > 1, targetLength > 1 else { return input }
    let rate = Float(input.count) / Float(targetLength)
    if abs(rate - 1.0) < 0.03 { return input }

    let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
    guard let srcBuf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(input.count)) else { return input }
    srcBuf.frameLength = AVAudioFrameCount(input.count)
    memcpy(srcBuf.floatChannelData![0], input, input.count * MemoryLayout<Float>.size)

    let engine = AVAudioEngine()
    let player = AVAudioPlayerNode()
    let timePitch = AVAudioUnitTimePitch()
    timePitch.rate = max(0.5, min(2.0, rate))
    timePitch.pitch = 0 // Preserve exact natural voice pitch!

    engine.attach(player)
    engine.attach(timePitch)
    engine.connect(player, to: timePitch, format: fmt)
    engine.connect(timePitch, to: engine.mainMixerNode, format: fmt)

    do {
        try engine.enableManualRenderingMode(.offline, format: fmt, maximumFrameCount: 4096)
        try engine.start()
        player.scheduleBuffer(srcBuf, at: nil, options: .interrupts, completionHandler: nil)
        player.play()

        var output: [Float] = []
        output.reserveCapacity(targetLength + 4096)
        let renderBuf = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 4096)!

        while output.count < targetLength {
            let remaining = AVAudioFrameCount(min(4096, targetLength - output.count))
            let status = try engine.renderOffline(remaining, to: renderBuf)
            switch status {
            case .success:
                let c = Int(renderBuf.frameLength)
                let ptr = renderBuf.floatChannelData![0]
                for i in 0..<c { output.append(ptr[i]) }
            case .insufficientDataFromInputNode:
                continue
            default:
                engine.stop()
                return output.isEmpty ? input : output
            }
        }
        engine.stop()
        return output
    } catch {
        print("WARN: pitch-preserving stretch failed: \(error)")
        return input
    }
}

func compressInternalPauses(_ slice: [Float], threshold: Float = 0.025, maxPauseSec: Double = 0.14) -> [Float] {
    let maxPauseSamples = Int(maxPauseSec * sampleRate)
    var out: [Float] = []
    out.reserveCapacity(slice.count)
    var silentRun = 0
    for s in slice {
        if abs(s) < threshold {
            silentRun += 1
            if silentRun <= maxPauseSamples {
                out.append(s)
            }
        } else {
            silentRun = 0
            out.append(s)
        }
    }
    return out
}

var voBuffers: [(startSample: Int, samples: [Float])] = []
var voRanges: [(start: Double, end: Double)] = []

for seg in roughSlices {
    let i0 = max(0, min(n - 1, Int(seg.start * sampleRate)))
    let i1 = max(i0 + 1, min(n, Int(seg.end * sampleRate)))
    var chunk = trimSilence(Array(userSamples[i0..<i1]))
    chunk = compressInternalPauses(chunk)
    let rawDur = Double(chunk.count) / sampleRate

    // Gently fit to scene slot with pitch-preserving time stretch (natural voice!)
    if rawDur > seg.maxDur {
        let targetLen = Int(seg.maxDur * sampleRate)
        chunk = timeStretchPreservePitch(chunk, targetLength: targetLen)
    }

    // Tiny 15ms fade in/out to prevent clicks
    let fade = min(chunk.count / 4, Int(0.015 * sampleRate))
    for k in 0..<fade {
        let w = Float(k) / Float(max(1, fade))
        chunk[k] *= w
        chunk[chunk.count - 1 - k] *= w
    }

    let finalDur = Double(chunk.count) / sampleRate
    let startSample = Int(seg.targetStart * sampleRate)
    voBuffers.append((startSample: startSample, samples: chunk))
    voRanges.append((start: seg.targetStart, end: seg.targetStart + finalDur))
    print("  \(seg.label): raw=\(String(format: "%.2f", rawDur))s -> [\(String(format: "%.2f", seg.targetStart))s - \(String(format: "%.2f", seg.targetStart + finalDur))s]")
}

// 3. Synthesize warm ambient tech BGM (same clean royalty-free groove)
let chords: [[Double]] = [
    [261.63, 329.63, 392.00, 493.88],
    [220.00, 261.63, 329.63, 392.00],
    [174.61, 220.00, 261.63, 329.63],
    [196.00, 246.94, 293.66, 329.63]
]
let bassNotes: [Double] = [130.81, 110.00, 87.31, 98.00]

var left = [Float](repeating: 0, count: totalSamples)
var right = [Float](repeating: 0, count: totalSamples)

for i in 0..<totalSamples {
    let t = Double(i) / sampleRate
    let bar = Int(t / 3.75) % chords.count
    let chord = chords[bar]
    let barLocal = t.truncatingRemainder(dividingBy: 3.75)

    let padEnv = min(1.0, barLocal / 0.35) * min(1.0, (3.75 - barLocal) / 0.35)
    var padL = 0.0
    var padR = 0.0
    for (ci, freq) in chord.enumerated() {
        let detune = (ci % 2 == 0) ? 1.0018 : 0.9982
        let tone = sin(2 * .pi * freq * t) * 0.55 + sin(2 * .pi * freq * detune * t) * 0.45
        let pan = Double(ci) / Double(max(1, chord.count - 1))
        padL += tone * (1.0 - pan * 0.4)
        padR += tone * (0.6 + pan * 0.4)
    }
    padL *= 0.085 * padEnv
    padR *= 0.085 * padEnv

    let beatPhase = t.truncatingRemainder(dividingBy: 0.5)
    let kick = sin(2 * .pi * (58.0 + 75.0 * exp(-beatPhase * 28.0)) * beatPhase) * exp(-beatPhase * 12.0) * 0.10
    let bass = sin(2 * .pi * bassNotes[bar] * t) * exp(-beatPhase * 3.8) * 0.09
    let eighth = t.truncatingRemainder(dividingBy: 0.25)
    let arp = sin(2 * .pi * (chord[Int(t / 0.25) % chord.count] * 2.0) * t) * exp(-eighth * 11.0) * 0.032

    let masterEnv = min(1.0, t / 0.35) * min(1.0, (duration - t) / 1.1)

    var duck = 1.0
    for r in voRanges {
        if t >= r.start - 0.10 && t <= r.end + 0.16 {
            duck = 0.30
            break
        }
    }

    left[i] = Float((padL + kick + bass + arp * 0.85) * masterEnv * duck)
    right[i] = Float((padR + kick + bass + arp * 1.15) * masterEnv * duck)
}

// Mix user voice on top cleanly
for vo in voBuffers {
    for j in 0..<vo.samples.count {
        let idx = vo.startSample + j
        if idx >= 0 && idx < totalSamples {
            let s = vo.samples[j] * 1.05
            left[idx] = max(-0.98, min(0.98, left[idx] + s))
            right[idx] = max(-0.98, min(0.98, right[idx] + s))
        }
    }
}

// Write stereo WAV and flush cleanly
let wavURL = URL(fileURLWithPath: masterWavPath)
try? FileManager.default.removeItem(at: wavURL)
let outFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 2, interleaved: false)!
let mixBuf = AVAudioPCMBuffer(pcmFormat: outFmt, frameCapacity: AVAudioFrameCount(totalSamples))!
mixBuf.frameLength = AVAudioFrameCount(totalSamples)
memcpy(mixBuf.floatChannelData![0], left, totalSamples * MemoryLayout<Float>.size)
memcpy(mixBuf.floatChannelData![1], right, totalSamples * MemoryLayout<Float>.size)

do {
    let outWav = try AVAudioFile(
        forWriting: wavURL,
        settings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ],
        commonFormat: .pcmFormatFloat32,
        interleaved: false
    )
    try outWav.write(from: mixBuf)
    if #available(macOS 15.0, *) { outWav.close() }
}

// Convert WAV -> AAC M4A
try? FileManager.default.removeItem(atPath: masterM4APath)
let afc = Process()
afc.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
afc.arguments = ["-f", "m4af", "-d", "aac", "-b", "192000", masterWavPath, masterM4APath]
try afc.run()
afc.waitUntilExit()

// 4. Mux existing VIDEO track + NEW user-voice stereo audio track
let composition = AVMutableComposition()
let videoAsset = AVURLAsset(url: URL(fileURLWithPath: videoPath))
let audioAsset = AVURLAsset(url: URL(fileURLWithPath: masterM4APath))

let vTrack = videoAsset.tracks(withMediaType: .video).first!
let aTrack = audioAsset.tracks(withMediaType: .audio).first!

let dstV = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
let dstA = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!

let vDur = videoAsset.duration
let aDur = audioAsset.duration
try dstV.insertTimeRange(CMTimeRange(start: .zero, duration: vDur), of: vTrack, at: .zero)
try dstA.insertTimeRange(CMTimeRange(start: .zero, duration: min(vDur, aDur)), of: aTrack, at: .zero)

let tempOutURL = URL(fileURLWithPath: tempOutPath)
try? FileManager.default.removeItem(at: tempOutURL)

let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality)!
exporter.outputURL = tempOutURL
exporter.outputFileType = .mp4
exporter.shouldOptimizeForNetworkUse = true

let sem = DispatchSemaphore(value: 0)
exporter.exportAsynchronously { sem.signal() }
sem.wait()

if exporter.status == .completed {
    try? FileManager.default.removeItem(atPath: videoPath)
    try FileManager.default.moveItem(atPath: tempOutPath, toPath: videoPath)
    print("SUCCESS WITH USER VOICE: \(videoPath)")
} else {
    print("EXPORT FAILED: \(String(describing: exporter.error))")
    exit(1)
}
