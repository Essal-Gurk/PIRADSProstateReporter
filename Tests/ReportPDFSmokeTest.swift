import AppKit
import PDFKit

// Bundle anchor for a standalone test, independent of the IsiX runtime.
final class ProstateMRIReporter: NSObject {}

@main
enum ReportPDFSmokeTest {
    @MainActor static func main() throws {
        try checkLanguages()
        var first = Lesion()
        first.updateLocation("TZa mittig links")
        first.diameter = "11"
        first.manualPIRADS = true
        first.manualScore = 4
        first.t2Score = 4
        first.dwiScore = 3
        first.dce = .negative
        first.upsertViewerROILink(ViewerROILink(
            roiID: "test-1", roiName: "Test ROI T2", viewerID: "test",
            seriesInstanceUID: "test.1", sopInstanceUID: "test.2", slice: 4, phase: 0,
            seriesNumber: 6, instanceNumber: 12, sequence: .t2, orientation: .transverse
        ))
        var second = Lesion()
        second.updateLocation("PZpl basal rechts")
        second.upsertViewerROILink(ViewerROILink(
            roiID: "test-2", roiName: "Test ROI ADC", viewerID: "test",
            seriesInstanceUID: "test.3", sopInstanceUID: "test.4", slice: 4, phase: 0,
            seriesNumber: 9, instanceNumber: 12, sequence: .adc, orientation: .transverse
        ))
        let gray = Data((0..<80 * 80).map { UInt8(($0 % 80) * 3) })
        let pixels = CGImage(width: 80, height: 80, bitsPerComponent: 8, bitsPerPixel: 8,
            bytesPerRow: 80, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [],
            provider: CGDataProvider(data: gray as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        let picture = ReportROIImage(pixels: pixels,
            outline: [CGPoint(x: 0.3, y: 0.25), CGPoint(x: 0.7, y: 0.25), CGPoint(x: 0.65, y: 0.7), CGPoint(x: 0.35, y: 0.6)],
            closed: true, displayAspect: 1)
        let lesions = [first, second]
        let mapURL = URL(fileURLWithPath: ".build/no-external-artwork.svg")
        let map = SectorReferenceAsset.image(for: .de, markings: lesions, referenceURL: mapURL)
        precondition(map != nil)
        let body = "PROSTATA-MRT – ENTWURF\nSynthetischer Befund für den Exporttest. Keine Patientendaten.\n"
            + (1...24).map { "Testabsatz \($0): Beispieltext mit Lokalisation und Größe." }.joined(separator: "\n")
        let pdf = try ReportPDF.render(body: body, lesions: lesions, options: .init(), language: .de,
            map: map, roiImage: { $0.roiID == "test-1" ? picture : nil })
        let document = PDFDocument(data: pdf)!
        let text = document.string ?? ""
        precondition(document.pageCount >= 2 && document.pageCount <= 4)
        for expected in ["Testabsatz 24", "Sektorkarte", "Läsionstabelle", "Bildanhang", "Test ROI ADC", "ROI-Bild nicht verfügbar"] {
            precondition(text.contains(expected), "Missing content: \(expected)")
        }
        try pdf.write(to: URL(fileURLWithPath: ".build/report-smoke-test.pdf"))

        first.keyImage = LesionKeyImage(studyUID: "study.1", seriesUID: "series.1", sopUID: "image.1",
            slice: 4, phase: 0, seriesLabel: "Test montage", instanceNumber: 12)
        let preferences = ReportPDFOptions(map: false, lesions: false, annex: true)
        let montagePDF = try ReportPDF.render(body: body, lesions: [first], options: preferences, language: .de,
            map: nil, roiImage: { _ in fatalError("A usable key image replaces the ROI images") },
            keyImage: { $0.sopUID == "image.1" ? picture : nil })
        let montageText = PDFDocument(data: montagePDF)?.string ?? ""
        precondition(montageText.contains("Test montage") && !montageText.contains("Test ROI T2"))
        let fallbackPDF = try ReportPDF.render(body: body, lesions: [first], options: preferences, language: .de,
            map: nil, roiImage: { _ in picture })
        let fallbackText = PDFDocument(data: fallbackPDF)?.string ?? ""
        precondition(fallbackText.contains("Keyimage nicht verfügbar") && fallbackText.contains("Test ROI T2"))
        let restored = try JSONDecoder().decode(Lesion.self, from: JSONEncoder().encode(first))
        precondition(restored.keyImage == first.keyImage)

        let long = (1...200).map { "Zeile \($0) mit mehrseitigem Befundtext." }.joined(separator: "\n")
        let plain = try ReportPDF.render(body: long, lesions: lesions,
            options: .init(map: false, lesions: false, annex: false), language: .de, map: nil,
            roiImage: { _ in fatalError("Disabled annex must not access the viewer") })
        let plainDocument = PDFDocument(data: plain)!
        precondition(plainDocument.pageCount > 2 && plainDocument.string?.contains("Zeile 200") == true)
        precondition(plainDocument.string?.contains("Bildanhang") == false)
        print("PDF export, pagination, attachments and reference fallback passed.")
    }

    @MainActor private static func checkLanguages() throws {
        let catalog = try JSONDecoder().decode([String: [String: String]].self,
            from: Data(contentsOf: URL(fileURLWithPath: "Resources/ReporterTranslations.json")))
        let keys = Set(catalog["en"]?.keys.map { $0 } ?? [])
        precondition(keys.count > 190)
        var empty = ReporterProject()
        var incomplete = Lesion()
        incomplete.updateLocation("TZa")
        incomplete.manualPIRADS = true
        var conflicting = Lesion()
        conflicting.updateLocation("PZa oder TZa")
        var peripheral = Lesion()
        peripheral.updateLocation("PZpl mittig rechts")
        peripheral.dwiScore = 4
        peripheral.t2Score = 3
        peripheral.epe = true
        peripheral.diameter = "16"
        peripheral.manualPIRADS = true
        peripheral.manualScore = 3
        var transitional = peripheral
        transitional.updateLocation("TZa mittig links")
        transitional.t2Score = 4
        var missingContrast = peripheral
        missingContrast.dwiScore = 3
        var stroma = Lesion()
        stroma.setSector("AS")
        let fixtures = [empty.lesions[0], incomplete, conflicting, peripheral, transitional, missingContrast, stroma]
        let dialogKeys = [
            "Prüfhinweise vor dem PDF-Export", "Prüfhinweise vor dem Kopieren",
            "PDF konnte nicht gespeichert werden.", "Kein gültiges Prostatavolumen angegeben.",
            "Aktuellen lokalen Fall zurücksetzen?",
            "Dies löscht die lokal gespeicherten Eingaben, Konturen und ROI-Verknüpfungen des aktuell geöffneten Falls. ROIs im IsiX-Viewer werden nicht gelöscht.",
            "Ist das Läsion {0} oder eine neue Läsion?", "Ändert die Kontur auf {0}. Andere Höhen und Tabellenwerte bleiben erhalten.",
            "Vorhandene ROI-Verknüpfung ersetzen?", "Die vorhandene ROI-Verknüpfung wird ersetzt. Die ROI im Viewer bleibt erhalten.",
            "Kein verbundener IsiX-Viewer verfügbar.", "Die ausgewählte ROI ist auf der aktuellen Schicht nicht mehr verfügbar.",
            "Die gespeicherte Serie konnte in der lokalen IsiX-Datenbank nicht geöffnet werden.",
            "IsiX-Vorgang fehlgeschlagen.", "Diese ROI ist bereits Läsion {0} zugeordnet.",
            "Voraufnahmensuche nicht möglich.", "Reporter-Voruntersuchung gefunden",
            "Für die korrekten PI-RADS-Kriterien muss zuerst PZ oder TZ gewählt werden.",
            "Unbekannte Platzhalter", "Fehlende Datenfelder", "Alle verwendeten Platzhalter sind befüllt.",
            "DOCX-Vorlage konnte nicht gelesen werden.", "Datei konnte nicht gespeichert werden.",
            "Vorlagenordner nicht verfügbar.", "PDF wurde mit der IsiX-Studie verknüpft.",
            "PDF gespeichert. Verknüpfung nicht möglich: Studie gewechselt, gesperrt oder vorhandener Befund.",
            "Kein eindeutig zuordenbares DICOM-Bild der aktuellen Studie verfügbar.", "Keyimage nicht verfügbar",
            "Speichert den Befund im gewählten Word-Layout.", "Speichert den Befund als UTF-8-Klartextdatei."
        ]
        for language in ReporterLanguage.allCases {
            if language != .de {
                let entries = catalog[language.rawValue] ?? [:]
                precondition(Set(entries.keys) == keys, "Missing catalog keys: \(language.rawValue)")
                for key in dialogKeys {
                    precondition(entries[key] != nil && language.text(key) != key, "Untranslated dialog: \(language.rawValue), \(key)")
                }
                for (key, translation) in entries {
                    precondition(!translation.isEmpty)
                    func placeholders(_ text: String) -> [String] {
                        text.matches(of: #/\{\d+\}/#).map { String($0.output) }.sorted()
                    }
                    precondition(placeholders(key) == placeholders(translation), "Invalid placeholders: \(language.rawValue), \(key)")
                    precondition(language.text(key) == translation, "Test must load the actual catalog.")
                }
            }
            for lesion in fixtures {
                empty.lesions = [lesion]
                let body = ReportNarrative.render(project: empty, language: language, volume: nil,
                    estimate: nil, density: nil, volumeWarning: nil)
                precondition(body.hasPrefix(language.text("PROSTATA-MRT – ENTWURF (PI-RADS v2.1)")))
                for warning in lesion.warnings {
                    let message = language.message(warning)
                    precondition(body.contains(message))
                    if language != .de { precondition(message != warning, "Untranslated: \(language.rawValue), \(warning)") }
                }
                if let discrepancy = lesion.discrepancyMessage {
                    let message = language.message(discrepancy)
                    precondition(body.contains(message))
                    if language != .de { precondition(message != discrepancy) }
                }
                let rendered = try ReportPDF.render(body: body, lesions: empty.lesions,
                    options: .init(map: false, lesions: false, annex: false), language: language, map: nil, roiImage: { _ in nil })
                precondition(PDFDocument(data: rendered)?.pageCount == 1)
            }
        }
        print("Ten languages verified for the draft, diagnostic strings, catalog coverage, and PDF rendering.")
    }
}
