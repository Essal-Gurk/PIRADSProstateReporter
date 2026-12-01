import Foundation

enum ReporterLanguage: String, CaseIterable, Identifiable {
    case de, en, es, fr, pt, zh = "zh-Hans", ar, it, ja, tr

    static let preferenceKey = "ProstateMRIReporter.uiLanguage"
    var id: String { rawValue }
    var locale: Locale { Locale(identifier: rawValue) }

    var name: String {
        switch self {
        case .de: "Deutsch"
        case .en: "English"
        case .es: "Español"
        case .fr: "Français"
        case .pt: "Português"
        case .zh: "简体中文"
        case .ar: "العربية"
        case .it: "Italiano"
        case .ja: "日本語"
        case .tr: "Türkçe"
        }
    }

    private static let catalog: [String: [String: String]] = {
        #if REPORTER_TESTS
        let url: URL? = URL(fileURLWithPath: "Resources/ReporterTranslations.json")
        #else
        let url = Bundle(for: ProstateMRIReporter.self).url(forResource: "ReporterTranslations", withExtension: "json")
        #endif
        guard let url, let data = try? Data(contentsOf: url),
              let entries = try? JSONDecoder().decode([String: [String: String]].self, from: data)
        else { return [:] }
        return entries
    }()

    func location(_ lesion: Lesion) -> String {
        if lesion.location.isEmpty { return text("nicht angegeben") }
        if lesion.localizationSource == .text { return lesion.location }
        return [lesion.sector.isEmpty ? (lesion.zone?.abbreviation ?? "") : lesion.sector,
                lesion.level.map { text($0.locationWord) } ?? "",
                lesion.side.map { text($0.rawValue) } ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
    }

    func extent(_ lesion: Lesion) -> String {
        let sectors = lesion.allAffectedSectors.map { "\($0.code) \(text($0.level.locationWord)) \(text($0.side.rawValue))" }
        return sectors.isEmpty ? "–" : sectors.joined(separator: " · ")
    }

    /// Resolve persisted German model diagnostics at display time.
    func message(_ source: String) -> String {
        if self == .de { return source }
        if source.hasPrefix("Widersprüchliche ") { return text("Lokalisation widersprüchlich. Bitte Angaben prüfen.") }
        if source.hasPrefix("Läsion umfasst ") || source.hasPrefix("Läsion übergreift ") {
            return text("Läsion umfasst mehrere Sektoren oder Höhen. Bitte führenden Sektor prüfen.")
        }
        if source.hasPrefix("Lokalisation "), let start = source.range(of: ": "),
           let end = source.range(of: " fehlt", range: start.upperBound..<source.endIndex) {
            let fields = source[start.upperBound..<end.lowerBound].components(separatedBy: ", ").map {
                text($0 == "Patientenseite" ? "Seite" : ($0.hasPrefix("Ebene") ? "Ebene" : $0))
            }
            return text("Lokalisation unvollständig: {0}. Kartenmarkierung erst bei eindeutiger Zuordnung.", [fields.joined(separator: ", ")])
        }
        for sequence in ["DWI", "T2"] {
            if source.hasPrefix("Definite EPE angegeben: \(sequence)") {
                return text("Definite EPE angegeben: {0}-Score und Morphologie auf Score 5 prüfen.", [sequence])
            }
            if source.hasPrefix("≥15 mm bei \(sequence)") {
                return text("≥15 mm bei {0}-Score 4: Score-5-Kriterien prüfen.", [sequence])
            }
        }
        let discrepancy = "Wert sollte nach den eingegebenen Sequenzscores PI-RADS "
        if source.hasPrefix(discrepancy), let score = source.dropFirst(discrepancy.count).first {
            return text("Wert sollte nach den eingegebenen Sequenzscores PI-RADS {0} entsprechen. Bitte Sequenzscores, Größe und Morphologie prüfen.", [String(score)])
        }
        return text(source)
    }

    func text(_ key: String, _ arguments: [String] = []) -> String {
        let template = Self.catalog[rawValue]?[key] ?? key
        // Split the template before inserting values so user data is never
        // interpreted as a placeholder.
        guard !arguments.isEmpty else { return template }
        return template.split(separator: "{", omittingEmptySubsequences: false)
            .enumerated().map { offset, part in
                guard offset > 0 else { return String(part) }
                guard let end = part.firstIndex(of: "}"),
                      let index = Int(part[..<end]), arguments.indices.contains(index)
                else { return "{" + part }
                return arguments[index] + part[part.index(after: end)...]
            }.joined()
    }
}
