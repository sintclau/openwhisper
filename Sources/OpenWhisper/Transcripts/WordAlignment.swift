import Foundation

/// Maps the words of a paragraph's current text (which may have been edited, cleaned of fillers or
/// run through Find & Replace) onto Whisper's word timings, so playback can highlight the word being spoken.
enum WordAlignment {
    struct Span {
        var range: Range<String.Index>
        var start: Double
        var end: Double
    }

    static func spans(for p: Paragraph) -> [Span] {
        spans(text: p.text, words: p.words ?? [], start: p.start, end: p.end)
    }

    static func spans(text: String, words: [TimedWord], start: Double, end: Double) -> [Span] {
        let ranges = tokenRanges(text)
        guard !ranges.isEmpty else { return [] }
        var times = [(start: Double, end: Double)?](repeating: nil, count: ranges.count)

        // Longest common subsequence between text tokens and timed words; matched tokens take the word's time.
        let a = ranges.map { normalize(text[$0]) }, b = words.map { normalize($0.text) }
        if !b.isEmpty {
            let n = a.count, m = b.count
            var dp = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
            for i in stride(from: n - 1, through: 0, by: -1) {
                for j in stride(from: m - 1, through: 0, by: -1) {
                    dp[i][j] = !a[i].isEmpty && a[i] == b[j] ? dp[i + 1][j + 1] + 1 : max(dp[i + 1][j], dp[i][j + 1])
                }
            }
            var i = 0, j = 0
            while i < n && j < m {
                if !a[i].isEmpty && a[i] == b[j] {
                    times[i] = (words[j].start, words[j].end); i += 1; j += 1
                } else if dp[i + 1][j] >= dp[i][j + 1] { i += 1 } else { j += 1 }
            }
        }

        // Unmatched runs share the time between their matched neighbours, by character count.
        var i = 0
        while i < times.count {
            guard times[i] == nil else { i += 1; continue }
            var k = i
            while k < times.count && times[k] == nil { k += 1 }
            let lo = i > 0 ? times[i - 1]!.end : start
            let hi = k < times.count ? times[k]!.start : end
            let lengths = (i..<k).map { Double(text[ranges[$0]].count) }
            let total = max(lengths.reduce(0, +), 1)
            var t = lo
            for (offset, len) in lengths.enumerated() {
                let d = max(hi - lo, 0) * len / total
                times[i + offset] = (t, t + d)
                t += d
            }
            i = k
        }
        return zip(ranges, times).map { Span(range: $0, start: $1!.start, end: $1!.end) }
    }

    /// Index of the word being spoken at `time`: the last one that has started, nil before the first.
    static func current(_ spans: [Span], at time: Double) -> Int? {
        var lo = 0, hi = spans.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if spans[mid].start <= time { lo = mid + 1 } else { hi = mid }
        }
        return lo > 0 ? lo - 1 : nil
    }

    private static func tokenRanges(_ text: String) -> [Range<String.Index>] {
        var result: [Range<String.Index>] = []
        var i = text.startIndex
        while i < text.endIndex {
            while i < text.endIndex, text[i].isWhitespace { i = text.index(after: i) }
            let s = i
            while i < text.endIndex, !text[i].isWhitespace { i = text.index(after: i) }
            if s < i { result.append(s..<i) }
        }
        return result
    }

    private static func normalize<S: StringProtocol>(_ s: S) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber }
    }
}
