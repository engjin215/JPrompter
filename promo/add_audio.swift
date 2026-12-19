import AVFoundation
import Foundation

let baseDir = "/Users/engjin/.gemini/antigravity/scratch/VoicePrompter"
let videoPath = "\(baseDir)/JPrompter-Promo-15s.mp4"
let tempOutPath = "\(baseDir)/JPrompter-Promo-15s-with-audio.mp4"
let masterAudioPath = "/tmp/jprompter_master.wav"

let sampleRate: Double = 44100
let duration: Double = 15.0
let totalSamples = Int(sampleRate * duration)

struct VoCue {
    let start: Double
    let text: String
    let path: String
}

let cues: [VoCue] = [
    VoCue(start: 0.25, text: "Meet JPrompter.", path: "/tmp/jp_vo_1.wav"),
    VoCue(start: 2.75, text: "Speak naturally. Every word follows your voice.", path: "/tmp/jp_vo_2.wav"),
    VoCue(start: 6.15, text: "Read right over the lens while recording in HD.", path: "/tmp/jp_vo_3.wav"),
    VoCue(start: 9.55, text: "On Mac, present from the notch with live preview.", path: "/tmp/jp_vo_4.wav"),
    VoCue(start: 12.75, text: "JPrompter. Open source on GitHub.", path: "/tmp/jp_vo_5.wav")
]

func runSay(text: String, outPath: String) {
    try? FileManager.default.removeItem(atPath: outPath)
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    proc.arguments = ["-v", "Daniel", "-r", "195", "--file-format=WAVE", "--data-format=LEI16@44100", "-o", outPath, text]
    try? proc.run()
    proc.waitUntilExit()
}

// 1. Generate Voiceover clips
print("Generating voiceover clips...")
var voRanges: [(start: Double, end: Double)] = []
var voBuffers: [(startSample: Int, samples: [Float])] = []

for cue in cues {
    runSay(text: cue.text, outPath: cue.path)
    let url = URL(fileURLWithPath: cue.path)
    guard let file = try? AVAudioFile(forReading: url) else {
        print("WARN: failed to read \(cue.path)")
        continue
    }
    let readFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: file.fileFormat.sampleRate, channels: file.fileFormat.channelCount, interleaved: false)!
    let frameCount = AVAudioFrameCount(file.length)
    guard let buf = AVAudioPCMBuffer(pcmFormat: readFormat, frameCapacity: frameCount) else { continue }
    try? file.read(into: buf)
    guard let ch0 = buf.floatChannelData?[0] else { continue }
    let count = Int(buf.frameLength)
    var samples = [Float](repeating: 0, count: count)
    memcpy(&samples, ch0, count * MemoryLayout<Float>.size)

    let startSec = cue.start
    let endSec = cue.start + Double(count) / sampleRate
    voRanges.append((start: startSec, end: endSec))
    voBuffers.append((startSample: Int(startSec * sampleRate), samples: samples))
    print("  VO '\(cue.text)' [\(String(format: "%.2f", startSec))s - \(String(format: "%.2f", endSec))s]")
}

// 2. Synthesize warm modern ambient tech BGM + mix VO directly
print("Synthesizing music & mixing master audio...")
let chords: [[Double]] = [
    [261.63, 329.63, 392.00, 493.88], // Cmaj7
    [220.00, 261.63, 329.63, 392.00], // Am7
    [174.61, 220.00, 261.63, 329.63], // Fmaj7
    [196.00, 246.94, 293.66, 329.63]  // G6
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
    padL *= 0.09 * padEnv
    padR *= 0.09 * padEnv

    let beatPhase = t.truncatingRemainder(dividingBy: 0.5)
    let kickEnv = exp(-beatPhase * 12.0)
    let kickFreq = 58.0 + 75.0 * exp(-beatPhase * 28.0)
    let kick = sin(2 * .pi * kickFreq * beatPhase) * kickEnv * 0.11

    let bassEnv = exp(-beatPhase * 3.8)
    let bass = sin(2 * .pi * bassNotes[bar] * t) * bassEnv * 0.10

    let eighth = t.truncatingRemainder(dividingBy: 0.25)
    let arpIdx = Int(t / 0.25) % chord.count
    let arp = sin(2 * .pi * (chord[arpIdx] * 2.0) * t) * exp(-eighth * 11.0) * 0.036

    let masterEnv = min(1.0, t / 0.35) * min(1.0, (duration - t) / 1.1)

    var duck = 1.0
    for r in voRanges {
        if t >= r.start - 0.12 && t <= r.end + 0.2 {
            duck = 0.35
            break
        }
    }

    left[i] = Float((padL + kick + bass + arp * 0.85) * masterEnv * duck)
    right[i] = Float((padR + kick + bass + arp * 1.15) * masterEnv * duck)
}

// Overlay voiceover cleanly
for vo in voBuffers {
    for j in 0..<vo.samples.count {
        let idx = vo.startSample + j
        if idx >= 0 && idx < totalSamples {
            let s = vo.samples[j] * 1.15
            left[idx] = max(-0.98, min(0.98, left[idx] + s))
            right[idx] = max(-0.98, min(0.98, right[idx] + s))
        }
    }
}

// Write stereo float WAV
let audioURL = URL(fileURLWithPath: masterAudioPath)
try? FileManager.default.removeItem(at: audioURL)
let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 2, interleaved: false)!
let mixBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(totalSamples))!
mixBuffer.frameLength = AVAudioFrameCount(totalSamples)
memcpy(mixBuffer.floatChannelData![0], left, totalSamples * MemoryLayout<Float>.size)
memcpy(mixBuffer.floatChannelData![1], right, totalSamples * MemoryLayout<Float>.size)

do {
    let outWav = try AVAudioFile(
        forWriting: audioURL,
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
    try outWav.write(from: mixBuffer)
    if #available(macOS 15.0, *) {
        outWav.close()
    }
}

// Convert WAV -> AAC M4A for clean MP4 muxing
let m4aPath = "/tmp/jprompter_master.m4a"
try? FileManager.default.removeItem(atPath: m4aPath)
let afc = Process()
afc.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
afc.arguments = ["-f", "m4af", "-d", "aac", "-b", "192000", masterAudioPath, m4aPath]
try afc.run()
afc.waitUntilExit()

// 3. Mux 1 video track + 1 master stereo AAC track into MP4
print("Muxing into MP4...")
let composition = AVMutableComposition()
let videoAsset = AVURLAsset(url: URL(fileURLWithPath: videoPath))
let audioAsset = AVURLAsset(url: URL(fileURLWithPath: m4aPath))

let videoTrack = videoAsset.tracks(withMediaType: .video).first!
let audioTrack = audioAsset.tracks(withMediaType: .audio).first!

let dstVideo = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
let dstAudio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!

let vDur = videoAsset.duration
let aDur = audioAsset.duration
print("  videoDur=\(CMTimeGetSeconds(vDur))s audioDur=\(CMTimeGetSeconds(aDur))s")
try dstVideo.insertTimeRange(CMTimeRange(start: .zero, duration: vDur), of: videoTrack, at: .zero)
try dstAudio.insertTimeRange(CMTimeRange(start: .zero, duration: min(vDur, aDur)), of: audioTrack, at: .zero)

let tempOutURL = URL(fileURLWithPath: tempOutPath)
try? FileManager.default.removeItem(at: tempOutURL)

let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality)!
exporter.outputURL = tempOutURL
exporter.outputFileType = .mp4
exporter.shouldOptimizeForNetworkUse = true

let sem = DispatchSemaphore(value: 0)
exporter.exportAsynchronously {
    sem.signal()
}
sem.wait()

if exporter.status == .completed {
    try? FileManager.default.removeItem(atPath: videoPath)
    try FileManager.default.moveItem(atPath: tempOutPath, toPath: videoPath)
    print("SUCCESS WITH AUDIO: \(videoPath)")
} else {
    print("EXPORT FAILED: \(String(describing: exporter.error))")
    exit(1)
}
