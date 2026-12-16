import SwiftUI

@main
struct VoicePrompterApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                #if os(macOS)
                .frame(minWidth: 360, idealWidth: 410, minHeight: 360, idealHeight: 820)
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 410, height: 820)
        #endif
    }
}
