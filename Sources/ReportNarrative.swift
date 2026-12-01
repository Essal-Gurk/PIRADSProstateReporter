import Foundation

enum ReportNarrative {
    static func render(project: ReporterProject, language: ReporterLanguage, volume: Double?,
                       estimate: Double?, density: Double?, volumeWarning: String?) -> String {
        func t(_ key: String, _ arguments: String...) -> String { language.text(key, arguments) }
        func value(_ label: String, _ text: String) -> String { "\(t(label)): \(text)" }
        func display(_ input: String, unit: String = "") -> String {
            input.isEmpty ? t("nicht angegeben") : input + unit
        }
        func measured(_ number: Double, digits: Int) -> String {
            number.formatted(.number.precision(.fractionLength(digits)).locale(language.locale))
        }
        var lines = [t("PROSTATA-MRT – ENTWURF (PI-RADS v2.1)")]
        let method = t(project.manualVolume ? "Manuell" : "Ellipsoidformel")
        let volumeText = volume.map { measured($0, digits: 1) + " ml" } ?? t("nicht angegeben")
        lines.append("PSA: \(display(project.psa, unit: " ng/ml")) · \(value("Prostatavolumen", volumeText)) (\(method))")
        let dimensions = ["AP \(display(project.apDiameter, unit: " mm"))",
                          "\(t("transversal")) \(display(project.transverseDiameter, unit: " mm"))",
                          "\(t("Kraniokaudal")) \(display(project.craniocaudalDiameter, unit: " mm"))"]
        lines.append(value("Prostatamaße", dimensions.joined(separator: " · ")))
        if let estimate { lines.append(value("Ellipsoid-Schätzwert", measured(estimate, digits: 1) + " ml")) }
        if let volumeWarning { lines.append(value("Plausibilitätswarnung", volumeWarning)) }
        lines.append(value("PSA-Dichte", density.map { measured($0, digits: 3) + " ng/ml/cm³" } ?? t("nicht berechenbar")))
        if let prior = project.priorStudy {
            let date = prior.studyDate.map { $0.formatted(.dateTime.year().month().day().locale(language.locale)) }
            lines.append(value("Voruntersuchung", date ?? t("Datum unbekannt")) + " · " +
                value("Befundvergleich", t(project.priorComparisonEnabled == true ? "aktiviert" : "nicht aktiviert")))
        }
        for (index, lesion) in project.lesions.enumerated() {
            lines.append("")
            lines.append("\(t("Läsion")) \(index + 1) · \(value("Lokalisation", language.location(lesion)))")
            var anatomy = [value("Zone", lesion.zone?.abbreviation ?? "–"), value("Sektor", display(lesion.sector))]
            if let criteria = lesion.effectivePIRADSCriteriaZone, criteria != lesion.zone {
                anatomy.append(value("Angewandte PI-RADS-Kriterien", criteria.abbreviation))
            }
            if !lesion.allAffectedSectors.isEmpty { anatomy.append(value("Ausdehnung", language.extent(lesion))) }
            lines.append(anatomy.joined(separator: " · "))
            let mode = t(lesion.manualPIRADS ? "Manuell" : "berechnet")
            let score = lesion.pirads.map(String.init) ?? t("nicht bestimmt")
            let dce = lesion.dce.map { t($0.rawValue) } ?? "–"
            lines.append([value("Größe", display(lesion.diameter, unit: " mm")),
                          "T2 \(lesion.t2Score.map(String.init) ?? "–")", "DWI \(lesion.dwiScore.map(String.init) ?? "–")",
                          "DCE \(dce)", "PI-RADS \(score) (\(mode))"].joined(separator: " · "))
            let count = lesion.allLevelExtents.filter(\.hasContour).count
            lines.append(count == 0 ? t("keine Freihandkontur") : t("Freihandkontur auf {0} Höhe(n) lokal gespeichert", String(count)))
            if !lesion.seriesNumber.isEmpty || !lesion.imageNumber.isEmpty {
                lines.append(value("Serie", display(lesion.seriesNumber)) + " · " + value("Bild", display(lesion.imageNumber)))
            }
            for link in lesion.allViewerROILinks {
                let orientation = link.orientation.map { t($0.displayName) } ?? "–"
                lines.append("ROI · \(link.sequence?.rawValue ?? "–") \(orientation) · \(link.roiName) · "
                    + value("Serie", link.seriesNumber.map(String.init) ?? "–") + " · " + value("Bild", link.instanceNumber.map(String.init) ?? "–"))
            }
            if let name = lesion.linkedROIName { lines.append(value("v0.6 ohne Sequenzzuordnung", name)) }
            if !lesion.hasViewerROI { lines.append(t("Noch keine sequenzspezifische ROI verknüpft.")) }
            if project.priorComparisonEnabled == true, let prior = lesion.priorReference {
                lines.append("\(t("Vorläsion")) \(prior.sourceLesionNumber) · \(value("Größe", display(prior.diameter, unit: " mm"))) · PI-RADS \(prior.pirads.map(String.init) ?? "–")")
                lines.append("\(t("Aktuell")) · \(value("Größe", display(lesion.diameter, unit: " mm"))) · PI-RADS \(score) · \(t((lesion.priorStatus ?? .pending).rawValue))")
            }
            if let discrepancy = lesion.discrepancyMessage {
                lines.append(value("Plausibilitätswarnung", language.message(discrepancy)))
            }
            for warning in lesion.warnings { lines.append(value("Prüfhinweis", language.message(warning))) }
        }
        lines.append("")
        lines.append(t("Hinweis zum Befundentwurf"))
        lines.append(t("Die Sektorkarte dient der schematischen Dokumentation. Verknüpfte ROIs sind separate Bildreferenzen. Die PI-RADS-Berechnung verwendet die eingegebenen Sequenzscores. Forschungs- und Testversion ohne klinische Befundfreigabe."))
        return lines.joined(separator: "\n")
    }
}
