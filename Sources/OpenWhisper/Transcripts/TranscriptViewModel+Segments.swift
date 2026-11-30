import Foundation

/// Favorites, segment table operations and ignored-segment cleanup.
extension TranscriptViewModel {
    var favoriteCount: Int { transcript.paragraphs.filter { $0.favorite == true }.count }

    func toggleFavorite(_ id: UUID) {
        guard let i = index(id) else { return }
        transcript.paragraphs[i].favorite = transcript.paragraphs[i].favorite == true ? nil : true
        scheduleSave()
    }

    func toggleTranscriptFavorite() {
        transcript.isFavorite = transcript.isFavorite == true ? nil : true
        saveNow()
    }

    // MARK: Segments

    func deleteSegments(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        transcript.paragraphs.removeAll { ids.contains($0.id) }
        saveNow()
    }

    /// True when 2+ selected paragraphs are next to each other.
    func canMerge(_ ids: Set<UUID>) -> Bool {
        let idx = ids.compactMap { index($0) }.sorted()
        guard let lo = idx.first, let hi = idx.last else { return false }
        return idx.count == ids.count && idx.count >= 2 && hi - lo == idx.count - 1
    }

    /// Joins adjacent selected segments into the first one; returns its id.
    @discardableResult
    func mergeSegments(_ ids: Set<UUID>) -> UUID? {
        guard canMerge(ids) else { return nil }
        let idx = ids.compactMap { index($0) }.sorted()
        guard let first = idx.first, let last = idx.last else { return nil }
        let group = Array(transcript.paragraphs[first...last])
        var merged = group[0]
        merged.text = group.map(\.text).joined(separator: " ")
        merged.end = group.map(\.end).max() ?? merged.end
        merged.words = group.allSatisfy { $0.words != nil } ? group.flatMap { $0.words ?? [] } : nil
        merged.originalText = nil
        merged.favorite = group.contains { $0.favorite == true } ? true : nil
        if var tr = transcript.translation {
            tr.texts[merged.id.uuidString] = group.compactMap { tr.texts[$0.id.uuidString] }.joined(separator: " ")
            for p in group.dropFirst() { tr.texts[p.id.uuidString] = nil }
            transcript.translation = tr
        }
        transcript.paragraphs.replaceSubrange(first...last, with: [merged])
        saveNow()
        return merged.id
    }

    /// Splits a segment at `time` (seconds), dividing the words in proportion to the time before/after.
    @discardableResult
    func splitSegment(_ id: UUID, at time: Double) -> Bool {
        guard let i = index(id) else { return false }
        let p = transcript.paragraphs[i]
        let words = p.text.split(whereSeparator: \.isWhitespace)
        guard words.count >= 2, time > p.start + 0.05, time < p.end - 0.05 else { return false }
        let fraction = (time - p.start) / (p.end - p.start)
        let k = min(max(1, Int((Double(words.count) * fraction).rounded())), words.count - 1)
        var head = p, tail = p
        head.text = words[..<k].joined(separator: " ")
        head.end = time
        head.originalText = nil
        tail.id = UUID()
        tail.text = words[k...].joined(separator: " ")
        tail.start = time
        head.words = p.words?.filter { $0.start < time }
        tail.words = p.words?.filter { $0.start >= time }
        tail.embedding = nil
        tail.originalText = nil
        transcript.paragraphs.replaceSubrange(i...i, with: [head, tail])
        saveNow()
        return true
    }

    /// The paragraph playing right now that can be split at the current playback time.
    func splitAtPlayback() -> Bool {
        let t = playback.currentTime
        guard let p = transcript.paragraphs.first(where: { $0.start < t && t < $0.end }) else { return false }
        return splitSegment(p.id, at: t)
    }

    // MARK: Ignored segments

    /// Removes paragraphs that match the "Segmente ignorate" rules; returns how many were removed.
    @discardableResult
    func applyIgnoredSegments() -> Int {
        let before = transcript.paragraphs.count
        transcript.paragraphs.removeAll { IgnoredSegments.shouldDrop(text: $0.text) }
        let removed = before - transcript.paragraphs.count
        if removed > 0 { saveNow() }
        return removed
    }
}
