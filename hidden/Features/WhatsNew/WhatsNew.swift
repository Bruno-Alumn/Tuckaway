//
//  WhatsNew.swift
//  Tuckaway
//

import Foundation

// "What's New" after an update: the notes for the releases since the one last
// run, so people who update automatically learn about a new feature without
// reading the release page. CHANGELOG.md's released sections are baked into the
// app bundle (scripts/embed-release-notes.sh), because the App Store build has no
// network access and a released app can't fetch notes for its own version later.
struct ReleaseNotes: Equatable {
    let version: ReleaseVersion
    // The changelog heading without its `## `, e.g. "v1.8.0 (2026-11-02)".
    let heading: String
    // Markdown, as written in CHANGELOG.md.
    let body: String
}

enum WhatsNew {
    static let resourceName = "WhatsNew"

    // An update after a long time away shouldn't open a wall of text; the
    // newest releases say the most about what the app does now.
    static let maxReleases = 5

    // CHANGELOG.md's `## v1.8.0 (…)` sections, newest first. Anything else (the
    // title, `## Unreleased`) is skipped, so a malformed file shows nothing
    // rather than the wrong thing. Reading stops where the versions stop
    // going down: below Tuckaway's v1.0.0 the changelog keeps Hidden Bar's
    // history (v1.11.1 and older), which must never read as a newer release.
    static func parse(_ text: String) -> [ReleaseNotes] {
        var notes: [ReleaseNotes] = []
        var current: (version: ReleaseVersion, heading: String)?
        var lines: [Substring] = []

        func finishSection() {
            guard let current else { return }
            let body = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty {
                notes.append(ReleaseNotes(version: current.version, heading: current.heading, body: body))
            }
        }

        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("## ") {
                finishSection()
                let heading = line.dropFirst(3).trimmingCharacters(in: .whitespaces)
                let name = heading.split(separator: " ").first.map(String.init) ?? ""
                current = ReleaseVersion(name).map { ($0, heading) }
                lines = []
                if let version = current?.version, let previous = notes.last?.version, version >= previous {
                    return notes
                }
            } else if current != nil {
                lines.append(line)
            }
        }
        finishSection()
        return notes
    }

    struct Plan: Equatable {
        // The version to remember as seen, if it changes.
        let recordSeen: String?
        let show: [ReleaseNotes]
    }

    // What to do at launch. `lastSeen` is nil both for a fresh install and for
    // someone updating from a version older than What's New, so the first
    // launch is passed in to tell them apart: a fresh install has the settings
    // to read, not a list of changes since a version it never ran.
    static func plan(notes: [ReleaseNotes], running: String?, lastSeen: String?,
                     isFirstLaunch: Bool) -> Plan {
        guard let running = ReleaseVersion(running ?? "") else { return Plan(recordSeen: nil, show: []) }
        let seen = ReleaseVersion(lastSeen ?? "")
        // Never record an older version: running an old copy once must not
        // bring back notes already read when the newer one returns.
        let isNewer = seen.map { running > $0 } ?? true
        let record = isNewer ? running.description : nil
        guard !isFirstLaunch else { return Plan(recordSeen: record, show: []) }
        let shown = notes.filter { note in
            guard note.version <= running else { return false }
            if let seen { return note.version > seen }
            return note.version == running
        }
        return Plan(recordSeen: record,
                    show: Array(shown.sorted { $0.version > $1.version }.prefix(maxReleases)))
    }

    enum Line: Equatable {
        // "v1.9.0 (2026-12-01)", when several releases are shown.
        case release(String)
        // "Added"
        case section(String)
        // Both with their inline Markdown.
        case item(String)
        case text(String)
        // How many fixes were left out.
        case moreFixes(Int)
    }

    // A release can fix a hundred small things; the first ones matter most, and
    // the changelog has the rest.
    static let maxFixes = 10

    // What's new comes before what was fixed, whichever way the changelog has it.
    private static let sectionOrder = ["security", "what's new", "added", "changed", "fixed"]

    static func lines(_ notes: [ReleaseNotes]) -> [Line] {
        notes.flatMap { note in
            (notes.count > 1 ? [.release(note.heading)] : []) + lines(note.body)
        }
    }

    // "## Fixed" and "### Fixed", but not "#437 is fixed".
    static func heading(_ line: String) -> String? {
        let line = line.trimmingCharacters(in: .whitespaces)
        let title = line.drop { $0 == "#" }
        guard line.hasPrefix("#"), title.first?.isWhitespace ?? true else { return nil }
        return title.trimmingCharacters(in: .whitespaces)
    }

    static func lines(_ body: String) -> [Line] {
        var sections: [(title: String?, lines: [Line])] = [(nil, [])]
        var continues = false
        for line in body.components(separatedBy: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            let last = sections.count - 1
            if line.isEmpty {
                continues = false
            } else if let heading = heading(line) {
                sections.append((heading.isEmpty ? nil : heading, []))
                continues = false
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                sections[last].lines.append(.item(String(line.dropFirst(2))))
                continues = true
            } else if continues, let wrapped = sections[last].lines.popLast() {
                switch wrapped {
                case .item(let text): sections[last].lines.append(.item(text + " " + line))
                case .text(let text): sections[last].lines.append(.text(text + " " + line))
                default: break
                }
            } else {
                sections[last].lines.append(.text(line))
                continues = true
            }
        }
        // "Signed with…" after the last list is about the whole release.
        var closing: [Line] = []
        if case .text? = sections[sections.count - 1].lines.last, sections[sections.count - 1].lines.count > 1 {
            closing = [sections[sections.count - 1].lines.removeLast()]
        }
        // Sections with other names keep their place after these.
        func rank(_ title: String?) -> Int {
            title.map { sectionOrder.firstIndex(of: $0.lowercased().replacingOccurrences(of: "’", with: "'")) ?? sectionOrder.count } ?? -1
        }
        return sections.enumerated()
            .sorted { (rank($0.element.title), $0.offset) < (rank($1.element.title), $1.offset) }
            .flatMap { _, section -> [Line] in
                guard !section.lines.isEmpty else { return [] }
                let left = section.title == "Fixed" ? section.lines.count - maxFixes : 0
                // "1 more" would take the line that fix fits on.
                let shown = left > 1 ? section.lines.prefix(maxFixes) + [.moreFixes(left)] : section.lines
                return (section.title.map { [.section($0)] } ?? []) + shown
            } + closing
    }
}
