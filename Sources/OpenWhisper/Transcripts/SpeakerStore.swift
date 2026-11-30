import Foundation

struct SpeakerPerson: Identifiable, Codable {
    var id = UUID()
    var name: String
    var samples: [[Float]]
    var updatedAt: Date
}

/// Known people and their voice embeddings, persisted in speakers.json.
@MainActor
final class SpeakerStore: ObservableObject {
    static let shared = SpeakerStore()
    static let maxSamples = 30

    @Published private(set) var people: [SpeakerPerson] = []

    private var fileURL: URL { AppSettings.supportDirectory.appendingPathComponent("speakers.json") }

    private init() {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: fileURL), let list = try? dec.decode([SpeakerPerson].self, from: data) {
            people = list
        }
    }

    /// Adds embeddings to a person (creating them if needed); keeps only the newest `maxSamples`.
    func enroll(name: String, embeddings: [[Float]]) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let new = embeddings.filter { !$0.isEmpty }.map(Vec.normalized)
        if let i = people.firstIndex(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            people[i].samples.append(contentsOf: new)
            if people[i].samples.count > Self.maxSamples {
                people[i].samples.removeFirst(people[i].samples.count - Self.maxSamples)
            }
            people[i].updatedAt = Date()
        } else {
            people.append(SpeakerPerson(name: name, samples: Array(new.suffix(Self.maxSamples)), updatedAt: Date()))
        }
        save()
    }

    func rename(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let i = people.firstIndex(where: { $0.id == id }) else { return }
        people[i].name = name
        people[i].updatedAt = Date()
        save()
    }

    func clearSamples(_ id: UUID) {
        guard let i = people.firstIndex(where: { $0.id == id }) else { return }
        people[i].samples = []
        people[i].updatedAt = Date()
        save()
    }

    func delete(_ id: UUID) {
        people.removeAll { $0.id == id }
        save()
    }

    private func save() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(people) { try? data.write(to: fileURL, options: .atomic) }
    }
}

/// Pure matching logic over a snapshot of known people.
enum SpeakerMatcher {
    /// Best cosine similarity between an embedding and any of the person's samples.
    static func score(_ e: [Float], _ person: SpeakerPerson) -> Float {
        person.samples.map { Vec.dot(e, $0) }.max() ?? -1
    }

    static func best(_ e: [Float], people: [SpeakerPerson], threshold: Float) -> String? {
        let scored = people.map { ($0.name, score(e, $0)) }
        guard let top = scored.max(by: { $0.1 < $1.1 }), top.1 >= threshold else { return nil }
        return top.0
    }

    /// Greedy one-to-one assignment of clusters to people (highest similarity first).
    static func assignClusters(_ means: [String: [Float]], people: [SpeakerPerson], threshold: Float) -> [String: String] {
        var pairs: [(cluster: String, name: String, score: Float)] = []
        for (cluster, mean) in means {
            for p in people { pairs.append((cluster, p.name, score(mean, p))) }
        }
        pairs.sort { $0.score > $1.score }
        var result: [String: String] = [:]
        var used = Set<String>()
        for pair in pairs where pair.score >= threshold {
            guard result[pair.cluster] == nil, !used.contains(pair.name) else { continue }
            result[pair.cluster] = pair.name
            used.insert(pair.name)
        }
        return result
    }

    /// Re-labels every non-manual paragraph from the store; paragraphs without an embedding
    /// inherit from the nearest same-cluster paragraph that has one.
    static func reidentify(_ t: inout Transcript, people: [SpeakerPerson], threshold: Float) {
        var pending: [Int] = []
        for i in t.paragraphs.indices where t.paragraphs[i].labelSource == .auto {
            if let e = t.paragraphs[i].embedding {
                // Fall back to the cluster's person only if this paragraph's own voice doesn't contradict it.
                let clusterName = t.clusterNames[t.paragraphs[i].clusterId]
                let clusterPerson = people.first { $0.name == clusterName }
                let plausible = clusterPerson.map { score(e, $0) >= threshold - 0.25 } ?? false
                t.paragraphs[i].speakerName = best(e, people: people, threshold: threshold)
                    ?? (plausible ? clusterName : nil)
            } else {
                pending.append(i)
            }
        }
        for i in pending {
            let cluster = t.paragraphs[i].clusterId
            let neighbor = t.paragraphs.indices
                .filter { t.paragraphs[$0].clusterId == cluster && t.paragraphs[$0].embedding != nil }
                .min { abs($0 - i) < abs($1 - i) }
            t.paragraphs[i].speakerName = neighbor.flatMap { t.paragraphs[$0].speakerName } ?? t.clusterNames[cluster]
        }
    }
}
