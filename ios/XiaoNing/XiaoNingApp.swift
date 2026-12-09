import SwiftUI

@main
struct XiaoNingApp: App {
    var body: some Scene {
        WindowGroup { SettingsView() }
    }
}

private let clay = Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255)

/// 小宁键盘 app: version, computer connection, updates, keyboard settings, setup help.
struct SettingsView: View {
    @StateObject private var updater = Updater()
    @StateObject private var link = LinkStatus()
    @State private var settings = XNSettings.load()
    @State private var test = ""
    @State private var showShare = false
    @State private var showClearDone = false
    @State private var pasteResult: String?
    @FocusState private var focused: Bool
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            Form {
                header
                updateSection
                connectionSection
                keyboardSection
                setupSection
                trySection
            }
            .navigationTitle("小宁键盘")
            .navigationBarTitleDisplayMode(.inline)
            .tint(clay)
        }
        .task { await refresh() }
        .onChange(of: phase) { p in if p == .active { Task { await refresh() } } }
        .onChange(of: settings) { s in s.save() }
        .sheet(isPresented: $showShare) { if let u = updater.shareURL { ShareSheet(items: [u]) } }
        .onAppear {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-xnFocus") {
                test = ProcessInfo.processInfo.environment["XN_TEXT"] ?? ""
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { focused = true }
            }
            #endif
        }
    }

    private func refresh() async {
        await link.check()
        if link.online { settings.save() }            // make sure the Mac has the current settings for the keyboard
        await updater.check()
    }

    // MARK: header

    private var header: some View {
        Section {
            VStack(spacing: 8) {
                Image("Logo").resizable().scaledToFit().frame(width: 72, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                Text("小宁键盘").font(.system(size: 20, weight: .semibold))
                Text("版本 \(updater.currentVersion)（\(updater.currentBuild)）").font(.system(size: 13)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .listRowBackground(Color.clear)
        }
    }

    // MARK: update

    private var updateSection: some View {
        Section("更新") {
            switch updater.state {
            case .available(let v):
                VStack(alignment: .center, spacing: 6) {
                    Text("有新版本 \(v)").font(.system(size: 16, weight: .semibold))
                    Text("下载后选「全能签」打开，签名安装即可，配对和设置都会保留。")
                        .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                Button { Task { await updater.download() } } label: { centered("下载新版本", bold: true) }
            case .downloading(let p):
                VStack(spacing: 6) {
                    Text("正在下载… \(Int(p * 100))%").font(.system(size: 14))
                    ProgressView(value: p)
                }
            case .ready:
                Button { showShare = true } label: { centered("下载完成 · 用全能签打开", bold: true) }
            case .latest:
                row("当前版本", "已是最新", ok: true)
                Button { Task { await updater.check() } } label: { centered("检查更新") }
            case .checking:
                row("检查更新", "检查中…")
            case .failed(let m):
                row("检查更新", m)
                Button { Task { await refresh() } } label: { centered("重试") }
            case .idle:
                Button { Task { await updater.check() } } label: { centered("检查更新") }
            }
        }
    }

    // MARK: connection

    private var connectionSection: some View {
        Section {
            HStack {
                Text("电脑连接")
                Spacer()
                Circle().fill(link.online ? Color.green : Color.gray).frame(width: 8, height: 8)
                Text(link.text).foregroundStyle(.secondary)
            }
            if link.online, link.intercom {
                row("Intercom 知识", "已启用", ok: true)
            }
            Button {
                if let s = UIPasteboard.general.string, XNClient.shared.pair(fromCode: s) {
                    pasteResult = "已连接"
                    Task { await refresh() }
                } else {
                    pasteResult = "剪贴板里没有配对码"
                }
            } label: { centered(XNClient.shared.pairing == nil ? "粘贴配对码连接电脑" : "重新配对（粘贴新的配对码）") }
            if let r = pasteResult { Text(r).font(.system(size: 13)).foregroundStyle(.secondary).frame(maxWidth: .infinity) }
        } header: {
            Text("连接电脑")
        } footer: {
            Text("翻译、润色和建议回复由你的 Mac 完成，Mac 需要开着并联网（锁屏没关系）。配对码在 Mac 菜单栏小宁图标 →「手机键盘配对」。")
        }
    }

    // MARK: keyboard

    private var keyboardSection: some View {
        Section {
            Toggle("按键震动", isOn: $settings.haptic)
            Toggle("按键声音", isOn: $settings.sound)
            Picker("默认输入", selection: $settings.startChinese) {
                Text("中文九宫格").tag(true)
                Text("英文").tag(false)
            }
            Button(role: .destructive) {
                settings.historyResetAt = Date().timeIntervalSince1970
                showClearDone = true
            } label: { centered("清除常用词记录") }
            .alert("已清除", isPresented: $showClearDone) { Button("好") {} } message: { Text("下次打开键盘时生效。") }
        } header: {
            Text("键盘设置")
        } footer: {
            Text("改动在下次弹出小宁键盘时生效。震动需要打开「允许完全访问」。")
        }
    }

    // MARK: setup help

    private var setupSection: some View {
        Section {
            step("1", "添加键盘", "设置 → 通用 → 键盘 → 键盘 → 添加新键盘 → 小宁键盘")
            step("2", "允许完全访问", "点「小宁键盘」，打开「允许完全访问」（翻译需要联网）")
            step("3", "连接电脑", "复制 Mac 发来的配对码，先在本页点「粘贴配对码连接电脑」，再在任意输入框切到小宁键盘，两边都会连上")
            Button {
                if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
            } label: { centered("打开系统设置") }
        } header: {
            Text("第一次使用")
        }
    }

    private var trySection: some View {
        Section("试一试") {
            TextField("在这里打字，切换到小宁键盘", text: $test, axis: .vertical)
                .multilineTextAlignment(.center)
                .focused($focused)
        }
    }

    // MARK: helpers

    private func centered(_ s: String, bold: Bool = false) -> some View {
        Text(s).font(.system(size: 16, weight: bold ? .semibold : .regular)).frame(maxWidth: .infinity)
    }

    private func row(_ title: String, _ value: String, ok: Bool = false) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundStyle(ok ? Color.green : .secondary)
        }
    }

    private func step(_ n: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(n).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 22, height: 22).background(clay, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .medium))
                Text(detail).font(.system(size: 13)).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

@MainActor
final class LinkStatus: ObservableObject {
    @Published var online = false
    @Published var intercom = false
    @Published var text = "检查中…"

    func check() async {
        guard XNClient.shared.pairing != nil else { online = false; text = "未配对"; return }
        text = "检查中…"
        let r = await XNClient.shared.pingInfo()
        online = r != nil
        intercom = r?["intercom"] as? Bool ?? false
        text = online ? "已连接" : "连不上（Mac 没开？）"
    }
}

// MARK: - in-app update

@MainActor
final class Updater: ObservableObject {
    enum State: Equatable { case idle, checking, latest, available(String), downloading(Double), ready, failed(String) }
    @Published var state: State = .idle
    @Published var shareURL: URL?
    private var release: XNClient.AppRelease?

    var currentVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?" }
    var currentBuild: Int { Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0") ?? 0 }

    func check() async {
        #if DEBUG
        if let s = ProcessInfo.processInfo.environment["XN_PAIR"] {
            let ok = XNClient.shared.pair(fromCode: s)
            try? "pair=\(ok) len=\(s.count) has=\(XNClient.shared.pairing != nil)".write(toFile: "/tmp/xn-appdbg.txt", atomically: true, encoding: .utf8)
        }
        #endif
        if XNClient.shared.pairing == nil, let s = UIPasteboard.general.string, s.hasPrefix("xnpair:") {
            XNClient.shared.pair(fromCode: s)
        }
        state = .checking
        guard let r = await XNClient.shared.latestApp() else {
            state = XNClient.shared.pairing == nil ? .failed("未配对") : .failed("连不上电脑")
            return
        }
        release = r
        state = r.build > currentBuild ? .available(r.version) : .latest
        #if DEBUG
        if ProcessInfo.processInfo.environment["XN_AUTODL"] != nil, case .available = state { await download() }
        #endif
    }

    func download() async {
        guard let r = release else { return }
        state = .downloading(0)
        do {
            let url = try await XNClient.shared.download(r) { p in self.state = .downloading(p) }
            shareURL = url
            state = .ready
        } catch {
            state = .failed("下载失败，请再试一次")
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
