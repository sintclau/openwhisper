import Foundation

/// Installs / removes the `openwhisper` shell command as a symlink to the app's binary.
enum CommandLineInstaller {
    static let target = "/Applications/OpenWhisper.app/Contents/MacOS/OpenWhisper"

    /// Preferred locations, in order.
    static var candidates: [URL] {
        [URL(fileURLWithPath: "/opt/homebrew/bin/openwhisper"),
         FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/openwhisper")]
    }

    /// The link that currently points at the app, if any.
    static var installedLink: URL? {
        candidates.first { (try? FileManager.default.destinationOfSymbolicLink(atPath: $0.path)) == target }
    }

    /// Creates the symlink in the first writable location and returns it.
    @discardableResult
    static func install() throws -> URL {
        let fm = FileManager.default
        var lastError: Error?
        for link in candidates {
            do {
                try fm.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
                if (try? fm.destinationOfSymbolicLink(atPath: link.path)) != nil { try fm.removeItem(at: link) }
                try fm.createSymbolicLink(atPath: link.path, withDestinationPath: target)
                return link
            } catch {
                lastError = error
            }
        }
        throw lastError ?? CocoaError(.fileWriteUnknown)
    }

    static func uninstall() throws {
        if let link = installedLink { try FileManager.default.removeItem(at: link) }
    }
}
