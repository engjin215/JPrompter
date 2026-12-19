#if os(macOS)
import AppKit
import AVFoundation
import Foundation
import SwiftUI

/// Single-session macOS camera + microphone recorder for Notch Mode.
/// Streams the exact same microphone audio buffers to SpeechTracker so recording
/// and real-time voice scrolling never fight over the mic.
@MainActor
final class MacCameraRecorder: NSObject, ObservableObject {
    @Published var isSessionRunning: Bool = false
    @Published var isRecording: Bool = false
    @Published var countdownRemaining: Int? = nil
    @Published var recordingDuration: TimeInterval = 0
    @Published var errorMessage: String? = nil
    @Published var toastMessage: String? = nil
    @Published var lastSavedURL: URL? = nil

    let session = AVCaptureSession()
    var onAudioSampleBuffer: ((CMSampleBuffer) -> Void)?

    private let sessionQueue = DispatchQueue(label: "com.engjin.JPrompterMac.cameraSession")
    private let audioQueue = DispatchQueue(label: "com.engjin.JPrompterMac.cameraAudio")
    private let movieOutput = AVCaptureMovieFileOutput()
    private let audioDataOutput = AVCaptureAudioDataOutput()
    private var isConfigured: Bool = false
    private var countdownTimer: Timer?
    private var durationTimer: Timer?
    private var toastTimer: Timer?

    func startSessionAndRecord(completion: @escaping (Bool) -> Void) {
        errorMessage = nil
        AVCaptureDevice.requestAccess(for: .video) { [weak self] videoGranted in
            guard videoGranted else {
                DispatchQueue.main.async {
                    self?.errorMessage = "Camera permission denied. Enable it in System Settings → Privacy → Camera."
                    completion(false)
                }
                return
            }

            AVCaptureDevice.requestAccess(for: .audio) { [weak self] audioGranted in
                guard audioGranted else {
                    DispatchQueue.main.async {
                        self?.errorMessage = "Microphone permission denied. Enable it in System Settings → Privacy → Microphone."
                        completion(false)
                    }
                    return
                }

                DispatchQueue.main.async {
                    guard let self else { completion(false); return }
                    self.configureAndStart { ok in
                        completion(ok)
                        if ok {
                            self.startCountdownAndRecord()
                        }
                    }
                }
            }
        }
    }

    func stopAll() {
        cancelCountdown()
        if isRecording {
            stopRecording()
        }
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
            DispatchQueue.main.async {
                self.isSessionRunning = false
            }
        }
    }

    func stopRecording() {
        cancelCountdown()
        durationTimer?.invalidate()
        durationTimer = nil
        if movieOutput.isRecording {
            movieOutput.stopRecording()
        }
        isRecording = false
    }

    func revealLastRecording() {
        guard let url = lastSavedURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func configureAndStart(completion: @escaping (Bool) -> Void) {
        sessionQueue.async { [weak self] in
            guard let self else { return }

            if !self.isConfigured {
                self.session.beginConfiguration()
                self.session.sessionPreset = .high

                guard let videoDevice = AVCaptureDevice.default(for: .video),
                      let videoInput = try? AVCaptureDeviceInput(device: videoDevice),
                      self.session.canAddInput(videoInput) else {
                    self.session.commitConfiguration()
                    DispatchQueue.main.async {
                        self.errorMessage = "No camera found on this Mac."
                        completion(false)
                    }
                    return
                }
                self.session.addInput(videoInput)

                if let audioDevice = AVCaptureDevice.default(for: .audio),
                   let audioInput = try? AVCaptureDeviceInput(device: audioDevice),
                   self.session.canAddInput(audioInput) {
                    self.session.addInput(audioInput)
                }

                if self.session.canAddOutput(self.movieOutput) {
                    self.session.addOutput(self.movieOutput)
                }

                self.audioDataOutput.setSampleBufferDelegate(self, queue: self.audioQueue)
                if self.session.canAddOutput(self.audioDataOutput) {
                    self.session.addOutput(self.audioDataOutput)
                }

                self.session.commitConfiguration()
                self.isConfigured = true
            }

            if !self.session.isRunning {
                self.session.startRunning()
            }

            DispatchQueue.main.async {
                self.isSessionRunning = self.session.isRunning
                completion(self.session.isRunning)
            }
        }
    }

    private func startCountdownAndRecord() {
        countdownRemaining = 3
        countdownTimer?.invalidate()
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self else {
                    timer.invalidate()
                    return
                }
                if let remaining = self.countdownRemaining, remaining > 1 {
                    self.countdownRemaining = remaining - 1
                } else {
                    timer.invalidate()
                    self.countdownTimer = nil
                    self.countdownRemaining = nil
                    self.beginRecording()
                }
            }
        }
    }

    private func cancelCountdown() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        countdownRemaining = nil
    }

    private func beginRecording() {
        guard isSessionRunning, !movieOutput.isRecording else { return }

        let moviesDir = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first!
            .appendingPathComponent("JPrompter", isDirectory: true)
        try? FileManager.default.createDirectory(at: moviesDir, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let filename = "JPrompter-\(formatter.string(from: Date())).mov"
        let outputURL = moviesDir.appendingPathComponent(filename)

        movieOutput.startRecording(to: outputURL, recordingDelegate: self)
        isRecording = true
        recordingDuration = 0

        durationTimer?.invalidate()
        durationTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.recordingDuration += 0.25
            }
        }
    }

    private func showToast(_ text: String) {
        toastMessage = text
        toastTimer?.invalidate()
        toastTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.toastMessage = nil
            }
        }
    }

    static func formatDuration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

extension MacCameraRecorder: AVCaptureAudioDataOutputSampleBufferDelegate {
    nonisolated func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        Task { @MainActor in
            self.onAudioSampleBuffer?(sampleBuffer)
        }
    }
}

extension MacCameraRecorder: AVCaptureFileOutputRecordingDelegate {
    nonisolated func fileOutput(
        _ output: AVCaptureFileOutput,
        didFinishRecordingTo outputFileURL: URL,
        from connections: [AVCaptureConnection],
        error: Error?
    ) {
        Task { @MainActor in
            self.durationTimer?.invalidate()
            self.durationTimer = nil
            self.isRecording = false

            if let error {
                self.errorMessage = "Recording error: \(error.localizedDescription)"
            } else {
                self.lastSavedURL = outputFileURL
                self.showToast("Saved to Movies/JPrompter")
            }
        }
    }
}

/// Mirrored live camera preview view for macOS Notch Mode so you can check framing while recording.
struct MacCameraPreviewView: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        let previewLayer = AVCaptureVideoPreviewLayer(session: session)
        previewLayer.videoGravity = .resizeAspectFill
        previewLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        previewLayer.frame = view.bounds
        // Mirror horizontally so it feels like looking into a mirror
        if let connection = previewLayer.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
        view.layer = previewLayer
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if let previewLayer = nsView.layer as? AVCaptureVideoPreviewLayer {
            previewLayer.frame = nsView.bounds
            if let connection = previewLayer.connection, connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = true
            }
        }
    }
}
#endif
