import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

struct ContentView: View {
    @State private var settings: PrompterSettings = SettingsStore.load()
    @State private var scripts: [SavedScript] = ScriptLibraryStore.load()
    @State private var selectedRoute: PrompterRoute? = nil
    @State private var editingScript: SavedScript? = nil
    @State private var isCreatingNew: Bool = false

    var body: some View {
        NavigationStack {
            List {
                if scripts.isEmpty {
                    Section {
                        VStack(spacing: 12) {
                            Image(systemName: "doc.text.badge.plus")
                                .font(.system(size: 40))
                                .foregroundStyle(Color.amberHighlight)
                            Text("No Scripts Yet")
                                .font(.headline)
                            Text("Tap + to paste your script text directly. No special formatting needed.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                            Button {
                                isCreatingNew = true
                            } label: {
                                Label("Add Script", systemImage: "plus")
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 10)
                                    .background(Color.amberHighlight, in: Capsule())
                                    .foregroundStyle(.black)
                            }
                            .buttonStyle(.plain)
                            .padding(.top, 4)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                    }
                } else {
                    Section("My Scripts") {
                        ForEach(scripts) { script in
                            HStack(spacing: 12) {
                                Button {
                                    selectedRoute = PrompterRoute(title: script.title, script: script.body)
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(script.title.isEmpty ? "Untitled Script" : script.title)
                                            .font(.headline)
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text(previewLine(for: script.body))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    editingScript = script
                                } label: {
                                    Image(systemName: "pencil.circle")
                                        .font(.title3)
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Edit script")

                                Button {
                                    selectedRoute = PrompterRoute(title: script.title, script: script.body)
                                } label: {
                                    Image(systemName: "play.circle.fill")
                                        .font(.title2)
                                        .foregroundStyle(Color.amberHighlight)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Open in prompter")
                            }
                            .padding(.vertical, 4)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    deleteScript(script)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                        .onDelete(perform: deleteOffsets)
                    }
                }

                Section("How to Paste a Script") {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Just paste plain text directly — every word will be followed by your voice automatically.", systemImage: "doc.on.clipboard")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Label("Optional: start a line with `## ` to show it as a section title (skipped by voice).", systemImage: "textformat.size")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Label("Optional: start a line with `[CUE] ` for someone else's line or a stage note (shown dim, skipped by voice).", systemImage: "eye")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            }
            .navigationTitle("VoicePrompter")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        isCreatingNew = true
                    } label: {
                        Image(systemName: "plus")
                            .fontWeight(.semibold)
                    }
                    .accessibilityLabel("Add new script")
                }
            }
            .navigationDestination(item: $selectedRoute) { route in
                PrompterView(title: route.title, rawScript: route.script, settings: $settings)
            }
            .sheet(isPresented: $isCreatingNew) {
                ScriptEditorSheet(
                    script: SavedScript(title: "", body: ""),
                    isNew: true,
                    onSave: { newScript in
                        scripts.insert(newScript, at: 0)
                        ScriptLibraryStore.save(scripts)
                        isCreatingNew = false
                    },
                    onDelete: nil
                )
            }
            .sheet(item: $editingScript) { script in
                ScriptEditorSheet(
                    script: script,
                    isNew: false,
                    onSave: { updated in
                        if let idx = scripts.firstIndex(where: { $0.id == updated.id }) {
                            scripts[idx] = updated
                            ScriptLibraryStore.save(scripts)
                        }
                        editingScript = nil
                    },
                    onDelete: { toDelete in
                        deleteScript(toDelete)
                        editingScript = nil
                    }
                )
            }
            .onChange(of: settings) { _, newValue in
                SettingsStore.save(newValue)
            }
        }
        .preferredColorScheme(.dark)
    }

    private func previewLine(for body: String) -> String {
        let firstLine = body
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first(where: { !$0.isEmpty }) ?? "Empty script"
        return firstLine
    }

    private func deleteScript(_ script: SavedScript) {
        scripts.removeAll { $0.id == script.id }
        ScriptLibraryStore.save(scripts)
    }

    private func deleteOffsets(_ offsets: IndexSet) {
        scripts.remove(atOffsets: offsets)
        ScriptLibraryStore.save(scripts)
    }
}

struct PrompterRoute: Identifiable, Hashable {
    let id = UUID()
    let title: String
    let script: String
}

struct ScriptEditorSheet: View {
    @State var script: SavedScript
    let isNew: Bool
    var onSave: (SavedScript) -> Void
    var onDelete: ((SavedScript) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete: Bool = false

    private var canSave: Bool {
        !script.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Title")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("e.g. Part C Presentation", text: $script.title)
                        .textFieldStyle(.roundedBorder)
                }
                .padding(.horizontal)

                HStack {
                    Text("Script Text")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        pasteFromClipboard()
                    } label: {
                        Label("Paste", systemImage: "doc.on.clipboard")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button(role: .destructive) {
                        script.body = ""
                    } label: {
                        Label("Clear", systemImage: "xmark.circle")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(script.body.isEmpty)
                }
                .padding(.horizontal)

                TextEditor(text: $script.body)
                    .font(.body)
                    .padding(8)
                    #if os(iOS)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                    #else
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
                    #endif
                    .padding(.horizontal)

                if !isNew && onDelete != nil {
                    Button(role: .destructive) {
                        confirmDelete = true
                    } label: {
                        Label("Delete Script", systemImage: "trash")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.bordered)
                    .padding(.horizontal)
                }
            }
            .padding(.top, 10)
            .padding(.bottom, 10)
            .navigationTitle(isNew ? "New Script" : "Edit Script")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var toSave = script
                        if toSave.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            toSave.title = "Untitled Script"
                        }
                        toSave.updatedAt = Date()
                        onSave(toSave)
                    }
                    .disabled(!canSave)
                }
            }
            .alert("Delete this script?", isPresented: $confirmDelete) {
                Button("Delete", role: .destructive) {
                    onDelete?(script)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This cannot be undone.")
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 500)
        #endif
    }

    private func pasteFromClipboard() {
        #if os(iOS)
        if let pasted = UIPasteboard.general.string {
            script.body = pasted
        }
        #else
        if let pasted = NSPasteboard.general.string(forType: .string) {
            script.body = pasted
        }
        #endif
    }
}

enum SettingsStore {
    private static let key = "voice_prompter_settings_v1"
    static func load() -> PrompterSettings {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode(PrompterSettings.self, from: data) else {
            return PrompterSettings()
        }
        return decoded
    }
    static func save(_ settings: PrompterSettings) {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

enum ScriptLibraryStore {
    private static let key = "voice_prompter_scripts_v2"
    private static let seedKey = "voice_prompter_seeded_demo_v1"

    static func load() -> [SavedScript] {
        var scripts: [SavedScript] = []
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([SavedScript].self, from: data) {
            scripts = decoded
        }

        if scripts.isEmpty && !UserDefaults.standard.bool(forKey: seedKey) {
            let seeded = defaultSampleScripts()
            scripts.append(contentsOf: seeded)
            save(scripts)
            UserDefaults.standard.set(true, forKey: seedKey)
        }

        return scripts
    }

    static func save(_ scripts: [SavedScript]) {
        if let data = try? JSONEncoder().encode(scripts) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private static func defaultSampleScripts() -> [SavedScript] {
        [
            SavedScript(
                title: "Sample Presentation Script",
                body: """
                ## Introduction

                [CUE] NOTE: Tap the mic button below and read aloud to test real-time voice scrolling.

                Hello everyone, welcome to this quick demo of VoicePrompter. As I speak naturally, the highlighted word moves forward automatically and keeps my place near the top of the screen.

                ## Key Highlights

                First, you can pause, adjust your pace, or even skip a phrase, and the tracker will smoothly catch up without losing your spot.

                Second, you can tap any word on the screen to jump there instantly, or switch between portrait and landscape anytime.

                ## Closing

                Thanks for watching! You can edit or delete this sample script anytime, or tap the plus button to paste your own.
                """
            )
        ]
    }
}
