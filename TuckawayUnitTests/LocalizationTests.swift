//
//  LocalizationTests.swift
//  TuckawayUnitTests
//

import XCTest

// Every language must translate exactly the English strings, with the same
// placeholders, so a new string can't ship English-only by accident.
final class LocalizationTests: XCTestCase {
    // The source files, found next to this test, so it runs without the app bundle.
    private let resources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("hidden")

    private var languages: [String] {
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: resources.path)) ?? []
        return folders.filter { $0.hasSuffix(".lproj") && $0 != "Base.lproj" && $0 != "en.lproj" }
            .map { String($0.dropLast(".lproj".count)) }
    }

    private func strings(_ language: String) throws -> [String: String] {
        let url = resources.appendingPathComponent("\(language).lproj/Localizable.strings")
        return try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String], "\(language) doesn't parse")
    }

    private func placeholders(_ text: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: "%[@d]")
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .map { (text as NSString).substring(with: $0.range) }
    }

    func testEveryLanguageHasExactlyTheEnglishStrings() throws {
        let english = try strings("en")
        XCTAssertEqual(languages.count, 12, "languages: \(languages)")

        for language in languages {
            let translated = try strings(language)
            XCTAssertEqual(Set(translated.keys).subtracting(english.keys), [], "\(language) has unused strings")
            XCTAssertEqual(Set(english.keys).subtracting(translated.keys), [], "\(language) is missing strings")
            for (key, value) in english {
                guard let translation = translated[key] else { continue }
                XCTAssertEqual(placeholders(translation), placeholders(value), "\(language): \(key)")
                XCTAssertFalse(translation.isEmpty, "\(language): \(key)")
            }
        }
    }

    // The text of the Location prompt, which macOS reads from its own file.
    func testEveryLanguageHasTheLocationPrompt() throws {
        let info = try XCTUnwrap(NSDictionary(contentsOf: resources.appendingPathComponent("Info.plist")) as? [String: Any])
        let keys = info.keys.filter { $0.hasSuffix("UsageDescription") }
        XCTAssertFalse(keys.isEmpty)
        for language in languages {
            let url = resources.appendingPathComponent("\(language).lproj/InfoPlist.strings")
            let translated = try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String], language)
            for key in keys {
                XCTAssertNotNil(translated[key], "\(language): \(key)")
                XCTAssertNotEqual(translated[key], info[key] as? String, "\(language): \(key)")
            }
        }
    }

    // Words that were mixed with the one each language uses for the separate bar,
    // expanding and collapsing, or (Ukrainian) a keyboard shortcut.
    func testEachLanguageUsesOneWordForTheSameThing() throws {
        let replaced = ["de": "eigene[rn]? Leiste|Ausblenden versteckt", "fr": "barre distincte|[Rr]epli|dépli",
                        "hr": "zasebn|[Ss]ažm|[Ss]kuplj|proširen|[Ss]krij ", "it": "[Cc]omprim|compress|è espanso",
                        "uk": "сполучення клавіш", "zh-Hans": "收起|单独的栏|独立隐藏图标条",
                        "zh-Hant": "獨立列|獨立隱藏圖像列", "ja": "別のバー|別表示の非表示アイコンバー"]
        for (language, words) in replaced {
            for (key, value) in try strings(language) {
                XCTAssertNil(value.range(of: words, options: .regularExpression), "\(language): \(key)")
            }
        }
    }

    // Commas aren't the same everywhere.
    func testAShortenedListUsesTheLanguagesOwnComma() throws {
        for (language, list) in ["en": "%@, %@ and %d more", "ja": "%@、%@、ほか%d個", "zh-Hans": "%@、%@及另外%d个",
                                 "zh-Hant": "%@、%@及其他%d個", "ar": "%@، %@ و%d غيرها"] {
            XCTAssertEqual(try strings(language)["%@, %@ and %d more"], list, language)
        }
    }

    // A literal looked up with `.localized` that isn't in the English table
    // shows its key to every user, and the check above can't see it.
    func testEveryLocalizedLiteralIsInTheEnglishStrings() throws {
        let english = try strings("en")
        // `settingsToggle` and `shortcutRow` localize the text they're given.
        let literal = try NSRegularExpression(pattern: #""((?:[^"\\]|\\.)*)"\.localized|(?:settingsToggle\(|shortcutRow\(\.\w+, )"((?:[^"\\]|\\.)*)""#)
        var missing: [String] = []
        let files = FileManager.default.enumerator(at: resources, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        XCTAssertFalse(files.isEmpty)
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            for match in literal.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
                let group = match.range(at: 1).location == NSNotFound ? 2 : 1
                let key = (source as NSString).substring(with: match.range(at: group))
                    .replacingOccurrences(of: "\\\"", with: "\"")
                if english[key] == nil {
                    missing.append("\(file.lastPathComponent): \(key)")
                }
            }
        }
        XCTAssertEqual(missing, [], "add these to en.lproj/Localizable.strings and the other languages")
    }
}
