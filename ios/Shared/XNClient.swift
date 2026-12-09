import Foundation
import UIKit

/// Talks to the XiaoNing service running on the user's Mac (Hammerspoon, see xiaoning.lua "phone server").
/// The Mac publishes its current public address to a small file (`discovery`); requests carry the phone token.
final class XNClient {
    static let shared = XNClient()

    struct Pairing: Codable {
        var discovery: String   // URL that returns the Mac's current base URL (plain text)
        var token: String
    }

    private let defaults = UserDefaults.standard
    private let pairingKey = "xn.pairing"
    private let baseKey = "xn.base"
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20
        c.httpMaximumConnectionsPerHost = 4   // keep connections warm: no new TLS handshake per request
        return URLSession(configuration: c)
    }()

    /// The keyboard and the app are separate processes with separate settings. A named pasteboard is
    /// shared by apps from the same developer team, so the keyboard leaves the pairing there for the app.
    private static let sharedBoard = "xiaoning.pairing"

    var pairing: Pairing? {
        get {
            if let p = defaults.data(forKey: pairingKey).flatMap({ try? JSONDecoder().decode(Pairing.self, from: $0) }) { return p }
            if let d = UIPasteboard(name: UIPasteboard.Name(Self.sharedBoard), create: false)?.data(forPasteboardType: "public.data"),
               let p = try? JSONDecoder().decode(Pairing.self, from: d) {
                defaults.set(d, forKey: pairingKey)
                return p
            }
            return nil
        }
        set {
            let d = newValue.flatMap { try? JSONEncoder().encode($0) }
            defaults.set(d, forKey: pairingKey)
            defaults.removeObject(forKey: baseKey)
            if let d { UIPasteboard(name: UIPasteboard.Name(Self.sharedBoard), create: true)?.setData(d, forPasteboardType: "public.data") }
        }
    }

    /// Call from the keyboard (with full access) so the app can read the pairing too.
    func sharePairing() {
        guard let p = pairing, let d = try? JSONEncoder().encode(p) else { return }
        UIPasteboard(name: UIPasteboard.Name(Self.sharedBoard), create: true)?.setData(d, forPasteboardType: "public.data")
    }

    struct AppRelease { let version: String; let build: Int; let ipa: URL }

    /// Newest iPhone app build published by the Mac (nil if offline or not paired).
    func latestApp() async -> AppRelease? {
        guard let r = try? await call("GET", "v1/app"),
              let v = r["version"] as? String, let b = r["build"] as? Int,
              let s = r["ipa"] as? String, let u = URL(string: s) else { return nil }
        return AppRelease(version: v, build: b, ipa: u)
    }

    /// Downloads the ipa to a temp file named like 小宁键盘-1.5.ipa, reporting progress 0…1.
    func download(_ rel: AppRelease, progress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("XiaoNingKeyboard-\(rel.version).ipa")
        try? FileManager.default.removeItem(at: dest)
        let (bytes, resp) = try await URLSession.shared.bytes(from: rel.ipa)
        let total = Double(resp.expectedContentLength > 0 ? resp.expectedContentLength : 3_000_000)
        var data = Data()
        data.reserveCapacity(Int(total))
        var last = 0.0
        for try await b in bytes {
            data.append(b)
            let p = min(Double(data.count) / total, 1)
            if p - last > 0.02 { last = p; await progress(p) }
        }
        guard (resp as? HTTPURLResponse)?.statusCode == 200, data.count > 100_000 else { throw XNError.macOffline }
        try data.write(to: dest)
        await progress(1)
        return dest
    }

    /// Pairing codes look like  xnpair:<base64 json>
    @discardableResult
    func pair(fromCode code: String) -> Bool {
        let t = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix("xnpair:"),
              let data = Data(base64Encoded: String(t.dropFirst(7))),
              let p = try? JSONDecoder().decode(Pairing.self, from: data),
              URL(string: p.discovery) != nil, !p.token.isEmpty else { return false }
        pairing = p
        return true
    }

    private func baseURL(refresh: Bool = false) async throws -> URL {
        if !refresh, let s = defaults.string(forKey: baseKey), let u = URL(string: s) { return u }
        guard let p = pairing, let d = URL(string: p.discovery + (p.discovery.contains("?") ? "&" : "?") + "t=\(Int(Date().timeIntervalSince1970))") else {
            throw XNError.notPaired
        }
        var req = URLRequest(url: d)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, _) = try await session.data(for: req)
        var s = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        // a GitHub gist: {"files": {"xiaoning-mac.txt": {"content": "https://..."}}}
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let files = obj["files"] as? [String: Any],
           let f = files.values.first as? [String: Any], let c = f["content"] as? String {
            s = c.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard s.hasPrefix("https://"), let u = URL(string: s) else { throw XNError.macOffline }
        defaults.set(s, forKey: baseKey)
        return u
    }

    private func call(_ method: String, _ path: String, body: [String: Any]? = nil, retry: Bool = true) async throws -> [String: Any] {
        guard let p = pairing else { throw XNError.notPaired }
        let base = try await baseURL()
        var req = URLRequest(url: base.appendingPathComponent(path))
        req.httpMethod = method
        req.setValue("Bearer \(p.token)", forHTTPHeaderField: "Authorization")
        if let body { req.httpBody = try JSONSerialization.data(withJSONObject: body); req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        do {
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 401 { throw XNError.badToken }
            guard code == 200, let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                // tunnel address changed (Mac restarted): look it up again once
                if retry { _ = try await baseURL(refresh: true); return try await call(method, path, body: body, retry: false) }
                throw XNError.macOffline
            }
            return obj
        } catch let e as XNError {
            throw e
        } catch {
            if retry { _ = try? await baseURL(refresh: true); return try await call(method, path, body: body, retry: false) }
            throw XNError.macOffline
        }
    }

    func pingInfo() async -> [String: Any]? {
        guard let r = try? await call("GET", "v1/ping"), r["ok"] as? Bool == true else { return nil }
        return r
    }

    /// keyboard settings travel through the Mac (the app and the keyboard can't share storage on this signing)
    func pushSettings(_ data: Data) async {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        _ = try? await call("POST", "v1/settings", body: obj)
    }

    func pullSettings() async -> Data? {
        guard let r = try? await call("GET", "v1/settings"), !r.isEmpty else { return nil }
        return try? JSONSerialization.data(withJSONObject: r)
    }

    func ping() async -> Bool {
        (try? await call("GET", "v1/ping"))?["ok"] as? Bool ?? false
    }

    /// Runs a job over one streaming connection (Mac gateway /v2/run); falls back to polling on older Macs.
    func run(action: String, text: String, lang: String? = nil, onUpdate: @escaping @MainActor (String) -> Void) async throws -> String {
        do {
            return try await runStream(action: action, text: text, lang: lang, onUpdate: onUpdate, refreshed: false)
        } catch XNError.notStreaming {
            return try await runPolling(action: action, text: text, lang: lang, onUpdate: onUpdate)
        }
    }

    private func runStream(action: String, text: String, lang: String?, onUpdate: @escaping @MainActor (String) -> Void, refreshed: Bool) async throws -> String {
        guard let p = pairing else { throw XNError.notPaired }
        let base = try await baseURL(refresh: refreshed)
        var req = URLRequest(url: base.appendingPathComponent("v2/run"))
        req.httpMethod = "POST"
        req.timeoutInterval = 95
        req.setValue("Bearer \(p.token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = ["action": action, "text": text]
        if let lang { body["lang"] = lang }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let bytes: URLSession.AsyncBytes, resp: URLResponse
        do {
            (bytes, resp) = try await session.bytes(for: req)
        } catch {
            if !refreshed { return try await runStream(action: action, text: text, lang: lang, onUpdate: onUpdate, refreshed: true) }
            throw XNError.macOffline
        }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw XNError.badToken }
        if code == 404 { throw XNError.notStreaming }
        if code != 200 {
            if !refreshed { return try await runStream(action: action, text: text, lang: lang, onUpdate: onUpdate, refreshed: true) }
            throw XNError.macOffline
        }
        var last = ""
        for try await line in bytes.lines {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            let t = obj["text"] as? String ?? ""
            if t != last { last = t; await onUpdate(t) }
            if obj["done"] as? Bool == true {
                if let err = obj["error"] as? String, !err.isEmpty { throw XNError.server(err) }
                return t
            }
            if let err = obj["error"] as? String, !err.isEmpty, t.isEmpty { throw XNError.server(err) }
        }
        if !last.isEmpty { return last }
        throw XNError.macOffline
    }

    private func runPolling(action: String, text: String, lang: String? = nil, onUpdate: @escaping @MainActor (String) -> Void) async throws -> String {
        var body: [String: Any] = ["action": action, "text": text]
        if let lang { body["lang"] = lang }
        let start = try await call("POST", "v1/job", body: body)
        guard let id = start["id"] as? String else { throw XNError.macOffline }
        let deadline = Date().addingTimeInterval(90)
        var last = ""
        while Date() < deadline {
            try await Task.sleep(nanoseconds: 350_000_000)
            let r = try await call("GET", "v1/job/\(id)", retry: false)
            let t = r["text"] as? String ?? ""
            if t != last { last = t; await onUpdate(t) }
            if r["done"] as? Bool == true {
                if let err = r["error"] as? String, !err.isEmpty { throw XNError.server(err) }
                return t
            }
        }
        throw XNError.timeout
    }
}

enum XNError: LocalizedError {
    case notPaired, macOffline, badToken, timeout, notStreaming, server(String)
    var errorDescription: String? {
        switch self {
        case .notPaired: return "还没有连接电脑：在电脑菜单栏「译」→ 手机键盘配对，复制配对码后再打开键盘"
        case .macOffline: return "连不上电脑：请确认 Mac 开着并联网"
        case .badToken: return "配对已失效，请重新配对"
        case .timeout, .notStreaming: return "超时了，请再试一次"
        case .server(let s): return s
        }
    }
}

/// Splits the translate result into its three parts.
struct ReadResult {
    var translation = "", meaning = "", reply = "", replyZh = ""

    init(_ raw: String) {
        func section(_ name: String) -> String {
            guard let r = raw.range(of: "【\(name)】") else { return "" }
            let rest = raw[r.upperBound...]
            let end = rest.range(of: "【")?.lowerBound ?? rest.endIndex
            return rest[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        translation = section("译文")
        meaning = section("对方想表达")
        var rep = section("建议回复")
        if let z = rep.range(of: "（中文：") {
            replyZh = rep[z.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: "） \n"))
            rep = rep[..<z.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        reply = rep
        if translation.isEmpty && meaning.isEmpty && reply.isEmpty { translation = raw }
    }
}
