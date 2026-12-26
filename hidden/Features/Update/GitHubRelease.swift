//
//  GitHubRelease.swift
//  Tuckaway
//

import Foundation

// A dotted numeric version ("v1.2", "1.2.0"). Missing components compare as
// zero, so 1.2 == 1.2.0. Pre-release tags ("1.3.0-beta") are not offered:
// GitHub's /releases/latest never returns one, and parsing rejects them.
struct ReleaseVersion: Comparable, CustomStringConvertible {
    let components: [Int]

    init?(_ string: String) {
        var value = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.first == "v" || value.first == "V" { value.removeFirst() }
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { Int($0) }
        guard !parts.isEmpty, numbers.count == parts.count, numbers.allSatisfy({ $0 >= 0 }) else { return nil }
        components = numbers
    }

    var description: String {
        components.map(String.init).joined(separator: ".")
    }

    static func < (lhs: ReleaseVersion, rhs: ReleaseVersion) -> Bool {
        for index in 0..<max(lhs.components.count, rhs.components.count) {
            let left = index < lhs.components.count ? lhs.components[index] : 0
            let right = index < rhs.components.count ? rhs.components[index] : 0
            if left != right { return left < right }
        }
        return false
    }

    static func == (lhs: ReleaseVersion, rhs: ReleaseVersion) -> Bool {
        !(lhs < rhs) && !(rhs < lhs)
    }
}

#if HIDDENBAR_NATIVE_VISIBILITY
// A last check in the future means the clock was turned back; treat it as due
// rather than waiting until that date comes round.
enum UpdateCheckSchedule {
    static func isDue(lastCheck: Date?, now: Date, interval: TimeInterval) -> Bool {
        guard let lastCheck else { return true }
        let elapsed = now.timeIntervalSince(lastCheck)
        return elapsed < 0 || elapsed >= interval
    }
}

// After a failed swap, the work folder may hold the only copy of the old app
// (the rollback failed too). Keep it then; otherwise clean up as usual.
enum UpdateReplacementCleanup {
    // Something at the destination isn't enough: a move across volumes is a copy
    // then a delete, and a half-finished one leaves a broken bundle there. Only
    // the app that was running (same bundle identifier and version) counts as
    // intact; a partly copied new version has the same identifier.
    static func discardWorkDirectory(_ workDirectory: URL, destination: URL, backup: URL,
                                     bundleIdentifier: String?, version: String?, expectedExecutableSize: Int?,
                                     fileManager: FileManager = .default) {
        // Read directly: Bundle(url:) caches by path and would miss a change.
        let info = NSDictionary(contentsOf: destination.appendingPathComponent("Contents/Info.plist"))
        // A rollback that stopped partway can have copied Info.plist but not
        // all of the program, so its size has to match the running one too.
        let executable = (info?["CFBundleExecutable"] as? String).map {
            destination.appendingPathComponent("Contents/MacOS").appendingPathComponent($0)
        }
        let executableSize = executable.flatMap { try? fileManager.attributesOfItem(atPath: $0.path)[.size] as? Int }
        let destinationIsIntact = bundleIdentifier != nil && version != nil
            && info?["CFBundleIdentifier"] as? String == bundleIdentifier
            && info?["CFBundleShortVersionString"] as? String == version
            && executableSize != nil && executableSize == expectedExecutableSize
        let backupExists = fileManager.fileExists(atPath: backup.path)
        guard destinationIsIntact || !backupExists else { return }
        try? fileManager.removeItem(at: workDirectory)
    }
}

// The subset of GitHub's release JSON the updater needs.
struct GitHubRelease: Decodable {
    struct Asset: Decodable {
        let name: String
        let browserDownloadURL: URL
        let size: Int

        enum CodingKeys: String, CodingKey {
            case name, size
            case browserDownloadURL = "browser_download_url"
        }

        static func isCompleteDownload(size actual: Int, expected: Int) -> Bool {
            return expected > 0 && actual == expected
        }
    }

    let tagName: String
    let name: String?
    let body: String?
    let htmlURL: URL
    let draft: Bool
    let prerelease: Bool
    let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case name, body, draft, prerelease, assets
        case tagName = "tag_name"
        case htmlURL = "html_url"
    }

    var version: ReleaseVersion? { ReleaseVersion(tagName) }

    static func updateRequest(url: URL, currentVersion: String) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Tuckaway/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        return request
    }

    // The downloadable app. Releases ship a disk image ("Tuckaway.dmg"); a zip
    // is still accepted because v1.0.0 shipped one. Assets named after the app
    // win over other files of the same kind.
    var appPackage: Asset? {
        for suffix in [".dmg", ".zip"] {
            let matches = assets.filter { $0.name.lowercased().hasSuffix(suffix) }
            if let match = matches.first(where: { $0.name.lowercased().hasPrefix("tuckaway") }) ?? matches.first {
                return match
            }
        }
        return nil
    }

    // The release notes as plain text for the update alert: install and
    // download sections are dropped (the updater does that part), Markdown
    // markup is removed, and long notes are cut at a line.
    var updateNotes: String? {
        body.flatMap { Self.updateNotes(fromMarkdown: $0) }
    }

    static func updateNotes(fromMarkdown markdown: String, limit: Int = 700) -> String? {
        let skippedHeadings: Set<String> = ["install", "installation", "download", "downloads"]
        var paragraphs: [String] = []
        var current: [String] = []
        var skipping = false
        func endParagraph() {
            if !current.isEmpty { paragraphs.append(current.joined(separator: "\n")) }
            current = []
        }
        for rawLine in markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            let headingBody = line.drop(while: { $0 == "#" })
            let isHeading = line.hasPrefix("#") && (headingBody.isEmpty || headingBody.first?.isWhitespace == true)
            if isHeading {
                endParagraph()
                let heading = plainText(String(headingBody).trimmingCharacters(in: .whitespaces))
                skipping = skippedHeadings.contains(heading.lowercased())
                if !skipping && !heading.isEmpty { paragraphs.append(heading) }
            } else if line.isEmpty {
                endParagraph()
            } else if !skipping {
                current.append(plainText(line.hasPrefix("- ") || line.hasPrefix("* ") ? "• " + line.dropFirst(2) : line))
            }
        }
        endParagraph()

        var result = ""
        for paragraph in paragraphs {
            let next = result.isEmpty ? paragraph : result + "\n\n" + paragraph
            if next.count > limit {
                // As many of its lines as fit: a list is one paragraph.
                var separator = result.isEmpty ? "" : "\n\n"
                for line in paragraph.components(separatedBy: "\n") {
                    guard result.count + separator.count + line.count <= limit else { break }
                    result += separator + line
                    separator = "\n"
                }
                if result.isEmpty { result = String(paragraph.prefix(limit)) }
                return result + "…"
            }
            result = next
        }
        return result.isEmpty ? nil : result
    }

    // Links keep their text; bold and code markers go. Single * and _ stay,
    // since they also appear in ordinary text.
    private static func plainText(_ line: String) -> String {
        var text = line.replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        for marker in ["**", "__", "`"] {
            text = text.replacingOccurrences(of: marker, with: "")
        }
        return text
    }

    // Whether this release should be offered to a user running `current`.
    func isUpdate(over current: ReleaseVersion) -> Bool {
        guard !draft, !prerelease, let version else { return false }
        return version > current
    }
}
#endif
