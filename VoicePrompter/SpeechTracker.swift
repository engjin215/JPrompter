import AVFoundation
import Foundation
import Speech
import SwiftUI

@MainActor
final class SpeechTracker: ObservableObject {
    @Published var isListening: Bool = false
    @Published var audioLevel: Float = 0.0
    @Published var liveTranscriptTail: String = ""
    @Published var statusMessage: String? = nil
    @Published var permissionError: String? = nil
    @Published var heardCount: Int = 0

    var onWordsRecognized: (([String]) -> Void)?

    private var audioEngine = AVAudioEngine()
    private var speechRecognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var activeSessionID: UUID = UUID()
    private var restartTimer: Timer?
    private var currentLocaleIdentifier: String = "en-US"
    private var wantsListening: Bool = false
    private var usingExternalAudio: Bool = false
    private var isTapInstalled: Bool = false
    private var isRestarting: Bool = false
    private var configObserver: NSObjectProtocol?
    private let requestLock = NSLock()
    private var threadSafeRequest: SFSpeechAudioBufferRecognitionRequest?

    private func setCurrentRequest(_ request: SFSpeechAudioBufferRecognitionRequest?) {
        requestLock.lock()
        threadSafeRequest = request
        requestLock.unlock()
        recognitionRequest = request
    }

    nonisolated private func appendAudioBufferSafely(_ buffer: AVAudioPCMBuffer) {
        // Note: audioEngine tap runs on a realtime audio thread
        Task { @MainActor [weak self] in
            self?.recognitionRequest?.append(buffer)
        }
    }

    func requestPermissionsAndStart(localeIdentifier: String, externalAudio: Bool = false) {
        currentLocaleIdentifier = localeIdentifier
        usingExternalAudio = externalAudio
        permissionError = nil
        heardCount = 0
        statusMessage = "Requesting permissions..."

        SFSpeechRecognizer.requestAuthorization { [weak self] authStatus in
            DispatchQueue.main.async {
                guard let self else { return }
                switch authStatus {
                case .authorized:
                    if externalAudio {
                        self.wantsListening = true
                        self.rotateRecognitionOnly()
                    } else {
                        self.requestMicrophoneAndStart()
                    }
                case .denied:
                    self.permissionError = "Speech recognition permission denied. Enable it in Settings → Privacy → Speech Recognition."
                    self.statusMessage = nil
                case .restricted:
                    self.permissionError = "Speech recognition is restricted on this device."
                    self.statusMessage = nil
                case .notDetermined:
                    self.permissionError = "Speech recognition permission not granted."
                    self.statusMessage = nil
                @unknown default:
                    self.permissionError = "Unable to access speech recognition."
                    self.statusMessage = nil
                }
            }
        }
    }

    func appendExternalSampleBuffer(_ sampleBuffer: CMSampleBuffer) {
        guard usingExternalAudio, wantsListening else { return }
        requestLock.lock()
        let req = threadSafeRequest
        requestLock.unlock()
        req?.appendAudioSampleBuffer(sampleBuffer)
        updateAudioLevel(sampleBuffer: sampleBuffer)
    }

    private func requestMicrophoneAndStart() {
        AVAudioApplication.requestRecordPermission { [weak self] granted in
            DispatchQueue.main.async {
                guard let self else { return }
                if granted {
                    self.wantsListening = true
                    self.startAudioEngineIfNeeded()
                } else {
                    self.permissionError = "Microphone permission denied. Enable it in Settings → Privacy → Microphone."
                    self.statusMessage = nil
                }
            }
        }
    }

    func stop() {
        wantsListening = false
        isRestarting = false
        activeSessionID = UUID() // invalidate any in-flight callbacks immediately
        restartTimer?.invalidate()
        restartTimer = nil

        cleanupRecognitionOnly()

        if audioEngine.isRunning {
            audioEngine.stop()
        }
        if isTapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            isTapInstalled = false
        }

        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif

        isListening = false
        usingExternalAudio = false
        audioLevel = 0.0
        statusMessage = nil

        if let configObserver {
            NotificationCenter.default.removeObserver(configObserver)
            self.configObserver = nil
        }
    }

    func updateLocale(_ localeIdentifier: String) {
        guard localeIdentifier != currentLocaleIdentifier else { return }
        currentLocaleIdentifier = localeIdentifier
        if wantsListening {
            rotateRecognitionOnly()
        }
    }

    /// Starts AVAudioEngine once and keeps it running continuously so recognition
    /// task rotations never drop audio or stall the microphone.
    private func startAudioEngineIfNeeded() {
        if audioEngine.isRunning && isTapInstalled {
            rotateRecognitionOnly()
            return
        }

        #if os(iOS)
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: [.duckOthers, .allowBluetoothHFP])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            permissionError = "Audio session error: \(error.localizedDescription)"
            isListening = false
            return
        }
        #endif

        if audioEngine.isRunning {
            audioEngine.stop()
        }
        if isTapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            isTapInstalled = false
        }

        let inputNode = audioEngine.inputNode
        let recordingFormat = inputNode.outputFormat(forBus: 0)

        guard recordingFormat.sampleRate > 0 && recordingFormat.channelCount > 0 else {
            permissionError = "No microphone input detected. Check Settings → Sound → Input."
            isListening = false
            return
        }

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak self] buffer, _ in
            guard let self else { return }
            self.requestLock.lock()
            let req = self.threadSafeRequest
            self.requestLock.unlock()
            req?.append(buffer)
            self.updateAudioLevel(buffer: buffer)
        }
        isTapInstalled = true

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            permissionError = "Microphone engine failed: \(error.localizedDescription)"
            stop()
            return
        }

        if configObserver == nil {
            configObserver = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange,
                object: audioEngine,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.wantsListening, !self.usingExternalAudio else { return }
                    self.statusMessage = "Audio route changed — reconnecting..."
                    if self.audioEngine.isRunning {
                        self.audioEngine.stop()
                    }
                    if self.isTapInstalled {
                        self.audioEngine.inputNode.removeTap(onBus: 0)
                        self.isTapInstalled = false
                    }
                    self.startAudioEngineIfNeeded()
                }
            }
        }

        rotateRecognitionOnly()
    }

    /// Cleanly rotates ONLY the SFSpeech recognition request/task while keeping
    /// the underlying audio stream alive. Uses `sessionID` so stale callbacks
    /// from previous tasks can never cancel the new task.
    private func rotateRecognitionOnly() {
        guard wantsListening, !isRestarting else { return }
        isRestarting = true
        defer { isRestarting = false }

        let newSessionID = UUID()
        activeSessionID = newSessionID

        cleanupRecognitionOnly()

        let locale = Locale(identifier: currentLocaleIdentifier)
        guard let recognizer = SFSpeechRecognizer(locale: locale) else {
            permissionError = "Speech recognizer unavailable for \(currentLocaleIdentifier)."
            isListening = false
            return
        }
        speechRecognizer = recognizer

        guard recognizer.isAvailable else {
            statusMessage = "Speech service unavailable. Retrying..."
            scheduleRotation(after: 1.5, for: newSessionID)
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = false
        request.addsPunctuation = false
        if #available(iOS 16.0, macOS 13.0, *) {
            request.taskHint = .dictation
        }
        setCurrentRequest(request)

        isListening = true
        if heardCount == 0 {
            statusMessage = "Listening (\(currentLocaleIdentifier))..."
        }

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self,
                      self.wantsListening,
                      self.activeSessionID == newSessionID else {
                    // Ignore stale callbacks from already-replaced sessions!
                    return
                }

                if let result {
                    let transcript = result.bestTranscription.formattedString
                    let words = TextNormalizer.tokenizeSpeech(transcript)
                    if !words.isEmpty {
                        self.heardCount += 1
                        self.statusMessage = nil
                        self.liveTranscriptTail = words.suffix(8).joined(separator: " ")
                        self.onWordsRecognized?(words)
                    }

                    if result.isFinal {
                        self.scheduleRotation(after: 0.08, for: newSessionID)
                        return
                    }
                }

                if let error {
                    let nsError = error as NSError
                    if nsError.code == 1110 {
                        // Normal short pause / silence — rotate silently without tearing down audio
                        self.statusMessage = "Mic active — listening..."
                        self.scheduleRotation(after: 0.25, for: newSessionID)
                    } else if nsError.code == 216 || nsError.code == 203 || nsError.code == 301 {
                        self.scheduleRotation(after: 0.15, for: newSessionID)
                    } else {
                        self.statusMessage = "Speech retry: \(error.localizedDescription)"
                        self.scheduleRotation(after: 0.7, for: newSessionID)
                    }
                }
            }
        }

        // Proactively rotate before Apple's ~60s dictation limit
        restartTimer?.invalidate()
        restartTimer = Timer.scheduledTimer(withTimeInterval: 45.0, repeats: false) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self,
                      self.wantsListening,
                      self.activeSessionID == newSessionID else { return }
                self.rotateRecognitionOnly()
            }
        }
    }

    private func scheduleRotation(after delay: TimeInterval, for sessionID: UUID) {
        restartTimer?.invalidate()
        restartTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self,
                      self.wantsListening,
                      self.activeSessionID == sessionID else { return }
                if self.usingExternalAudio {
                    self.rotateRecognitionOnly()
                } else {
                    self.startAudioEngineIfNeeded()
                }
            }
        }
    }

    private func cleanupRecognitionOnly() {
        restartTimer?.invalidate()
        restartTimer = nil
        let oldRequest = recognitionRequest
        let oldTask = recognitionTask
        setCurrentRequest(nil)
        recognitionTask = nil
        oldRequest?.endAudio()
        oldTask?.cancel()
    }

    private func updateAudioLevel(sampleBuffer: CMSampleBuffer) {
        guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
        var length = 0
        var dataPointer: UnsafeMutablePointer<Int8>?
        let status = CMBlockBufferGetDataPointer(
            blockBuffer,
            atOffset: 0,
            lengthAtOffsetOut: nil,
            totalLengthOut: &length,
            dataPointerOut: &dataPointer
        )
        guard status == kCMBlockBufferNoErr, let ptr = dataPointer, length >= 2 else { return }

        let sampleCount = length / 2
        let int16Ptr = ptr.withMemoryRebound(to: Int16.self, capacity: sampleCount) { $0 }
        var sum: Float = 0
        let strideStep = max(1, sampleCount / 128)
        var count = 0
        for i in stride(from: 0, to: sampleCount, by: strideStep) {
            let sample = Float(int16Ptr[i]) / Float(Int16.max)
            sum += sample * sample
            count += 1
        }
        let rms = sqrt(sum / Float(max(1, count)))
        let normalized = min(1.0, max(0.0, rms * 10.0))
        self.audioLevel = normalized
    }

    nonisolated private func updateAudioLevel(buffer: AVAudioPCMBuffer) {
        guard let channelData = buffer.floatChannelData?[0] else { return }
        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return }

        var sum: Float = 0
        for i in stride(from: 0, to: frameLength, by: 4) {
            let sample = channelData[i]
            sum += sample * sample
        }
        let rms = sqrt(sum / Float(max(1, frameLength / 4)))
        let normalized = min(1.0, max(0.0, rms * 12.0))

        DispatchQueue.main.async { [weak self] in
            self?.audioLevel = normalized
        }
    }
}
