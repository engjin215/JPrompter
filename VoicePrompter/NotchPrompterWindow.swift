#if os(macOS)
import AppKit
import SwiftUI

/// Textream-style floating borderless NSPanel that hugs the top center of the Mac screen
/// right beneath the built-in camera / notch for natural eye-contact presenting.
@MainActor
final class NotchPrompterController: ObservableObject {
    static let shared = NotchPrompterController()

    private var panel: NSPanel?
    @Published var isShowing: Bool = false

    func show(
        title: String,
        rawScript: String,
        settings: Binding<PrompterSettings>,
        onClose: @escaping () -> Void
    ) {
        close()

        let screen = NSScreen.main ?? NSScreen.screens.first
        let notchTopPadding = Self.detectNotchInset(on: screen)
        let panelWidth = CGFloat(max(380, min(780, settings.wrappedValue.notchWidth)))
        let baseHeight: CGFloat = notchTopPadding + 132

        let contentView = NotchOverlayView(
            title: title,
            rawScript: rawScript,
            notchTopPadding: notchTopPadding,
            settings: settings,
            onResize: { [weak self] newWidth, showPreview in
                let targetHeight = baseHeight + (showPreview ? 140 : 0)
                self?.updateFrame(width: CGFloat(newWidth), height: targetHeight)
            },
            onClose: { [weak self] in
                self?.close()
                onClose()
            }
        )

        let hosting = NSHostingView(rootView: contentView)
        hosting.frame = NSRect(x: 0, y: 0, width: panelWidth, height: baseHeight)

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: baseHeight),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false
        panel.sharingType = settings.wrappedValue.notchHideFromScreenShare ? .none : .readOnly
        panel.contentView = hosting

        self.panel = panel
        positionAtTopCenter(panel: panel, width: panelWidth, height: baseHeight, screen: screen)
        panel.orderFrontRegardless()
        isShowing = true
    }

    func updateSharingType(hideFromScreenShare: Bool) {
        panel?.sharingType = hideFromScreenShare ? .none : .readOnly
    }

    func updateFrame(width: CGFloat, height: CGFloat) {
        guard let panel else { return }
        let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first
        positionAtTopCenter(panel: panel, width: width, height: height, screen: screen)
    }

    func close() {
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        isShowing = false
    }

    private func positionAtTopCenter(panel: NSPanel, width: CGFloat, height: CGFloat, screen: NSScreen?) {
        guard let screen else { return }
        let frame = screen.frame
        let x = frame.midX - width / 2
        let y = frame.maxY - height
        panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true, animate: true)
    }

    /// Returns the safe top inset to sit flush beneath a MacBook notch (camera),
    /// or a compact top breathing gap on non-notch displays.
    static func detectNotchInset(on screen: NSScreen?) -> CGFloat {
        guard let screen else { return 28 }
        if screen.safeAreaInsets.top > 0 {
            return screen.safeAreaInsets.top
        }
        return 14
    }
}

private struct NotchOverlayView: View {
    let title: String
    let rawScript: String
    let notchTopPadding: CGFloat
    @Binding var settings: PrompterSettings
    var onResize: (Double, Bool) -> Void
    var onClose: () -> Void

    @StateObject private var tracker = SpeechTracker()
    @StateObject private var macCamera = MacCameraRecorder()
    @State private var lines: [ScriptLine] = []
    @State private var trackableTokens: [ScriptToken] = []
    @State private var currentTrackIndex: Int = 0
    @State private var isHovering: Bool = false
    @State private var showSelfPreview: Bool = true

    private var activeTokenID: Int? {
        guard currentTrackIndex >= 0 && currentTrackIndex < trackableTokens.count else { return nil }
        return trackableTokens[currentTrackIndex].id
    }

    private var progressFraction: Double {
        guard !trackableTokens.isEmpty else { return 0 }
        return min(1.0, Double(currentTrackIndex + 1) / Double(trackableTokens.count))
    }

    private var visibleWindowTokens: [ScriptToken] {
        guard !trackableTokens.isEmpty else { return [] }
        let start = max(0, currentTrackIndex - 5)
        let end = min(trackableTokens.count - 1, currentTrackIndex + 26)
        return Array(trackableTokens[start...end])
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                // Space reserved flush against the MacBook camera notch
                HStack(spacing: 8) {
                    // Left ear: mic live status dot + recording timer / word counter
                    HStack(spacing: 5) {
                        Circle()
                            .fill(macCamera.isRecording ? Color.red : (tracker.isListening ? Color.green : Color.white.opacity(0.35)))
                            .frame(width: 7, height: 7)
                        if macCamera.isRecording {
                            Text(MacCameraRecorder.formatDuration(macCamera.recordingDuration))
                                .font(.system(size: 10, weight: .bold).monospacedDigit())
                                .foregroundStyle(Color.red)
                        } else if let countdown = macCamera.countdownRemaining {
                            Text("REC in \(countdown)...")
                                .font(.system(size: 10, weight: .bold).monospacedDigit())
                                .foregroundStyle(Color.amberHighlight)
                        } else {
                            Text("\(currentTrackIndex + (trackableTokens.isEmpty ? 0 : 1))/\(trackableTokens.count)")
                                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.65))
                        }
                    }
                    .padding(.leading, 14)

                    Spacer()

                    // Right ear: quick hover controls + always-accessible record button
                    HStack(spacing: 6) {
                        if isHovering {
                            Button {
                                settings.notchHideFromScreenShare.toggle()
                                NotchPrompterController.shared.updateSharingType(
                                    hideFromScreenShare: settings.notchHideFromScreenShare
                                )
                            } label: {
                                Image(systemName: settings.notchHideFromScreenShare ? "eye.slash.fill" : "eye.fill")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(settings.notchHideFromScreenShare ? Color.amberHighlight : .white.opacity(0.75))
                            }
                            .buttonStyle(.plain)
                            .help(settings.notchHideFromScreenShare ? "Hidden from screen sharing" : "Visible in screen sharing")

                            Button {
                                settings.notchFontSize = max(16, settings.notchFontSize - 2)
                            } label: {
                                Text("A-")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.8))
                            }
                            .buttonStyle(.plain)

                            Button {
                                settings.notchFontSize = min(30, settings.notchFontSize + 2)
                            } label: {
                                Text("A+")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.8))
                            }
                            .buttonStyle(.plain)

                            Button {
                                let next: Double
                                if settings.notchWidth < 460 { next = 520 }
                                else if settings.notchWidth < 600 { next = 660 }
                                else { next = 420 }
                                settings.notchWidth = next
                                onResize(next, macCamera.isSessionRunning && showSelfPreview)
                            } label: {
                                Image(systemName: "arrow.left.and.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.8))
                            }
                            .buttonStyle(.plain)
                            .help("Cycle width")

                            Button {
                                currentTrackIndex = 0
                                tracker.liveTranscriptTail = ""
                            } label: {
                                Image(systemName: "arrow.counterclockwise")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.8))
                            }
                            .buttonStyle(.plain)
                            .help("Reset to start")

                            Button {
                                toggleListening()
                            } label: {
                                Image(systemName: tracker.isListening ? "mic.fill" : "mic.slash.fill")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(tracker.isListening ? Color.amberHighlight : .white.opacity(0.6))
                            }
                            .buttonStyle(.plain)
                            .help(tracker.isListening ? "Pause mic" : "Resume mic")
                        }

                        // Toggle self-preview visibility while camera session is running
                        if macCamera.isSessionRunning {
                            Button {
                                showSelfPreview.toggle()
                                onResize(settings.notchWidth, showSelfPreview)
                            } label: {
                                Image(systemName: showSelfPreview ? "person.crop.rectangle.fill" : "person.crop.rectangle")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(showSelfPreview ? Color.amberHighlight : .white.opacity(0.6))
                            }
                            .buttonStyle(.plain)
                            .help(showSelfPreview ? "Hide self preview" : "Show self preview")
                        }

                        // Always-accessible One-Click Record / Stop button
                        Button {
                            toggleNotchRecording()
                        } label: {
                            HStack(spacing: 3) {
                                if macCamera.isRecording {
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(Color.red)
                                        .frame(width: 7, height: 7)
                                    Text("STOP")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(.white)
                                } else {
                                    Circle()
                                        .fill(Color.red)
                                        .frame(width: 7, height: 7)
                                    Text(macCamera.countdownRemaining != nil ? "..." : "REC")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(.white.opacity(0.9))
                                }
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(macCamera.isRecording ? Color.red.opacity(0.35) : Color.white.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help(macCamera.isRecording ? "Stop recording and save to Movies/JPrompter" : "Start camera recording (3s countdown)")

                        if isHovering {
                            Button {
                                macCamera.stopAll()
                                tracker.stop()
                                onClose()
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.85))
                            }
                            .buttonStyle(.plain)
                            .help("Close notch mode")
                        }
                    }
                    .padding(.trailing, 14)
                }
                .frame(height: max(22, notchTopPadding))

                // Centered rolling teleprompter lines directly under the camera lens
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        FlowTokenLayout(spacing: settings.notchFontSize * 0.25, lineSpacing: 6) {
                            ForEach(trackableTokens) { token in
                                let activeID = activeTokenID
                                let isCurrent = activeID == token.id
                                let isSpoken = activeID.map { token.id < $0 } ?? false

                                Text(token.text)
                                    .font(.system(size: settings.notchFontSize, weight: isCurrent ? .bold : .semibold))
                                    .foregroundStyle(
                                        isCurrent ? Color.amberHighlight :
                                        (isSpoken ? Color.white.opacity(0.32) : Color.white.opacity(0.95))
                                    )
                                    .id("ntok-\(token.id)")
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        if let idx = trackableTokens.firstIndex(where: { $0.id == token.id }) {
                                            currentTrackIndex = idx
                                        }
                                    }
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 4)
                        .padding(.bottom, 64)
                    }
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.0),
                                .init(color: .black, location: 0.14),
                                .init(color: .black, location: 0.80),
                                .init(color: .clear, location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .onChange(of: currentTrackIndex) { _, newIdx in
                        guard newIdx >= 0 && newIdx < trackableTokens.count else { return }
                        let tokID = trackableTokens[newIdx].id
                        withAnimation(.easeInOut(duration: 0.22)) {
                            proxy.scrollTo("ntok-\(tokID)", anchor: UnitPoint(x: 0.5, y: 0.28))
                        }
                    }
                }
                .padding(.bottom, 6)

                // Mirrored live self-preview while recording (toggleable)
                if macCamera.isSessionRunning && showSelfPreview {
                    ZStack(alignment: .topLeading) {
                        MacCameraPreviewView(session: macCamera.session)
                            .frame(width: 220, height: 124)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(macCamera.isRecording ? Color.red.opacity(0.85) : Color.white.opacity(0.22), lineWidth: 1.5)
                            )

                        if macCamera.isRecording {
                            HStack(spacing: 4) {
                                Circle().fill(Color.red).frame(width: 6, height: 6)
                                Text("REC")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.55), in: Capsule())
                            .padding(6)
                        }
                    }
                    .padding(.bottom, 12)
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
                }
            }

            // Toast / Error pill inside bottom edge of notch overlay
            if let toast = macCamera.toastMessage {
                Button {
                    macCamera.revealLastRecording()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                        Text("\(toast) · Show")
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.green, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.bottom, 12)
            } else if let error = macCamera.errorMessage {
                Text(error)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.red.opacity(0.85), in: Capsule())
                    .padding(.bottom, 12)
            }

            // Thin amber progress bar along bottom edge
            GeometryReader { barGeo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08))
                    Capsule()
                        .fill(Color.amberHighlight)
                        .frame(width: barGeo.size.width * progressFraction)
                        .animation(.easeOut(duration: 0.2), value: progressFraction)
                }
            }
            .frame(height: 2.5)
            .padding(.horizontal, 22)
            .padding(.bottom, 5)
        }
        .background(
            UnevenRoundedRectangle(
                cornerRadii: .init(topLeading: 0, bottomLeading: 22, bottomTrailing: 22, topTrailing: 0),
                style: .continuous
            )
            .fill(Color(red: 0.04, green: 0.04, blue: 0.05).opacity(0.95))
            .overlay(
                UnevenRoundedRectangle(
                    cornerRadii: .init(topLeading: 0, bottomLeading: 22, bottomTrailing: 22, topTrailing: 0),
                    style: .continuous
                )
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
            )
        )
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovering = hovering
            }
        }
        .onChange(of: macCamera.isSessionRunning) { _, running in
            onResize(settings.notchWidth, running && showSelfPreview)
        }
        .onAppear {
            let parsed = ScriptParser.parse(rawScript)
            lines = parsed.lines
            trackableTokens = parsed.trackableTokens
            currentTrackIndex = 0
            tracker.onWordsRecognized = { words in
                guard !trackableTokens.isEmpty else { return }
                if let matched = WordAligner.findBestIndex(
                    currentIndex: currentTrackIndex,
                    spokenWords: words,
                    trackableTokens: trackableTokens
                ) {
                    currentTrackIndex = matched
                }
            }
            macCamera.onAudioSampleBuffer = { sampleBuffer in
                tracker.appendExternalSampleBuffer(sampleBuffer)
            }
            tracker.requestPermissionsAndStart(localeIdentifier: settings.localeIdentifier, externalAudio: false)
        }
        .onDisappear {
            macCamera.stopAll()
            tracker.stop()
        }
    }

    private func toggleNotchRecording() {
        if macCamera.isRecording || macCamera.countdownRemaining != nil {
            macCamera.stopAll()
            tracker.stop()
            tracker.requestPermissionsAndStart(localeIdentifier: settings.localeIdentifier, externalAudio: false)
        } else {
            tracker.stop()
            macCamera.startSessionAndRecord { ok in
                if ok {
                    tracker.requestPermissionsAndStart(localeIdentifier: settings.localeIdentifier, externalAudio: true)
                } else {
                    tracker.requestPermissionsAndStart(localeIdentifier: settings.localeIdentifier, externalAudio: false)
                }
            }
        }
    }

    private func toggleListening() {
        if tracker.isListening {
            tracker.stop()
        } else {
            tracker.requestPermissionsAndStart(
                localeIdentifier: settings.localeIdentifier,
                externalAudio: macCamera.isSessionRunning
            )
        }
    }
}
#endif
