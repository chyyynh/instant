import InstantCore
import AuthenticationServices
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
            Tab("雲端", systemImage: "cloud", value: "cloud") {
                Form { CloudSettings() }.formStyle(.grouped)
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
        RelistenSettings()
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
                RelistenSettings()
                CaptionSettings()
                CloudSettings()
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

/// Cloud recognition: a code turns it on, and then it's a switch. Off, and without a plan,
/// everything stays on the device. Signing in with Apple or Google makes the plan the person's,
/// on each of their devices.
private struct CloudSettings: View {
    @Environment(LiveSession.self) private var session
    @Environment(CloudAccount.self) private var cloud
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.webAuthenticationSession) private var browser
    @State private var code = ""
    @State private var confirmingDelete = false

    var body: some View {
        Group {
            if cloud.offersCloud {
                Section {
                    Toggle(isOn: usesCloud) {
                        Text("雲端辨識")
                        Text("比裝置上辨識更準，翻譯也一起完成。開著的時候，聲音會即時上傳到 Soniox。")
                    }
                    .disabled(session.status.isActive)
                    if let summary = cloud.summary, cloud.isActive {
                        LabeledContent("這個月已用", value: "\(Self.time(summary.usedSeconds)) / \(Self.time(summary.monthlySeconds))")
                        if let expires = summary.expiresAt {
                            LabeledContent("方案到期", value: Date(timeIntervalSince1970: TimeInterval(expires)).formatted(date: .abbreviated, time: .omitted))
                        }
                    }
                } header: {
                    Text("雲端")
                } footer: {
                    Text("關掉的時候，全部在這台裝置上處理。")
                }
            } else {
                Section {
                    HStack {
                        TextField("兌換碼", text: $code)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.characters)
                            #endif
                            .onSubmit(redeem)
                        Button("兌換", action: redeem)
                            .disabled(code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || cloud.busy)
                    }
                } header: {
                    Text("雲端辨識")
                } footer: {
                    Text("雲端辨識比裝置上辨識更準，目前在測試，需要兌換碼。開啟以後聲音才會上傳；沒有開，全部在這台裝置上處理。")
                }
            }
            account
        }
        .task { await cloud.refresh(for: session) }
    }

    @ViewBuilder private var account: some View {
        Section {
            if cloud.isSignedIn {
                LabeledContent("帳號", value: cloud.signedInWith)
                Button("登出") {
                    Task {
                        await cloud.signOut()
                        onDevice()
                    }
                }
                Button("刪除帳號…", role: .destructive) { confirmingDelete = true }
                    .disabled(cloud.busy)
                    .confirmationDialog("刪除帳號？", isPresented: $confirmingDelete) {
                        Button("刪除帳號", role: .destructive) {
                            Task {
                                await cloud.delete()
                                onDevice()
                            }
                        }
                    } message: {
                        Text("帳號和它的方案會從你所有的裝置刪除，無法復原。")
                    }
            } else {
                VStack(spacing: 10) {
                    #if os(macOS)
                    // Apple's web page: the system's button is only for apps from the App Store.
                    Button {
                        Task { await cloud.signIn(with: .apple, in: browser) }
                    } label: {
                        Label("使用 Apple 登入", systemImage: "apple.logo")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(colorScheme == .dark ? .black : .white)
                            .frame(maxWidth: 280, minHeight: 36, maxHeight: 36)
                            .background(colorScheme == .dark ? .white : .black, in: .rect(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    #else
                    SignInWithAppleButton(.signIn, onRequest: cloud.prepare) { result in
                        Task { await cloud.signIn(result) }
                    }
                    .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                    .frame(maxWidth: 280, minHeight: 36, maxHeight: 36)
                    #endif
                    // Google's button, as Google draws it: its mark in colour, on white or near-black.
                    Button {
                        Task { await cloud.signIn(with: .google, in: browser) }
                    } label: {
                        HStack(spacing: 8) {
                            Image("GoogleG").resizable().frame(width: 16, height: 16)
                            Text("使用 Google 登入")
                        }
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(colorScheme == .dark ? Color(white: 0.89) : Color(white: 0.12))
                        .frame(maxWidth: 280, minHeight: 36, maxHeight: 36)
                        .background(colorScheme == .dark ? Color(white: 0.075) : .white, in: .rect(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(colorScheme == .dark ? Color(white: 0.56) : Color(white: 0.45), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity)
                .disabled(cloud.busy)
            }
        } header: {
            Text("帳號")
        } footer: {
            if let problem = cloud.problem {
                Text(problem).foregroundStyle(.red)
            } else if !cloud.isSignedIn {
                Text("登入以後，你的 Mac 和 iPhone 共用同一個方案和時數，每台裝置請用同一種方式登入。Instant 只會拿到 Apple 或 Google 給的一組代號，不會拿到你的名字和 email。")
            }
        }
    }

    /// Recognizing in the cloud or on device, remembered across launches.
    private var usesCloud: Binding<Bool> {
        Binding(get: { session.engine.isCloud },
                set: {
                    session.engine = $0 ? .soniox : .apple
                    UserDefaults.standard.set(session.engine.rawValue, forKey: Pref.speechEngine)
                })
    }

    /// Without an account there's no cloud recognition to go on with.
    private func onDevice() {
        if !cloud.offersCloud, session.engine.isCloud, !session.status.isActive { session.engine = .apple }
    }

    private func redeem() {
        let entered = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !entered.isEmpty, !cloud.busy else { return }
        Task {
            await cloud.redeem(entered)
            if cloud.isActive { code = "" }
        }
    }

    /// "1 hr, 20 min".
    private static func time(_ seconds: Int) -> String {
        Duration.seconds(seconds - seconds % 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}

/// Caption size, original text, and the floating captions (Mac).
private struct CaptionSettings: View {
    @AppStorage(Pref.captionPoints) private var captionPoints = CaptionMetrics.standard
    @AppStorage(Pref.showOriginal) private var showOriginal = true
    @AppStorage(Pref.furigana) private var furigana = true
    @AppStorage(Pref.originalFirst) private var originalFirst = false
    @AppStorage(Pref.overlayTranslationOnly) private var overlayTranslationOnly = false
    #if os(macOS)
    @Environment(AppUI.self) private var ui
    #endif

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
        Section {
            Toggle("只顯示翻譯", isOn: $overlayTranslationOnly)
            let metrics = IslandMetrics(screen: NSScreen.main)
            Slider(value: islandSide(\.width, metrics), in: metrics.widths) {
                Text("動態島寬度")
            } onEditingChanged: { ui.islandPreviewing = $0 }
            Slider(value: islandSide(\.height, metrics), in: metrics.heights) {
                Text("動態島高度")
            } onEditingChanged: { ui.islandPreviewing = $0 }
            Button("動態島回到原本的大小") { ui.islandSize = .zero }
                .disabled(ui.islandSize == .zero)
        } header: {
            Text("浮動字幕")
        } footer: {
            Text("浮動字幕是一張可以拖到任何地方的卡片，從邊緣和角落調整大小。拖到螢幕頂端中間，它會停靠成動態島（有瀏海的螢幕就在瀏海上），有人說話時才往下展開；往下拖就取下來。動態島的大小在這裡調，拖動滑桿時它會展開給你看。")
        }
        #endif
    }

    #if os(macOS)
    /// One side of the island's size open: its own until the user sets it, and both set at once
    /// then (a zero side would be its own again).
    private func islandSide(_ side: WritableKeyPath<CGSize, CGFloat>, _ metrics: IslandMetrics) -> Binding<CGFloat> {
        Binding {
            let size = ui.islandSize
            return size[keyPath: side] > 0 ? size[keyPath: side] : metrics.standard[keyPath: side]
        } set: { value in
            var size = ui.islandSize
            if size.width <= 0 { size.width = metrics.standard.width }
            if size.height <= 0 { size.height = metrics.standard.height }
            size[keyPath: side] = (value / 10).rounded() * 10
            ui.islandSize = size
        }
    }
    #endif
}

