import UIKit

/// Settings shared between the app and the keyboard. They run in separate processes with separate
/// UserDefaults; a named pasteboard is shared by apps from the same developer team, so both read/write it.
/// (The keyboard can only reach it with 「允许完全访问」 on, which 小宁键盘 needs anyway.)
struct XNSettings: Codable, Equatable {
    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        haptic = try c.decodeIfPresent(Bool.self, forKey: .haptic) ?? true
        sound = try c.decodeIfPresent(Bool.self, forKey: .sound) ?? false
        startChinese = try c.decodeIfPresent(Bool.self, forKey: .startChinese) ?? true
        historyResetAt = try c.decodeIfPresent(Double.self, forKey: .historyResetAt) ?? 0
    }
    var haptic = true
    var sound = false
    var startChinese = true
    var historyResetAt: Double = 0      // app sets this to now; the keyboard clears its learned words when it sees a newer value

    private static let board = UIPasteboard.Name("xiaoning.settings")
    private static let type = "public.data"
    private static let localKey = "xn.settings"

    static func load() -> XNSettings {
        if let d = UIPasteboard(name: board, create: false)?.data(forPasteboardType: type),
           let s = try? JSONDecoder().decode(XNSettings.self, from: d) {
            UserDefaults.standard.set(d, forKey: localKey)
            return s
        }
        if let d = UserDefaults.standard.data(forKey: localKey), let s = try? JSONDecoder().decode(XNSettings.self, from: d) { return s }
        return XNSettings()
    }

    func save() {
        guard let d = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(d, forKey: Self.localKey)
        UIPasteboard(name: Self.board, create: true)?.setData(d, forPasteboardType: Self.type)
        Task { await XNClient.shared.pushSettings(d) }       // the keyboard picks it up from the Mac
    }

    /// keyboard side: newest settings from the Mac (falls back to the last copy)
    static func fetch() async -> XNSettings {
        if let d = await XNClient.shared.pullSettings(), let s = try? JSONDecoder().decode(XNSettings.self, from: d) {
            UserDefaults.standard.set(d, forKey: localKey)
            return s
        }
        return load()
    }
}
