import AVFoundation
import Foundation
import SwiftUI

#if os(iOS)
import Photos
import UIKit

@MainActor
final class CameraRecorder: NSObject, ObservableObject {
    @Published var isSessionRunning: Bool = false
    @Published var isRecording: Bool = false
    @Published var countdownRemaining: Int? = nil
    @Published var recordingDuration: TimeInterval = 0
    @Published var errorMessage: String? = nil
    @Published var toastMessage: String? = nil

    let session = AVCaptureSession()
    var onAudioSampleBuffer: ((CMSampleBuffer) -> Void)?

    private let sessionQueue = DispatchQueue(label: "com.engjin.VoicePrompter.cameraSession")
    private let audioQueue = DispatchQueue(label: "com.engjin.VoicePrompter.cameraAudio")
    private let movieOutput = AVCaptureMovieFileOutput()
    private let audioDataOutput = AVCaptureAudioDataOutput()
    private var videoDeviceInput: AVCaptureDeviceInput?
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var isConfigured: Bool = false
    private var countdownTimer: Timer?
    private var durationTimer: Timer?
    private var toastTimer: Timer?
    private var activeRecordingURL: URL?

    func enableCamera(completion: @escaping (Bool) -> Void = { _ in }) {
        errorMessage = nil
        AVCaptureDevice.requestAccess(for: .video) { [weak self] videoGranted in
            guard videoGranted else {
                DispatchQueue.main.async {
                    self?.errorMessage = "Camera permission denied. Enable it in Settings → Privacy → Camera."
                    completion(false)
                }
                return
            }

            AVAudioApplication.requestRecordPermission { [weak self] audioGranted in
                guard audioGranted else {
                    DispatchQueue.main.async {
                        self?.errorMessage = "Microphone permission denied. Enable it in Settings → Privacy → Microphone."
                        completion(false)
                    }
                    return
                }

                DispatchQueue.main.async {
                    guard let self else { completion(false); return }
                    self.configureAndStart(completion: completion)
                }
            }
        }
    }

    func disableCamera() {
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

    private func configureAndStart(completion: @escaping (Bool) -> Void) {
        sessionQueue.async { [weak self] in
            guard let self else { return }

            if !self.isConfigured {
                self.session.beginConfiguration()
                self.session.sessionPreset = .high

                // Front camera input
                guard let videoDevice = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
                      let videoInput = try? AVCaptureDeviceInput(device: videoDevice),
                      self.session.canAddInput(videoInput) else {
                    self.session.commitConfiguration()
                    DispatchQueue.main.async {
                        self.errorMessage = "Front camera unavailable."
                        completion(false)
                    }
                    return
                }
                self.session.addInput(videoInput)
                self.videoDeviceInput = videoInput
                self.rotationCoordinator = AVCaptureDevice.RotationCoordinator(device: videoDevice, previewLayer: nil)

                // Microphone input (shared by both movie recording & speech tracker)
                if let audioDevice = AVCaptureDevice.default(for: .audio),
                   let audioInput = try? AVCaptureDeviceInput(device: audioDevice),
                   self.session.canAddInput(audioInput) {
                    self.session.addInput(audioInput)
                }

                // Movie output
                if self.session.canAddOutput(self.movieOutput) {
                    self.session.addOutput(self.movieOutput)
                }

                // Audio data output (feeds SFSpeechRecognizer simultaneously without mic conflict)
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

    func toggleRecordingWithCountdown() {
        if isRecording {
            stopRecording()
        } else if countdownRemaining != nil {
            cancelCountdown()
        } else {
            startCountdownAndRecord()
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

        if let connection = movieOutput.connection(with: .video) {
            let angle = rotationCoordinator?.videoRotationAngleForHorizonLevelCapture ?? currentVideoRotationAngle()
            if connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
            if connection.isVideoMirroringSupported {
                connection.isVideoMirrored = true
            }
        }

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("VoicePrompter-\(UUID().uuidString).mov")
        activeRecordingURL = url

        movieOutput.startRecording(to: url, recordingDelegate: self)
        isRecording = true
        recordingDuration = 0

        durationTimer?.invalidate()
        durationTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.recordingDuration += 0.25
            }
        }
    }

    func stopRecording() {
        durationTimer?.invalidate()
        durationTimer = nil
        if movieOutput.isRecording {
            movieOutput.stopRecording()
        }
        isRecording = false
    }

    private func currentVideoRotationAngle() -> CGFloat {
        if let windowScene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first {
            switch windowScene.interfaceOrientation {
            case .landscapeLeft: return 180
            case .landscapeRight: return 0
            case .portraitUpsideDown: return 270
            default: return 90
            }
        }
        return 90
    }

    private func saveVideoToPhotos(_ fileURL: URL) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { [weak self] status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async {
                    self?.errorMessage = "Photos permission denied. Enable it in Settings → Privacy → Photos."
                }
                return
            }

            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: fileURL)
            }) { [weak self] success, error in
                try? FileManager.default.removeItem(at: fileURL)
                DispatchQueue.main.async {
                    if success {
                        self?.showToast("Saved to Photos")
                    } else {
                        self?.errorMessage = "Save failed: \(error?.localizedDescription ?? "Unknown error")"
                    }
                }
            }
        }
    }

    private func showToast(_ text: String) {
        toastMessage = text
        toastTimer?.invalidate()
        toastTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.toastMessage = nil
            }
        }
    }

    static func formatDuration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        let mins = total / 60
        let secs = total % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}

extension CameraRecorder: AVCaptureAudioDataOutputSampleBufferDelegate {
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

extension CameraRecorder: AVCaptureFileOutputRecordingDelegate {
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
                try? FileManager.default.removeItem(at: outputFileURL)
            } else {
                self.saveVideoToPhotos(outputFileURL)
            }
        }
    }
}

struct CameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.configure(session: session)
        return view
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {
        uiView.updateRotation()
    }

    final class PreviewUIView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

        private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
        private var rotationObservation: NSKeyValueObservation?
        private var orientationObserver: NSObjectProtocol?

        func configure(session: AVCaptureSession) {
            previewLayer.session = session
            previewLayer.videoGravity = .resizeAspectFill
            setupRotationCoordinatorIfNeeded()
            updateRotation()

            orientationObserver = NotificationCenter.default.addObserver(
                forName: UIDevice.orientationDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.setupRotationCoordinatorIfNeeded()
                self?.updateRotation()
            }
        }

        private func setupRotationCoordinatorIfNeeded() {
            guard rotationCoordinator == nil,
                  let device = previewLayer.session?.inputs
                    .compactMap({ $0 as? AVCaptureDeviceInput })
                    .first(where: { $0.device.hasMediaType(.video) })?.device else {
                return
            }

            let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
            rotationCoordinator = coordinator
            rotationObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { [weak self] coord, _ in
                DispatchQueue.main.async {
                    self?.applyRotation(angle: coord.videoRotationAngleForHorizonLevelPreview)
                }
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            setupRotationCoordinatorIfNeeded()
            updateRotation()
        }

        func updateRotation() {
            if let coordinator = rotationCoordinator {
                applyRotation(angle: coordinator.videoRotationAngleForHorizonLevelPreview)
                return
            }

            // Fallback based on interface orientation before session input attaches
            if let windowScene = window?.windowScene {
                let angle: CGFloat
                switch windowScene.interfaceOrientation {
                case .landscapeLeft: angle = 180
                case .landscapeRight: angle = 0
                case .portraitUpsideDown: angle = 270
                default: angle = 90
                }
                applyRotation(angle: angle)
            }
        }

        private func applyRotation(angle: CGFloat) {
            guard let connection = previewLayer.connection,
                  connection.isVideoRotationAngleSupported(angle) else {
                return
            }
            if connection.videoRotationAngle != angle {
                connection.videoRotationAngle = angle
            }
        }

        deinit {
            rotationObservation?.invalidate()
            if let orientationObserver {
                NotificationCenter.default.removeObserver(orientationObserver)
            }
        }
    }
}

#else

@MainActor
final class CameraRecorder: ObservableObject {
    @Published var isSessionRunning: Bool = false
    @Published var isRecording: Bool = false
    @Published var countdownRemaining: Int? = nil
    @Published var recordingDuration: TimeInterval = 0
    @Published var errorMessage: String? = nil
    @Published var toastMessage: String? = nil
    var onAudioSampleBuffer: ((CMSampleBuffer) -> Void)?

    func enableCamera(completion: @escaping (Bool) -> Void = { _ in }) {
        toastMessage = "Camera recording is available on iPhone / iPad"
        completion(false)
    }
    func disableCamera() {}
    func toggleRecordingWithCountdown() {}
    func stopRecording() {}

    static func formatDuration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

struct CameraPreviewView: View {
    var body: some View { Color.black }
}

#endif
