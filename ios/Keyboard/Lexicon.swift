import Foundation

/// Offline pinyin dictionary (built by tools/build_lexicon.py). Lookups are binary searches over sorted lines,
/// so typing Chinese needs no network and candidates appear instantly.
final class Lexicon {
    static let shared = Lexicon()

    struct Candidate: Equatable {
        let word: String
        let consumed: Int      // how many typed letters / digits this candidate uses up
        let pinyin: String
    }

    private final class Table {
        let data: Data
        var starts: [Int] = []
        init?(_ name: String) {
            guard let url = Bundle(for: Lexicon.self).url(forResource: name, withExtension: "txt"),
                  let d = try? Data(contentsOf: url, options: .alwaysMapped) else { return nil }
            data = d
            d.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                let p = raw.bindMemory(to: UInt8.self)
                starts.reserveCapacity(120_000)
                var i = 0
                starts.append(0)
                while i < p.count { if p[i] == 10, i + 1 < p.count { starts.append(i + 1) }; i += 1 }
            }
        }
        private func key(_ line: Int) -> [UInt8] {
            data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                let p = raw.bindMemory(to: UInt8.self)
                var i = starts[line], out: [UInt8] = []
                while i < p.count, p[i] != 9 { out.append(p[i]); i += 1 }
                return out
            }
        }
        private func value(_ line: Int) -> String {
            data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                let p = raw.bindMemory(to: UInt8.self)
                var i = starts[line]
                while i < p.count, p[i] != 9 { i += 1 }
                let s = i + 1
                var e = s
                while e < p.count, p[e] != 10 { e += 1 }
                return String(decoding: UnsafeBufferPointer(rebasing: p[s..<e]), as: UTF8.self)
            }
        }
        /// compares line's key with k without allocating: <0, 0, >0
        private func compare(_ line: Int, _ k: [UInt8]) -> Int {
            data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Int in
                let p = raw.bindMemory(to: UInt8.self)
                var i = starts[line], j = 0
                while true {
                    let a: Int = (i < p.count && p[i] != 9) ? Int(p[i]) : -1
                    let b: Int = j < k.count ? Int(k[j]) : -1
                    if a != b { return a - b }
                    if a == -1 { return 0 }
                    i += 1; j += 1
                }
            }
        }
        /// first line whose key >= k
        private func lowerBound(_ k: [UInt8]) -> Int {
            var lo = 0, hi = starts.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if compare(mid, k) < 0 { lo = mid + 1 } else { hi = mid }
            }
            return lo
        }
        func exact(_ k: String) -> String? {
            let kb = Array(k.utf8)
            let i = lowerBound(kb)
            return i < starts.count && compare(i, kb) == 0 ? value(i) : nil
        }
        /// (key, value) for keys that start with k (excluding k itself), in key order
        func completions(_ k: String, limit: Int) -> [(String, String)] {
            let kb = Array(k.utf8)
            var i = lowerBound(kb), out: [(String, String)] = []
            while i < starts.count, out.count < limit {
                let kk = key(i)
                guard kk.starts(with: kb) else { break }
                if kk != kb { out.append((String(decoding: kk, as: UTF8.self), value(i))) }
                i += 1
            }
            return out
        }
    }

    private lazy var py = Table("py")
    private lazy var t9 = Table("t9")
    lazy var syllables: [String] = {
        guard let url = Bundle(for: Lexicon.self).url(forResource: "syllables", withExtension: "txt"),
              let s = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return s.split(separator: " ").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }()

    static let t9Map: [Character: Character] = {
        var m: [Character: Character] = [:]
        for (d, cs) in ["2": "abc", "3": "def", "4": "ghi", "5": "jkl", "6": "mno", "7": "pqrs", "8": "tuv", "9": "wxyz"] {
            for c in cs { m[c] = Character(d) }
        }
        return m
    }()
    static func digits(_ pinyin: String) -> String { String(pinyin.compactMap { t9Map[$0] }) }

    // MARK: - 26-key pinyin

    func candidates(pinyin input: String) -> [Candidate] {
        guard let t = py, !input.isEmpty else { return [] }
        func words(_ k: String) -> [String] { t.exact(k)?.split(separator: " ").map(String.init) ?? [] }
        var out: [Candidate] = []
        let n = input.count
        let exact = words(input).map { Candidate(word: $0, consumed: n, pinyin: input) }
        if exact.isEmpty, let s = sentence(input, words) { out.append(s) }
        out += exact
        if exact.count < 3 {    // last syllable still being typed
            for (k, v) in t.completions(input, limit: 12) {
                if let w = v.split(separator: " ").first { out.append(Candidate(word: String(w), consumed: n, pinyin: k)) }
            }
        }
        for k in stride(from: n - 1, through: 1, by: -1) {   // words for the beginning of the input
            let pre = String(input.prefix(k))
            for w in words(pre).prefix(k == 1 ? 3 : 6) { out.append(Candidate(word: w, consumed: k, pinyin: pre)) }
            if out.count > 60 { break }
        }
        return dedupe(out)
    }

    // MARK: - 9-key pinyin

    private lazy var logTotal: Double = {
        guard let url = Bundle(for: Lexicon.self).url(forResource: "total", withExtension: "txt"),
              let s = try? String(contentsOf: url, encoding: .utf8), let n = Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) else { return log(8e7) }
        return log(n)
    }()

    private struct Entry { let word: String; let pinyin: String; let freq: Double }

    private func t9Entries(_ k: String, fixed: String) -> [Entry] {
        guard let t = t9 else { return [] }
        return (t.exact(k) ?? "").split(separator: " ").compactMap { item -> Entry? in
            let p = item.split(separator: "|")
            guard p.count >= 2 else { return nil }
            return Entry(word: String(p[0]), pinyin: String(p[1]), freq: p.count > 2 ? Double(p[2]) ?? 1 : 1)
        }.filter { fixed.isEmpty || $0.pinyin.hasPrefix(fixed) || fixed.hasPrefix($0.pinyin) }
    }

    /// digits typed on the keypad; `fixed` = pinyin letters the user already chose from the syllable column
    func candidates(digits input: String, fixed: String = "") -> [Candidate] {
        guard let t = t9, !input.isEmpty else { return [] }
        let chars = Array(input)
        let n = chars.count
        var memo: [String: [Entry]] = [:]
        func entries(_ i: Int, _ j: Int) -> [Entry] {
            let k = String(chars[i..<j])
            let mk = (i == 0 ? "#" : "") + k
            if let m = memo[mk] { return m }
            // the syllable filter only applies to the start of the input
            let e = t9Entries(k, fixed: i == 0 ? fixed : "")
            memo[mk] = e
            return e
        }
        func score(_ e: Entry) -> Double { log(max(e.freq, 1)) - logTotal }

        // most likely split of the whole input (Viterbi over word log-probabilities)
        var best = [Double](repeating: -.infinity, count: n + 1)
        var back = [(Int, Entry?)](repeating: (0, nil), count: n + 1)
        best[0] = 0
        for i in 0..<n where best[i] > -.infinity {
            for j in (i + 1)...min(n, i + 14) {
                guard let e = entries(i, j).first else { continue }
                let s = best[i] + score(e)
                if s > best[j] { best[j] = s; back[j] = (i, e) }
            }
        }
        // the last syllable may still be half typed: allow it to complete
        var tail: (Double, Int, Entry)? = nil
        for i in stride(from: n - 1, through: 0, by: -1) where best[i] > -.infinity && n - i <= 6 {
            if let (_, v) = t.completions(String(chars[i..<n]), limit: 1).first,
               let f = v.split(separator: " ").first {
                let p = f.split(separator: "|")
                if p.count >= 2 {
                    let e = Entry(word: String(p[0]), pinyin: String(p[1]), freq: p.count > 2 ? Double(p[2]) ?? 1 : 1)
                    let s = best[i] + score(e) - 4
                    if tail == nil || s > tail!.0 { tail = (s, i, e) }
                }
            }
        }
        func path(to j: Int) -> [Entry] {
            var out: [Entry] = [], k = j
            while k > 0, let e = back[k].1 { out.insert(e, at: 0); k = back[k].0 }
            return out
        }
        var out: [Candidate] = []
        var sentence: [Entry] = []
        if best[n] > -.infinity && (tail == nil || best[n] >= tail!.0) {
            sentence = path(to: n)
        } else if let tl = tail {
            sentence = path(to: tl.1) + [tl.2]
        }
        if sentence.count > 1 {
            out.append(Candidate(word: sentence.map(\.word).joined(), consumed: n, pinyin: sentence.map(\.pinyin).joined(separator: "'")))
        }
        // whole-input words
        let exact = entries(0, n)
        out += exact.map { Candidate(word: $0.word, consumed: n, pinyin: $0.pinyin) }
        if exact.count < 3 {
            for (_, v) in t.completions(input, limit: 15) {
                if let f = v.split(separator: " ").first {
                    let p = f.split(separator: "|")
                    if p.count >= 2, fixed.isEmpty || String(p[1]).hasPrefix(fixed) {
                        out.append(Candidate(word: String(p[0]), consumed: n, pinyin: String(p[1])))
                    }
                }
            }
        }
        // the first word of the best split, then other words for the beginning of the input
        if let first = sentence.first, sentence.count > 1 {
            out.append(Candidate(word: first.word, consumed: Self.digits(first.pinyin).count, pinyin: first.pinyin))
        }
        for k in stride(from: n - 1, through: 1, by: -1) {
            for e in entries(0, k).prefix(k == 1 ? 4 : 6) {
                out.append(Candidate(word: e.word, consumed: k, pinyin: e.pinyin))
            }
            if out.count > 60 { break }
        }
        return dedupe(out)
    }

    /// syllables whose keypad code matches the start of the digits (longest first), for the left column
    private lazy var syllableCodes: [(String, String)] =
        syllables.sorted { $0.count > $1.count }.map { ($0, Self.digits($0)) }.filter { !$0.1.isEmpty }
    func syllables(forDigits d: String) -> [String] {
        syllableCodes.filter { d.hasPrefix($0.1) }.map { $0.0 }
    }

    // MARK: - helpers

    /// greedy longest-word segmentation for a whole phrase, e.g. qingwennideshijian → 请问你的时间
    private func sentence(_ input: String, _ words: (String) -> [String]) -> Candidate? {
        var i = input.startIndex, text = "", parts = 0
        while i < input.endIndex {
            var found = false
            var j = input.index(i, offsetBy: min(18, input.distance(from: i, to: input.endIndex)))
            while j > i {
                if let w = words(String(input[i..<j])).first { text += w; i = j; found = true; parts += 1; break }
                j = input.index(before: j)
            }
            if !found { return nil }
        }
        return parts > 1 ? Candidate(word: text, consumed: input.count, pinyin: input) : nil
    }

    private func dedupe(_ c: [Candidate]) -> [Candidate] {
        var seen = Set<String>(), out: [Candidate] = []
        for x in c where !seen.contains(x.word) { seen.insert(x.word); out.append(x) }
        return out
    }
}
