import SwiftUI

struct PriorStudyOffer: Identifiable {
    let study: ViewerStudyInfo
    let sourceProject: ReporterProject
    let snapshot: PriorStudySnapshot
    var id: String { study.studyInstanceUID }
}

struct PriorStudyImportDecision {
    let selectedLesionIDs: Set<UUID>
    let importLesions: Bool
    let enableComparison: Bool
}

struct PriorStudyImportSheet: View {
    @AppStorage(ReporterLanguage.preferenceKey) private var uiLanguage = ReporterLanguage.de

    private func tr(_ key: String, _ arguments: String...) -> String {
        uiLanguage.text(key, arguments)
    }
    let offer: PriorStudyOffer
    let availableLesionSlots: Int
    let onApply: (PriorStudyImportDecision) -> Void
    let onDecline: () -> Void
    let onCancel: () -> Void

    @State private var importLesions: Bool
    @State private var enableComparison = true
    @State private var selectedLesionIDs: Set<UUID>

    init(
        offer: PriorStudyOffer,
        availableLesionSlots: Int,
        onApply: @escaping (PriorStudyImportDecision) -> Void,
        onDecline: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.offer = offer
        self.availableLesionSlots = availableLesionSlots
        self.onApply = onApply
        self.onDecline = onDecline
        self.onCancel = onCancel
        let defaultIDs = offer.snapshot.lesions.prefix(max(0, availableLesionSlots)).map(\.sourceLesionID)
        _selectedLesionIDs = State(initialValue: Set(defaultIDs))
        _importLesions = State(initialValue: availableLesionSlots > 0 && !defaultIDs.isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Label(tr("Reporter-Voruntersuchung gefunden"), systemImage: "clock.arrow.circlepath")
                        .font(.title2.bold())
                    Text(studyTitle)
                        .font(.headline)
                    Text(tr("Gespeicherte Vorauswertung mit {0} Läsion(en).", String(offer.snapshot.lesions.count)))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(tr("Schließen"), action: onCancel)
            }

            GroupBox(tr("Gewünschte Übernahme")) {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(tr("Läsionen in die aktuelle Tabelle übernehmen"), isOn: $importLesions)
                        .disabled(availableLesionSlots == 0)
                    Toggle(tr("Befundvergleich mit dieser Voruntersuchung aktivieren"), isOn: $enableComparison)
                    Text(tr("Lokalisation und Sektoren können übernommen werden. Größe, T2, DWI, DCE, PI-RADS, aktuelle Konturen und Viewer-ROIs werden nicht in die aktuellen Felder kopiert."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 4)
            }

            if availableLesionSlots == 0 {
                Label(tr("Die aktuelle Tabelle enthält bereits vier Läsionen. Ein Vergleich ohne Import ist weiterhin möglich."), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }

            GroupBox(tr("Vorläsionen auswählen")) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(offer.snapshot.lesions) { lesion in
                            Toggle(isOn: selectionBinding(for: lesion.sourceLesionID)) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Vorläsion \(lesion.sourceLesionNumber) · \(lesion.compactSummary)")
                                        .font(.body.bold())
                                    Text(sequenceSummary(lesion))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .disabled(!importLesions || (!selectedLesionIDs.contains(lesion.sourceLesionID) && selectedLesionIDs.count >= availableLesionSlots))
                            Divider()
                        }
                    }
                    .padding(.vertical, 4)
                }
                .frame(minHeight: 180, maxHeight: 310)
            }

            HStack {
                Button(tr("Nicht übernehmen"), role: .destructive, action: onDecline)
                Spacer()
                Button(tr("Abbrechen"), action: onCancel)
                Button(tr("Auswahl anwenden")) {
                    onApply(PriorStudyImportDecision(
                        selectedLesionIDs: selectedLesionIDs,
                        importLesions: importLesions,
                        enableComparison: enableComparison
                    ))
                }
                .buttonStyle(.borderedProminent)
                .disabled(!enableComparison && (!importLesions || selectedLesionIDs.isEmpty))
            }
        }
        .padding(22)
        .frame(minWidth: 760, minHeight: 560)
    }

    private var studyTitle: String {
        let date = offer.study.studyDate.map { Self.dateFormatter.string(from: $0) } ?? "Datum unbekannt"
        let description = offer.study.studyDescription?.trimmingCharacters(in: .whitespacesAndNewlines)
        return [date, description].compactMap { value in
            guard let value, !value.isEmpty else { return nil }
            return value
        }.joined(separator: " · ")
    }

    private func selectionBinding(for id: UUID) -> Binding<Bool> {
        Binding(
            get: { selectedLesionIDs.contains(id) },
            set: { selected in
                if selected { selectedLesionIDs.insert(id) }
                else { selectedLesionIDs.remove(id) }
            }
        )
    }

    private func sequenceSummary(_ lesion: PriorLesionReference) -> String {
        "T2 \(lesion.t2Score.map(String.init) ?? "–") · DWI \(lesion.dwiScore.map(String.init) ?? "–") · DCE \(lesion.dce?.rawValue ?? "–") · nur als Vorwert"
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()
}

struct PriorStudiesSection: View {
    @AppStorage(ReporterLanguage.preferenceKey) private var uiLanguage = ReporterLanguage.de

    private func tr(_ key: String, _ arguments: String...) -> String {
        uiLanguage.text(key, arguments)
    }
    let currentStudy: ViewerStudyInfo?
    let priorStudies: [ViewerStudyInfo]
    let linkedPriorStudy: PriorStudySnapshot?
    let comparisonEnabled: Bool
    let lookupMessage: String?
    let onReview: (ViewerStudyInfo) -> Void
    let onRefresh: () -> Void

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                if let linkedPriorStudy {
                    Label(tr("Voruntersuchung verknüpft: {0}", dateText(linkedPriorStudy.studyDate)), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("\(linkedPriorStudy.lesions.count) dokumentierte Vorläsion(en) · Befundvergleich \(comparisonEnabled ? "aktiv" : "nicht aktiviert")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if comparisonEnabled {
                        DisclosureGroup("Historische Läsionswerte anzeigen") {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(linkedPriorStudy.lesions) { lesion in
                                    Text("Vorläsion \(lesion.sourceLesionNumber): \(lesion.compactSummary)")
                                        .font(.caption)
                                }
                            }
                            .padding(.top, 5)
                        }
                    }
                }

                let reporterStudies = priorStudies.filter(\.hasReporterProject)
                if reporterStudies.isEmpty {
                    Text(tr(lookupMessage ?? "Keine passende Voruntersuchung verfügbar."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(reporterStudies) { study in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(dateText(study.studyDate)) · \(study.studyDescription ?? "Voruntersuchung")")
                                Text(study.hasDatabaseReport ? "Reporter-Projekt und Vorbefund vorhanden" : "Reporter-Projekt vorhanden")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(tr("Auswahl öffnen")) { onReview(study) }
                        }
                    }
                }

                let externalReports = priorStudies.filter { !$0.hasReporterProject && $0.hasDatabaseReport }
                if !externalReports.isEmpty {
                    Label(tr("Weitere Vorbefunde gefunden: {0}.", String(externalReports.count)), systemImage: "doc.text.magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 6)
        } label: {
            HStack {
                Label(tr("Voraufnahmen"), systemImage: "clock.arrow.circlepath")
                    .font(.headline)
                Spacer()
                if let currentStudy {
                    Text("aktuelle Studie: \(dateText(currentStudy.studyDate))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button(tr("Neu prüfen"), action: onRefresh)
                    .controlSize(.small)
            }
        }
    }

    private func dateText(_ date: Date?) -> String {
        date.map { Self.dateFormatter.string(from: $0) } ?? "Datum unbekannt"
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()
}
