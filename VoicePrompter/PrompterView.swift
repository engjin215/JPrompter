import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

struct PrompterView: View {
    let title: String
    let rawScript: String
    @Binding var settings: PrompterSettings
    @Environment(\.dismiss) private var dismiss

    @StateObject private var tracker = SpeechTracker()
    @StateObject private var camera = CameraRecorder()
    @State private var isCameraEnabled: Bool = false
    @State private var lines: [ScriptLine] = []
    @State private var trackableTokens: [ScriptToken] = []
    @State private var currentTrackIndex: Int = 0
    @State private var activeLineIndex: Int = 0
    @State private var showSettings: Bool = false
    @State private var isFallbackScrolling: Bool = false
    @State private var fallbackTimer: Timer? = nil

    private var activeTokenID: Int? {
        guard currentTrackIndex >= 0 && currentTrackIndex < trackableTokens.count else { return nil }
        return trackableTokens[currentTrackIndex].id
    }

    private var progressFraction: Double {
        guard !trackableTokens.isEmpty else { return 0 }
        return min(1.0, Double(currentTrackIndex + 1) / Double(trackableTokens.count))
    }

    var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            let effectiveBand = isLandscape ? min(0.32, max(0.20, settings.readingBandPosition - 0.04)) : settings.readingBandPosition
            let maxContentWidth: CGFloat? = isLandscape ? min(geo.size.width - 48, 760) : nil

            ZStack {
                if !isCameraEnabled {
                    Color.black.ignoresSafeArea()
                }

                // Subtle reading guide band positioned near the top third
                VStack(spacing: 0) {
                    Spacer()
                        .frame(height: max(isLandscape ? 58 : 76, geo.size.height * effectiveBand - (isLandscape ? 28 : 36)))
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color.white.opacity(0.05))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(Color.amberHighlight.opacity(0.28), lineWidth: 1)
                        )
                        .frame(maxWidth: maxContentWidth ?? .infinity)
                        .frame(height: max(isLandscape ? 58 : 68, settings.fontSize * (isLandscape ? 1.85 : 2.15)))
                        .padding(.horizontal, 10)
                    Spacer()
                }
                .allowsHitTesting(false)

                // Main scrolling script content
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        HStack {
                            Spacer(minLength: 0)
                            VStack(alignment: .leading, spacing: settings.lineSpacing + (isLandscape ? 10 : 14)) {
                                // Top spacer so first line starts right inside the reading band
                                Color.clear
                                    .frame(height: max(isLandscape ? 64 : 84, geo.size.height * effectiveBand - 20))
                                    .id("top-anchor")

                                ForEach(lines) { line in
                                    if line.role == .cue && !settings.showCueLines {
                                        EmptyView()
                                    } else {
                                        lineView(for: line)
                                            .id(line.id)
                                    }
                                }

                                // Bottom spacer so final lines can scroll up into the reading band
                                Color.clear
                                    .frame(height: geo.size.height * 0.72)
                            }
                            .frame(maxWidth: maxContentWidth ?? geo.size.width, alignment: .leading)
                            .padding(.horizontal, isLandscape ? 24 : settings.horizontalPadding)
                            Spacer(minLength: 0)
                        }
                    }
                    .scaleEffect(x: settings.mirrorHorizontally ? -1 : 1, y: 1)
                    .onChange(of: currentTrackIndex) { _, newIdx in
                        guard newIdx >= 0 && newIdx < trackableTokens.count else { return }
                        let tokenID = trackableTokens[newIdx].id
                        withAnimation(.easeInOut(duration: 0.28)) {
                            proxy.scrollTo("tok-\(tokenID)", anchor: UnitPoint(x: 0.5, y: effectiveBand))
                        }
                    }
                }

                // Top & bottom subtle gradient fades for readability
                VStack {
                    LinearGradient(
                        colors: [.black.opacity(isCameraEnabled ? 0.72 : 1.0), .black.opacity(isCameraEnabled ? 0.35 : 0.65), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: isLandscape ? 64 : 92)
                    Spacer()
                    LinearGradient(
                        colors: [.clear, .black.opacity(isCameraEnabled ? 0.62 : 0.85), .black.opacity(isCameraEnabled ? 0.88 : 1.0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: isLandscape ? 128 : 180)
                }
                .allowsHitTesting(false)
                .ignoresSafeArea()

                // 3-2-1 recording countdown overlay
                if let countdown = camera.countdownRemaining {
                    Text("\(countdown)")
                        .font(.system(size: 110, weight: .black, design: .rounded))
                        .foregroundStyle(Color.amberHighlight)
                        .shadow(color: .black.opacity(0.6), radius: 14)
                        .transition(.scale.combined(with: .opacity))
                        .allowsHitTesting(false)
                }

                // Overlay HUD: top minimal bar + bottom controls
                VStack {
                    topBar(isLandscape: isLandscape)
                    Spacer()
                    if let toast = camera.toastMessage {
                        Text(toast)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.green, in: Capsule())
                            .padding(.bottom, 6)
                    }
                    if let error = camera.errorMessage ?? tracker.permissionError {
                        errorBanner(error)
                    } else if settings.showTranscriptBar && (tracker.isListening || tracker.statusMessage != nil) {
                        transcriptBar
                    }
                    bottomControlBar(isLandscape: isLandscape)
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .background {
                #if os(iOS)
                if isCameraEnabled {
                    ZStack {
                        CameraPreviewView(session: camera.session)
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                        Color.black
                            .opacity(settings.cameraOverlayDim)
                    }
                    .ignoresSafeArea()
                }
                #endif
            }
        }
        .preferredColorScheme(.dark)
        #if os(iOS)
        .navigationBarHidden(true)
        #else
        .navigationTitle("")
        #endif
        .onAppear {
            parseScript()
            #if os(iOS)
            UIApplication.shared.isIdleTimerDisabled = settings.keepAwake
            #endif
            tracker.onWordsRecognized = { words in
                handleRecognizedWords(words)
            }
            camera.onAudioSampleBuffer = { sampleBuffer in
                tracker.appendExternalSampleBuffer(sampleBuffer)
            }
        }
        .onDisappear {
            tracker.stop()
            camera.disableCamera()
            stopFallbackScroll()
            #if os(iOS)
            UIApplication.shared.isIdleTimerDisabled = false
            #endif
        }
        .onChange(of: settings.keepAwake) { _, keepAwake in
            #if os(iOS)
            UIApplication.shared.isIdleTimerDisabled = keepAwake
            #endif
        }
        .onChange(of: settings.localeIdentifier) { _, newLocale in
            tracker.updateLocale(newLocale)
        }
        .sheet(isPresented: $showSettings) {
            PrompterSettingsSheet(settings: $settings)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    private func topBar(isLandscape: Bool) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(width: 34, height: 34)
                        .background(Color.white.opacity(0.12), in: Circle())
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.95))
                        .lineLimit(1)
                    Text("\(currentTrackIndex + (trackableTokens.isEmpty ? 0 : 1)) / \(trackableTokens.count) words")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.55))
                }

                Spacer()

                #if os(macOS)
                Button {
                    openNotchMode()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "capsule.tophalf.filled")
                            .font(.caption.weight(.semibold))
                        Text("灵动岛")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(.black)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.amberHighlight, in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Open floating teleprompter under Mac camera notch")

                Button {
                    toggleMacOrientation(currentlyLandscape: isLandscape)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isLandscape ? "rectangle.portrait" : "rectangle")
                            .font(.caption.weight(.semibold))
                        Text(isLandscape ? "竖屏" : "横屏")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                #endif

                // Camera ON/OFF toggle button
                Button {
                    toggleCamera()
                } label: {
                    Image(systemName: isCameraEnabled ? "video.fill" : "video.slash")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(isCameraEnabled ? .black : .white.opacity(0.9))
                        .frame(width: 34, height: 34)
                        .background(isCameraEnabled ? Color.amberHighlight : Color.white.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isCameraEnabled ? "Turn camera off" : "Turn camera on")

                // Live status indicator
                HStack(spacing: 6) {
                    Circle()
                        .fill(camera.isRecording ? Color.red : (tracker.isListening ? Color.green : (isFallbackScrolling ? Color.amberHighlight : Color.white.opacity(0.3))))
                        .frame(width: 8, height: 8)
                    Text(
                        camera.isRecording
                        ? CameraRecorder.formatDuration(camera.recordingDuration)
                        : (tracker.isListening ? "LIVE" : (isFallbackScrolling ? "AUTO" : "READY"))
                    )
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.85))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(camera.isRecording ? Color.red.opacity(0.3) : Color.white.opacity(0.1), in: Capsule())
            }
            .padding(.horizontal, 16)
            .padding(.top, isLandscape ? 6 : 8)

            // Progress bar
            GeometryReader { barGeo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule()
                        .fill(Color.amberHighlight)
                        .frame(width: barGeo.size.width * progressFraction)
                        .animation(.easeOut(duration: 0.2), value: progressFraction)
                }
            }
            .frame(height: 3)
            .padding(.horizontal, 16)
        }
    }

    #if os(macOS)
    private func openNotchMode() {
        tracker.stop()
        stopFallbackScroll()
        NotchPrompterController.shared.show(
            title: title,
            rawScript: rawScript,
            settings: $settings,
            onClose: {}
        )
    }

    private func toggleMacOrientation(currentlyLandscape: Bool) {
        guard let window = NSApp.keyWindow ?? NSApp.windows.first else { return }
        let targetSize = currentlyLandscape ? NSSize(width: 410, height: 820) : NSSize(width: 860, height: 430)
        var frame = window.frame
        let centerX = frame.midX
        let centerY = frame.midY
        frame.size = targetSize
        frame.origin.x = centerX - targetSize.width / 2
        frame.origin.y = centerY - targetSize.height / 2
        window.setFrame(frame, display: true, animate: true)
    }
    #endif

    @ViewBuilder
    private func lineView(for line: ScriptLine) -> some View {
        switch line.role {
        case .heading:
            Text(line.rawText.uppercased())
                .font(.caption.weight(.bold))
                .tracking(1.2)
                .foregroundStyle(Color.amberHighlight.opacity(0.9))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.amberHighlight.opacity(0.14), in: Capsule())
                .padding(.top, 6)

        case .cue:
            VStack(alignment: .leading, spacing: 4) {
                if let tag = line.speakerTag {
                    Text(tag)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.cyan.opacity(0.7))
                        .tracking(0.8)
                }
                Text(line.rawText)
                    .font(.system(size: max(15, settings.fontSize * 0.56), weight: .regular))
                    .italic()
                    .foregroundStyle(.white.opacity(0.38))
                    .lineSpacing(4)
            }
            .padding(.leading, 12)
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(Color.cyan.opacity(0.35))
                    .frame(width: 2.5)
                    .cornerRadius(2)
            }

        case .speak:
            VStack(alignment: .leading, spacing: 6) {
                if let tag = line.speakerTag {
                    Text(tag)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Color.amberHighlight)
                        .tracking(1.0)
                }

                FlowTokenLayout(spacing: settings.fontSize * 0.26, lineSpacing: settings.lineSpacing) {
                    ForEach(line.tokens) { token in
                        tokenView(token)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func tokenView(_ token: ScriptToken) -> some View {
        let activeID = activeTokenID
        let isCurrent = settings.autoHighlightWords && (activeID == token.id)
        let isSpoken = activeID.map { token.id < $0 } ?? false

        Text(token.text)
            .font(.system(size: settings.fontSize, weight: isCurrent ? .bold : .semibold))
            .foregroundStyle(
                isCurrent ? Color.black :
                (isSpoken ? Color.white.opacity(0.34) : Color.white.opacity(0.96))
            )
            .padding(.horizontal, isCurrent ? 6 : 0)
            .padding(.vertical, isCurrent ? 2 : 0)
            .background {
                if isCurrent {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.amberHighlight)
                }
            }
            .contentShape(Rectangle())
            .id("tok-\(token.id)")
            .onTapGesture {
                jumpToToken(token)
            }
    }

    private var transcriptBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "waveform")
                .font(.caption)
                .foregroundStyle(Color.amberHighlight)
            Text(tracker.statusMessage ?? (tracker.liveTranscriptTail.isEmpty ? "Listening for your voice..." : tracker.liveTranscriptTail))
                .font(.caption.monospaced())
                .foregroundStyle(.white.opacity(0.82))
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.1), in: Capsule())
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func errorBanner(_ message: String) -> some View {
        Text(message)
            .font(.caption)
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.red.opacity(0.75), in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
    }

    private func bottomControlBar(isLandscape: Bool) -> some View {
        HStack(spacing: isLandscape ? 24 : (isCameraEnabled ? 8 : 16)) {
            // Reset
            Button {
                resetToStart()
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: isLandscape ? 16 : 18, weight: .semibold))
                    Text("Reset")
                        .font(.caption2)
                }
                .foregroundStyle(.white.opacity(0.88))
                .frame(minWidth: 44, maxWidth: 56, minHeight: isLandscape ? 44 : 52)
            }

            // Fallback auto-scroll
            Button {
                toggleFallbackScroll()
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: isFallbackScrolling ? "pause.circle" : "text.line.first.and.arrowtriangle.forward")
                        .font(.system(size: isLandscape ? 16 : 18, weight: .semibold))
                    Text("Auto")
                        .font(.caption2)
                }
                .foregroundStyle(isFallbackScrolling ? Color.amberHighlight : .white.opacity(0.88))
                .frame(minWidth: 44, maxWidth: 56, minHeight: isLandscape ? 44 : 52)
            }

            // Primary Voice Follow Mic button
            Button {
                toggleListening()
            } label: {
                ZStack {
                    if tracker.isListening {
                        Circle()
                            .stroke(Color.amberHighlight.opacity(0.45), lineWidth: 3)
                            .frame(width: (isLandscape ? 54 : 64) + CGFloat(tracker.audioLevel) * 14, height: (isLandscape ? 54 : 64) + CGFloat(tracker.audioLevel) * 14)
                            .animation(.easeOut(duration: 0.08), value: tracker.audioLevel)
                    }
                    Circle()
                        .fill(tracker.isListening ? Color.amberHighlight : Color.white)
                        .frame(width: isLandscape ? 52 : 60, height: isLandscape ? 52 : 60)
                    Image(systemName: tracker.isListening ? "mic.fill" : "mic")
                        .font(.system(size: isLandscape ? 22 : 24, weight: .bold))
                        .foregroundStyle(.black)
                }
            }
            .accessibilityLabel(tracker.isListening ? "Pause voice tracking" : "Start voice tracking")

            // Record / Stop button (shown when camera mode is ON)
            if isCameraEnabled {
                Button {
                    toggleRecording()
                } label: {
                    ZStack {
                        Circle()
                            .stroke(Color.white.opacity(0.85), lineWidth: 2.5)
                            .frame(width: isLandscape ? 48 : 54, height: isLandscape ? 48 : 54)
                        if camera.isRecording {
                            RoundedRectangle(cornerRadius: 6)
                                .fill(Color.red)
                                .frame(width: 20, height: 20)
                        } else {
                            Circle()
                                .fill(Color.red)
                                .frame(width: isLandscape ? 36 : 40, height: isLandscape ? 36 : 40)
                        }
                    }
                }
                .accessibilityLabel(camera.isRecording ? "Stop recording" : "Start recording")
            }

            // Show/Hide Cue lines
            Button {
                settings.showCueLines.toggle()
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: settings.showCueLines ? "eye" : "eye.slash")
                        .font(.system(size: isLandscape ? 16 : 18, weight: .semibold))
                    Text("Cues")
                        .font(.caption2)
                }
                .foregroundStyle(settings.showCueLines ? .cyan : .white.opacity(0.5))
                .frame(minWidth: 44, maxWidth: 56, minHeight: isLandscape ? 44 : 52)
            }

            // Settings
            Button {
                showSettings = true
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: isLandscape ? 16 : 18, weight: .semibold))
                    Text("Style")
                        .font(.caption2)
                }
                .foregroundStyle(.white.opacity(0.88))
                .frame(minWidth: 44, maxWidth: 56, minHeight: isLandscape ? 44 : 52)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, isLandscape ? 6 : 10)
        .padding(.bottom, isLandscape ? 10 : 16)
    }

    private func parseScript() {
        let parsed = ScriptParser.parse(rawScript)
        lines = parsed.lines
        trackableTokens = parsed.trackableTokens
        currentTrackIndex = 0
        activeLineIndex = trackableTokens.first?.lineIndex ?? 0
    }

    private func handleRecognizedWords(_ words: [String]) {
        guard !trackableTokens.isEmpty else { return }
        if let matched = WordAligner.findBestIndex(
            currentIndex: currentTrackIndex,
            spokenWords: words,
            trackableTokens: trackableTokens
        ) {
            if matched != currentTrackIndex {
                currentTrackIndex = matched
                let newLine = trackableTokens[matched].lineIndex
                if newLine != activeLineIndex {
                    activeLineIndex = newLine
                }
            }
        }
    }

    private func jumpToToken(_ token: ScriptToken) {
        if let idx = trackableTokens.firstIndex(where: { $0.id == token.id }) {
            currentTrackIndex = idx
            activeLineIndex = token.lineIndex
        }
    }

    private func resetToStart() {
        currentTrackIndex = 0
        activeLineIndex = trackableTokens.first?.lineIndex ?? 0
        tracker.liveTranscriptTail = ""
    }

    private func toggleCamera() {
        #if os(macOS)
        openNotchMode()
        return
        #else
        let wasListening = tracker.isListening
        if isCameraEnabled {
            if wasListening {
                tracker.stop()
            }
            camera.disableCamera()
            isCameraEnabled = false
            if wasListening {
                tracker.requestPermissionsAndStart(localeIdentifier: settings.localeIdentifier, externalAudio: false)
            }
        } else {
            if wasListening {
                tracker.stop()
            }
            camera.enableCamera { ok in
                if ok {
                    isCameraEnabled = true
                    if wasListening {
                        tracker.requestPermissionsAndStart(localeIdentifier: settings.localeIdentifier, externalAudio: true)
                    }
                } else {
                    isCameraEnabled = false
                }
            }
        }
        #endif
    }

    private func toggleRecording() {
        if !camera.isRecording && !tracker.isListening {
            stopFallbackScroll()
            tracker.requestPermissionsAndStart(localeIdentifier: settings.localeIdentifier, externalAudio: true)
        }
        camera.toggleRecordingWithCountdown()
    }

    private func toggleListening() {
        if tracker.isListening {
            tracker.stop()
        } else {
            stopFallbackScroll()
            tracker.requestPermissionsAndStart(localeIdentifier: settings.localeIdentifier, externalAudio: isCameraEnabled)
        }
    }

    private func toggleFallbackScroll() {
        if isFallbackScrolling {
            stopFallbackScroll()
        } else {
            if tracker.isListening {
                tracker.stop()
            }
            isFallbackScrolling = true
            let interval = max(0.22, 60.0 / settings.fallbackSpeedWPM)
            fallbackTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { _ in
                Task { @MainActor in
                    guard currentTrackIndex + 1 < trackableTokens.count else {
                        stopFallbackScroll()
                        return
                    }
                    currentTrackIndex += 1
                    let nextLine = trackableTokens[currentTrackIndex].lineIndex
                    if nextLine != activeLineIndex {
                        activeLineIndex = nextLine
                    }
                }
            }
        }
    }

    private func stopFallbackScroll() {
        isFallbackScrolling = false
        fallbackTimer?.invalidate()
        fallbackTimer = nil
    }
}

struct PrompterSettingsSheet: View {
    @Binding var settings: PrompterSettings
    @Environment(\.dismiss) private var dismiss

    private let locales: [(id: String, label: String)] = [
        ("en-US", "English (US)"),
        ("en-GB", "English (UK)"),
        ("en-MY", "English (Malaysia)"),
        ("zh-CN", "中文 (普通话)")
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section("Text & Layout") {
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Font Size")
                            Spacer()
                            Text("\(Int(settings.fontSize)) pt").foregroundStyle(.secondary)
                        }
                        Slider(value: $settings.fontSize, in: 22...52, step: 1)
                    }

                    VStack(alignment: .leading) {
                        HStack {
                            Text("Line Spacing")
                            Spacer()
                            Text("\(Int(settings.lineSpacing)) pt").foregroundStyle(.secondary)
                        }
                        Slider(value: $settings.lineSpacing, in: 6...28, step: 1)
                    }

                    VStack(alignment: .leading) {
                        HStack {
                            Text("Reading Zone Height")
                            Spacer()
                            Text("\(Int(settings.readingBandPosition * 100))%").foregroundStyle(.secondary)
                        }
                        Slider(value: $settings.readingBandPosition, in: 0.16...0.45, step: 0.01)
                    }
                }

                Section("Speech Tracking") {
                    Picker("Recognition Language", selection: $settings.localeIdentifier) {
                        ForEach(locales, id: \.id) { loc in
                            Text(loc.label).tag(loc.id)
                        }
                    }

                    Toggle("Highlight Current Word", isOn: $settings.autoHighlightWords)
                    Toggle("Show Live Heard Text", isOn: $settings.showTranscriptBar)
                    Toggle("Show Other Character Cues", isOn: $settings.showCueLines)
                }

                Section("Fallback Auto-Scroll") {
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Speed")
                            Spacer()
                            Text("\(Int(settings.fallbackSpeedWPM)) WPM").foregroundStyle(.secondary)
                        }
                        Slider(value: $settings.fallbackSpeedWPM, in: 80...220, step: 5)
                    }
                }

                Section("Display & Camera") {
                    Toggle("Keep Screen Awake", isOn: $settings.keepAwake)
                    Toggle("Mirror Horizontally", isOn: $settings.mirrorHorizontally)
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Camera Background Dim")
                            Spacer()
                            Text("\(Int(settings.cameraOverlayDim * 100))%").foregroundStyle(.secondary)
                        }
                        Slider(value: $settings.cameraOverlayDim, in: 0.15...0.85, step: 0.05)
                    }
                }
            }
            .navigationTitle("Prompter Style")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

/// Simple left-aligned flow layout so individual word tokens wrap naturally like prose.
struct FlowTokenLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 10

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var lineHeight: CGFloat = 0
        var totalWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX + size.width > maxWidth && currentX > 0 {
                currentX = 0
                currentY += lineHeight + lineSpacing
                lineHeight = 0
            }
            totalWidth = max(totalWidth, currentX + size.width)
            currentX += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }

        return CGSize(width: maxWidth.isFinite ? maxWidth : totalWidth, height: currentY + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX: CGFloat = bounds.minX
        var currentY: CGFloat = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX + size.width > bounds.maxX && currentX > bounds.minX {
                currentX = bounds.minX
                currentY += lineHeight + lineSpacing
                lineHeight = 0
            }
            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                anchor: .topLeading,
                proposal: ProposedViewSize(size)
            )
            currentX += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

extension Color {
    static let amberHighlight = Color(red: 1.0, green: 0.78, blue: 0.22)
}
