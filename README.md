https://github.com/user-attachments/assets/912e29ad-a868-4d0a-8f9f-66d2a719b8f2

# JPrompter

A native SwiftUI voice-following teleprompter for **iPhone, iPad, and macOS**, built with Apple `Speech` and `AVFoundation`.

## Features

- **Real-time Voice Following**: Automatically highlights and scrolls along as you speak using Apple `SFSpeechRecognizer` + a forward-biased fuzzy `WordAligner` (handles pauses, skipped words, and phrasing variations).
- **Portrait & Landscape**: Adapts layout cleanly to both vertical and horizontal orientations on iPhone, iPad, and Mac.
- **Toggleable Front-Camera Recording (iOS / iPadOS)**: Record 1080p front-camera videos directly over the dimmed teleprompter with 3-second countdown and automatic Photos saving — sharing a single audio stream with speech recognition so there is no microphone conflict.
- **MacBook Notch Floating Mode (macOS)**: Textream-inspired borderless floating overlay beneath the camera notch with mirrored live self-preview, one-click recording saved to `~/Movies/JPrompter/`, and automatic hiding from screen sharing (`sharingType = .none`).
- **Multi-Script Library**: Create, paste, edit, clear, and delete scripts locally. Supports optional `## ` section headings and `[CUE] ` lines (dimmed and skipped by voice tracking).
- **Customizable Prompter Style**: Adjust font size, line spacing, reading band height, background dimming, recognition language (`en-US`, `en-GB`, `en-MY`, `zh-CN`), horizontal mirror mode, and fallback auto-scroll speed.

## Download (GitHub Releases)

- **macOS (`JPrompterMac-1.0.dmg`)**: Download from [Releases](https://github.com/engjin215/VoicePrompter/releases), drag **JPrompter** into **Applications**, and open. *(On first launch, if macOS warns about an unidentified developer, go to **System Settings → Privacy & Security → Open Anyway**.)*
- **iPhone / iPad (`JPrompter-1.0-unsigned.ipa`)**: Download from [Releases](https://github.com/engjin215/VoicePrompter/releases) and sideload via **AltStore**, **SideStore**, or **Sideloadly** using your own Apple ID (or build directly with Xcode below).

## Requirements

- Xcode 15+ (tested on Xcode 27.2)
- iOS 17.0+ / iPadOS 17.0+ / macOS 14.0+
- Optional: [XcodeGen](https://github.com/yonaskolb/XcodeGen) if you modify `project.yml`

## Getting Started

1. Open `JPrompter.xcodeproj` in Xcode.
2. Select the **`JPrompter`** target → **Signing & Capabilities** → choose your **Team**.
3. Select your iPhone / iPad (or **`JPrompterMac`** scheme for macOS preview) and press **`⌘R`**.
4. Grant Microphone, Speech Recognition, and (if using camera mode) Camera & Photos permissions when prompted.

## License

MIT License — see [LICENSE](LICENSE).
