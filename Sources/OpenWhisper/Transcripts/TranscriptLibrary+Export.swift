import Foundation

extension TranscriptLibrary {
    /// Exports each transcript into `folder` in the chosen format; returns how many files were written.
    @discardableResult
    func export(ids: Set<String>, to folder: URL, options: ExportOptions) -> Int {
        var count = 0
        for item in items where ids.contains(item.id) {
            guard let transcript = transcript(for: item.id) else { continue }
            let base = item.title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            var url = folder.appendingPathComponent(base).appendingPathExtension(options.format.fileExtension)
            var n = 2
            while FileManager.default.fileExists(atPath: url.path) {
                url = folder.appendingPathComponent("\(base) (\(n))").appendingPathExtension(options.format.fileExtension)
                n += 1
            }
            if TranscriptExporter.write(transcript, options: options, to: url) { count += 1 }
        }
        return count
    }
}
