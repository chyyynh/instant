import InstantCore
import SwiftUI

#if os(macOS)
/// ⌘, : the standard Settings window, one grouped form per tab.
struct SettingsView: View {
    #if DEBUG
    @State private var tab = ProcessInfo.processInfo.environment["INSTANT_SETTINGS_TAB"] ?? "general"
    #else
    @State private var tab = "general"
    #endif

    var body: some View {
        TabView(selection: $tab) {
            Tab("一般", systemImage: "gearshape", value: "general") {
                Form { GeneralSettings() }.formStyle(.grouped)
            }
            Tab("字幕", systemImage: "captions.bubble", value: "captions") {
                Form { CaptionSettings() }.formStyle(.grouped)
            }
            Tab("服務", systemImage: "key", value: "services") {
                Form { RecognitionSettings() }.formStyle(.grouped)
            }
            Tab("AI", systemImage: "sparkles", value: "ai") {
                Form { AIAppSettings() }.formStyle(.grouped)
            }
        }
        .scenePadding()
        .frame(width: 500, height: 420)
    }
}

/// Letting AI apps on this Mac read the listenings: Instant asks no AI itself. They start
/// instant-mcp, which is inside the app, and talk to it over MCP; nothing goes over the network.
private struct AIAppSettings: View {
    /// Where instant-mcp is, in this copy of the app.
    private let server = Bundle.main.url(forAuxiliaryExecutable: "instant-mcp")?.path
        ?? "/Applications/Instant.app/Contents/MacOS/instant-mcp"

    var body: some View {
        Section {
            Text("Instant 本身不連任何 AI。這台 Mac 上的 AI app 可以讀你的聆聽紀錄，也能看到正在聽的字幕，例如問「剛剛他說什麼」。可以同時接好幾個，各自獨立。")
                .foregroundStyle(.secondary)
        }
        Section {
            CopyableCommand(text: "claude mcp add --scope user instant -- \(quoted)")
        } header: {
            Text("Claude Code")
        } footer: {
            Text("在終端機執行一次，每個資料夾都能用。")
        }
        Section {
            CopyableCommand(text: "codex mcp add instant -- \(quoted)")
        } header: {
            Text("Codex")
        } footer: {
            Text("終端機的 Codex 和 ChatGPT app 裡的 Codex 共用這個設定。")
        }
        Section("Gemini CLI") {
            CopyableCommand(text: "gemini mcp add --scope user instant \(quoted)")
        }
        Section("VS Code") {
            CopyableCommand(text: "code --add-mcp '\(json(["name": "instant", "command": server]))'")
        }
        Section("Cursor") {
            Button("加到 Cursor", systemImage: "plus.circle") {
                // Cursor asks before it adds the server.
                let config = Data(json(["command": server]).utf8).base64EncodedString()
                var link = URLComponents(string: "cursor://anysphere.cursor-deeplink/mcp/install")!
                link.queryItems = [URLQueryItem(name: "name", value: "instant"), URLQueryItem(name: "config", value: config)]
                if let url = link.url { NSWorkspace.shared.open(url) }
            }
        }
        Section {
            CopyableCommand(text: """
                {
                  "mcpServers": {
                    "instant": { "command": "\(server)" }
                  }
                }
                """)
        } header: {
            Text("Claude Desktop、LM Studio 和其他 app")
        } footer: {
            Text("加進該 app 的 MCP 設定檔。ChatGPT 的對話只能接網路上的服務，接不了 Instant。AI 會讀到所有聆聽紀錄的字幕與翻譯；整個過程都在這台 Mac 上，Instant 不經過網路。")
        }
    }

    /// One line of JSON, for a command or a link.
    private func json(_ object: [String: String]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// The path for a shell, quoted if it has spaces.
    private var quoted: String {
        server.contains(" ") ? "'\(server)'" : server
    }
}

/// A command or snippet to paste somewhere, with a button that copies it.
private struct CopyableCommand: View {
    let text: String
    @State private var copied = false

    var body: some View {
        HStack(alignment: .top) {
            Text(text)
                .font(.system(.callout, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(copied ? "已拷貝" : "拷貝", systemImage: copied ? "checkmark" : "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                copied = true
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    copied = false
                }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help("拷貝")
        }
    }
}

private struct GeneralSettings: View {
    @Environment(LiveSession.self) private var session
    @AppStorage(Pref.showMenuBarExtra) private var showMenuBarExtra = true

    var body: some View {
        @Bindable var session = session
        Section {
            Picker("音源", selection: $session.input) {
                Label("麥克風", systemImage: "mic").tag(LiveSession.Input.microphone)
                Label("Mac 聲音", systemImage: "speaker.wave.2").tag(LiveSession.Input.systemAudio)
            }
            .disabled(session.status.isActive)
        } footer: {
            Text("「Mac 聲音」會聽這台 Mac 播出的所有聲音，例如影片或線上會議。")
        }
        Section {
            LanguagePickers(session: session)
        }
        Section {
            RecordingToggle()
        }
        Section {
            Toggle("在選單列顯示 Instant", isOn: $showMenuBarExtra)
        }
        if Updater.shared.isAvailable {
            @Bindable var updater = Updater.shared
            Section {
                Toggle("自動檢查更新", isOn: $updater.checksAutomatically)
                Toggle("自動下載更新", isOn: $updater.downloadsAutomatically)
                    .disabled(!updater.checksAutomatically)
            } footer: {
                Text("目前是 \(Bundle.main.version)。下載好的更新不會打斷你：側邊欄底下會出現「重新開啟以更新」，或等你結束 Instant 時安裝。也可以從「Instant › 檢查更新…」手動檢查。")
            }
        }
    }
}

extension Bundle {
    /// "0.2.0（5）": the version and the build.
    var version: String {
        let short = object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(short)（\(build)）"
    }
}
#else
/// iOS settings, from the gear in the navigation bar.
struct SettingsSheet: View {
    @Environment(LiveSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("語言") { LanguagePickers(session: session) }
                Section { RecordingToggle() }
                RecognitionSettings()
                CaptionSettings()
            }
            .navigationTitle("設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成", systemImage: "checkmark") { dismiss() }
                }
            }
        }
    }
}
#endif

private struct RecordingToggle: View {
    @Environment(LiveSession.self) private var session

    var body: some View {
        Toggle(isOn: session.recordingEnabledBinding) {
            Text("錄音")
            Text("聆聽時一起錄音，之後可以邊聽邊看字幕。關掉的話，紀錄裡只有字幕。只存在這台裝置上")
        }
        .disabled(session.status.isActive)
    }
}

/// Who recognizes speech: on-device, or a cloud service with the user's key.
private struct RecognitionSettings: View {
    @Environment(LiveSession.self) private var session
    @Environment(AppUI.self) private var ui
    @State private var key = ""

    var body: some View {
        let engine = session.engine
        Section {
            Picker("辨識引擎", selection: session.engineBinding) {
                ForEach(SpeechEngine.allCases) { engine in
                    Text(engine.isCloud ? "\(engine.name)（雲端）" : "\(engine.name)（裝置上）").tag(engine)
                }
            }
            .disabled(session.status.isActive)
        } header: {
            Text("語音辨識")
        } footer: {
            Text(engine.info.summary)
        }
        if let apiKey = engine.info.key {
            Section {
                if ui.speechKeySet[engine] == true {
                    LabeledContent("API key", value: "已設定")
                    Button("移除 API key", role: .destructive) { ui.setSpeechKey(nil, for: engine) }
                } else {
                    HStack {
                        SecureField("API key", text: $key, prompt: Text("貼上 API key"))
                            .onSubmit(save)
                        Button("儲存", action: save)
                            .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    Link("取得 API key", destination: apiKey.url)
                }
            } header: {
                Text(engine.name)
            } footer: {
                Text("API key 存在這台裝置的鑰匙圈裡。")
            }
            .onChange(of: engine) { key = "" }
        }
    }

    private func save() {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        ui.setSpeechKey(trimmed, for: session.engine)
        key = ""
    }
}

/// Caption size, original text, and the floating captions (Mac).
private struct CaptionSettings: View {
    @AppStorage(Pref.captionPoints) private var captionPoints = CaptionMetrics.standard
    @AppStorage(Pref.showOriginal) private var showOriginal = true
    @AppStorage(Pref.furigana) private var furigana = true
    @AppStorage(Pref.originalFirst) private var originalFirst = false
    @AppStorage(Pref.overlayTranslationOnly) private var overlayTranslationOnly = false

    var body: some View {
        Section {
            Slider(value: $captionPoints, in: CaptionMetrics.range, step: 1) {
                Text("字級")
            } minimumValueLabel: {
                Image(systemName: "textformat.size.smaller")
            } maximumValueLabel: {
                Image(systemName: "textformat.size.larger")
            }
            Toggle(isOn: $showOriginal) {
                Text("顯示原文")
                Text("在翻譯下方以小字顯示原文")
            }
            Toggle(isOn: $originalFirst) {
                Text("原文在上")
                Text("學語言時用：原文放大放在上面，翻譯縮小放在下面")
            }
            .disabled(!showOriginal)
            Toggle(isOn: $furigana) {
                Text("日文標上振假名")
                Text("在原文的漢字上方標出讀音。讀音依單字判斷，不看上下文，偶爾會錯。")
            }
            .disabled(!showOriginal)
        } header: {
            Text("字幕")
        } footer: {
            #if os(macOS)
            Text("也可以用 ⌘+、⌘− 調整，⌘0 回到標準大小。")
            #else
            Text("字幕也會跟著系統的文字大小縮放。")
            #endif
        }
        #if os(macOS)
        Section("浮動字幕") {
            Toggle("只顯示翻譯", isOn: $overlayTranslationOnly)
        }
        #endif
    }
}

