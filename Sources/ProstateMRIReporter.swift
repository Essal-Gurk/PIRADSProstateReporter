import AppKit
import SwiftUI
import IsiXPluginKit
import UniformTypeIdentifiers

@MainActor
public final class ProstateMRIReporter: IsiXPlugin {
    private var window: NSWindow?
    private var observation: IsiXObservation?
    private var viewerBridge: ViewerBridge?
    public init() {}

    public func activate(with context: IsiXPluginContext) throws {
        let bridge = ViewerBridge(context: context)
        viewerBridge = bridge
        try context.register(
            IsiXCommand(id: "open-prostate-reporter", title: "Prostate MRI Reporter (v0.85.2)", placement: .report, requirement: .viewer)
        ) { [weak self] invocation in
            guard let viewer = invocation.viewer else { return }
            bridge.connect(viewer)
            self?.showWindow(viewerBridge: bridge)
        }
        observation = try context.observe([.sliceChanged, .roiChanged, .viewerWillClose]) { event in
            bridge.handle(event)
        }
    }

    public func deactivate() {
        observation?.invalidate()
        observation = nil
        window?.close()
        window = nil
        viewerBridge = nil
    }

    private func showWindow(viewerBridge: ViewerBridge) {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let controller = NSHostingController(rootView: ReporterView(viewerBridge: viewerBridge) { [weak self] enabled in
            self?.window?.level = enabled ? .floating : .normal
        })
        let newWindow = NSWindow(contentViewController: controller)
        newWindow.level = UserDefaults.standard.bool(forKey: Self.keepOnTopKey) ? .floating : .normal
        newWindow.title = "Prostate MRI Reporter · v0.85.2"
        newWindow.setContentSize(NSSize(width: 1480, height: 960))
        newWindow.minSize = NSSize(width: 1080, height: 720)
        newWindow.center()
        newWindow.isReleasedWhenClosed = false
        window = newWindow
        newWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    fileprivate static let keepOnTopKey = "ProstateMRIReporter.keepOnTop"
}

private struct PendingContour {
    let lesionID: UUID
    let points: [NormalizedPoint]
    let level: GlandLevel
    let hits: [SectorReference]
}

private struct ReporterView: View {
    @AppStorage(ReporterLanguage.preferenceKey) private var uiLanguage = ReporterLanguage.de

    private func tr(_ key: String, _ arguments: String...) -> String {
        uiLanguage.text(key, arguments)
    }
    private static let roiSectionID = "roi-link-section"
    private let viewerBridge: ViewerBridge
    private let setKeepOnTop: (Bool) -> Void
    @AppStorage(ProstateMRIReporter.keepOnTopKey) private var keepOnTop = false
    @State private var project: ReporterProject
    @AppStorage("ProstateMRIReporter.v0.75.clinicalExpanded") private var isClinicalExpanded = false
    @AppStorage("ProstateMRIReporter.v0.5.2.mapExpanded") private var isMapExpanded = false
    @AppStorage("ProstateMRIReporter.v0.61.roiExpanded") private var isROIExpanded = false
    @AppStorage("ProstateMRIReporter.v0.75.reportExpanded") private var isReportExpanded = false
    @State private var showCopyWarning = false
    @State private var showPDFWarning = false
    @State private var showPDFError = false
    @State private var attachPDFToStudy = false
    @State private var exportMessage = ""
    @State private var showExportMessage = false
    @State private var pendingDOCX: Data?
    @State private var pdfOptions = ReportPDFOptions()
    @State private var showResetConfirmation = false
    @State private var showContourDecision = false
    @State private var pendingContour: PendingContour?
    @State private var copyStatus = ""
    @State private var hoveredLesionID: UUID?
    @State private var priorStudyOffer: PriorStudyOffer?
    @State private var didOfferPriorForStudyUID: String?

    init(viewerBridge: ViewerBridge, setKeepOnTop: @escaping (Bool) -> Void) {
        self.viewerBridge = viewerBridge
        self.setKeepOnTop = setKeepOnTop
        _project = State(initialValue: CaseProjectStore.load(studyInstanceUID: viewerBridge.studyInstanceUID))
    }

    private var selectedIndex: Int? {
        guard let id = project.selectedLesionID else { return nil }
        return project.lesions.firstIndex(where: { $0.id == id })
    }

    private var calculatedVolume: Double? {
        guard let ap = parseNumber(project.apDiameter),
              let transverse = parseNumber(project.transverseDiameter),
              let craniocaudal = parseNumber(project.craniocaudalDiameter),
              ap > 0, transverse > 0, craniocaudal > 0 else { return nil }
        return ap * transverse * craniocaudal * .pi / 6000.0
    }

    private var effectiveVolume: Double? {
        if project.manualVolume {
            guard let value = parseNumber(project.manualVolumeText), value > 0 else { return nil }
            return value
        }
        return calculatedVolume
    }

    private var volumeDifference: Double? {
        guard project.manualVolume,
              let entered = parseNumber(project.manualVolumeText), entered > 0,
              let estimate = calculatedVolume else { return nil }
        return entered - estimate
    }

    private var volumeDiscrepancy: Bool {
        guard let difference = volumeDifference else { return false }
        return abs(difference) >= 0.1
    }

    private var volumeDifferenceMessage: String? {
        guard let difference = volumeDifference, let estimate = calculatedVolume else { return nil }
        let percentage = difference / estimate * 100.0
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(1)).locale(uiLanguage.locale)
        return tr("Manuelles Volumen weicht um {0} ml ({1} %) ab.",
                  difference.formatted(format), percentage.formatted(format))
    }

    private var density: Double? {
        guard let psa = parseNumber(project.psa), let volume = effectiveVolume, psa >= 0, volume > 0 else { return nil }
        return psa / volume
    }

    private var clinicalWarnings: [String] {
        var messages: [String] = []
        if effectiveVolume == nil { messages.append(tr("Kein gültiges Prostatavolumen angegeben.")) }
        if volumeDiscrepancy, let difference = volumeDifferenceMessage { messages.append("\(tr("Prostatavolumen")): \(difference)") }
        for (index, lesion) in project.lesions.enumerated() {
            let prefix = "\(tr("Läsion")) \(index + 1): "
            if let discrepancy = lesion.discrepancyMessage { messages.append(prefix + uiLanguage.message(discrepancy)) }
            for warning in lesion.warnings { messages.append(prefix + uiLanguage.message(warning)) }
            if lesion.priorReference != nil && (lesion.priorStatus == nil || lesion.priorStatus == .pending) {
                messages.append(prefix + tr("Aus Voruntersuchung übernommen; aktuelle Zuordnung und Neubewertung noch nicht bestätigt."))
            }
        }
        return messages
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        ClinicalSection(
                            isExpanded: $isClinicalExpanded,
                            psa: $project.psa,
                            manualVolumeText: $project.manualVolumeText,
                            apDiameter: $project.apDiameter,
                            transverseDiameter: $project.transverseDiameter,
                            craniocaudalDiameter: $project.craniocaudalDiameter,
                            manualVolume: $project.manualVolume,
                            calculatedVolume: calculatedVolume,
                            effectiveVolume: effectiveVolume,
                            density: density,
                            volumeDiscrepancy: volumeDiscrepancy,
                            volumeDifferenceMessage: volumeDifferenceMessage
                        )

                        PriorStudiesSection(
                            currentStudy: viewerBridge.currentStudyInfo,
                            priorStudies: viewerBridge.priorStudies,
                            linkedPriorStudy: project.priorStudy,
                            comparisonEnabled: project.priorComparisonEnabled == true,
                            lookupMessage: viewerBridge.priorLookupMessage,
                            onReview: offerPriorStudy,
                            onRefresh: refreshPriorStudies
                        )

                        LesionTableSection(
                            lesions: $project.lesions,
                            selectedLesionID: $project.selectedLesionID,
                            hoveredLesionID: $hoveredLesionID,
                            openMap: { isMapExpanded = true },
                            openROI: { lesionID in
                                project.selectedLesionID = lesionID
                                isROIExpanded = true
                                DispatchQueue.main.async {
                                    withAnimation {
                                        proxy.scrollTo(Self.roiSectionID, anchor: .top)
                                    }
                                }
                            }
                        )

                        ViewerIntegrationSection(
                            bridge: viewerBridge,
                            project: $project,
                            isExpanded: $isROIExpanded
                        )
                        .id(Self.roiSectionID)

                        GroupBox {
                            DisclosureGroup(isExpanded: $isMapExpanded) {
                                VStack(alignment: .leading, spacing: 10) {
                                    lesionSelector
                                    if let selectedIndex {
                                        SectorMapSection(
                                            lesion: $project.lesions[selectedIndex],
                                            lesions: project.lesions,
                                            selectedLevel: $project.selectedLevel,
                                            hoveredLesionID: $hoveredLesionID,
                                            activeLesionID: project.lesions[selectedIndex].id,
                                            onSelectLesion: { id in
                                                project.selectedLesionID = id
                                                if let level = project.lesions.first(where: { $0.id == id })?.level {
                                                    project.selectedLevel = level
                                                }
                                            },
                                            onContourDrawn: handleDrawnContour
                                        )
                                    }
                                }
                                .padding(.top, 8)
                            } label: {
                                HStack {
                                    Label(tr("PI-RADS-v2.1-Sektorkarte"), systemImage: "map")
                                        .font(.headline)
                                    Spacer()
                                    Text(mapSummary)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                        Divider()
                            .padding(.vertical, 8)
                            .accessibilityLabel("Trennung vor Befund und Export")

                        ReportDraftSection(
                            isExpanded: $isReportExpanded,
                            report: report,
                            options: $pdfOptions,
                            attachToStudy: $attachPDFToStudy,
                            onExportDOCX: exportDOCX,
                            onExportText: {
                                saveReportFile(Data(report.utf8), type: .plainText, name: "Prostate-MRI-Report.txt")
                            },
                            onSavePDF: {
                                if clinicalWarnings.isEmpty { savePDF() }
                                else { showPDFWarning = true }
                            }
                        )
                    }
                    .padding(.vertical, 4)
                }
            }
            footer
        }
        .padding(22)
        .frame(minWidth: 1040, minHeight: 680)
        .onChange(of: project) { _, newProject in
            CaseProjectStore.save(newProject, studyInstanceUID: viewerBridge.studyInstanceUID)
        }
        .onChange(of: viewerBridge.studyInstanceUID) { oldStudyUID, newStudyUID in
            CaseProjectStore.save(project, studyInstanceUID: oldStudyUID)
            project = CaseProjectStore.load(studyInstanceUID: newStudyUID)
            hoveredLesionID = nil
            pendingContour = nil
            pendingDOCX = nil
            showExportMessage = false
            showPDFWarning = false
            didOfferPriorForStudyUID = nil
            DispatchQueue.main.async { offerLatestPriorStudyIfNeeded() }
        }
        .onChange(of: project.lesions.map(\.id)) { _, lesionIDs in
            if let hoveredLesionID, !lesionIDs.contains(hoveredLesionID) {
                self.hoveredLesionID = nil
            }
        }
        .onChange(of: viewerBridge.priorStudies) { offerLatestPriorStudyIfNeeded() }
        .onAppear { offerLatestPriorStudyIfNeeded() }
        .sheet(item: $priorStudyOffer) { offer in
            PriorStudyImportSheet(
                offer: offer,
                availableLesionSlots: availablePriorImportSlots,
                onApply: { decision in
                    let imported = project.applyPriorStudy(
                        offer.snapshot,
                        selectedLesionIDs: decision.selectedLesionIDs,
                        importLesions: decision.importLesions,
                        enableComparison: decision.enableComparison
                    )
                    copyStatus = imported > 0
                        ? "\(imported) Vorläsion(en) übernommen · aktuelle Neubewertung erforderlich"
                        : "Voruntersuchung für den Befundvergleich verknüpft"
                    priorStudyOffer = nil
                },
                onDecline: {
                    project.declinePriorStudy(offer.study.studyInstanceUID)
                    copyStatus = "Voruntersuchung nicht übernommen"
                    priorStudyOffer = nil
                },
                onCancel: { priorStudyOffer = nil }
            )
        }
        .alert(tr("Prüfhinweise vor dem Kopieren"), isPresented: $showCopyWarning) {
            Button(tr("Abbrechen"), role: .cancel) {}
            Button(tr("Trotzdem kopieren")) { copyReport() }
        } message: {
            Text(clinicalWarnings.joined(separator: "\n"))
        }
        .alert(tr("Prüfhinweise vor dem PDF-Export"), isPresented: $showPDFWarning) {
            Button(tr("Abbrechen"), role: .cancel) {}
            Button(tr("PDF trotzdem speichern")) { savePDF() }
        } message: {
            Text(clinicalWarnings.joined(separator: "\n"))
        }
        .alert(tr("PDF konnte nicht gespeichert werden."), isPresented: $showPDFError) {
            Button("OK", role: .cancel) {}
        }
        .alert(tr("Befundexport"), isPresented: $showExportMessage) {
            if let data = pendingDOCX {
                Button(tr("DOCX speichern …")) {
                    pendingDOCX = nil
                    saveReportFile(data, type: ReportTemplateControls.docx, name: "Prostate-MRI-Report.docx")
                }
            }
            Button(pendingDOCX == nil ? "OK" : tr("Abbrechen"), role: .cancel) { pendingDOCX = nil }
        } message: { Text(exportMessage) }
        .confirmationDialog(tr("Aktuellen lokalen Fall zurücksetzen?"), isPresented: $showResetConfirmation) {
            Button(tr("Eingaben dieses Falls löschen"), role: .destructive) {
                project = ReporterProject()
                hoveredLesionID = nil
                pendingContour = nil
            }
            Button(tr("Abbrechen"), role: .cancel) {}
        } message: {
            Text(tr("Dies löscht die lokal gespeicherten Eingaben, Konturen und ROI-Verknüpfungen des aktuell geöffneten Falls. ROIs im IsiX-Viewer werden nicht gelöscht."))
        }
        .confirmationDialog(contourDecisionTitle, isPresented: $showContourDecision) {
            if let pendingContour {
                Button(existingContourActionTitle(for: pendingContour)) {
                    applyPendingContourToExisting()
                }
                Button(tr("Als neue Läsion {0} anlegen", String(describing: project.lesions.count + 1))) {
                    applyPendingContourToNewLesion()
                }
                .disabled(project.lesions.count >= 4)
            }
            Button(tr("Zeichnung verwerfen"), role: .cancel) {
                pendingContour = nil
            }
        } message: {
            Text(contourDecisionMessage)
        }
        .onChange(of: showContourDecision) { _, isPresented in
            if !isPresented { pendingContour = nil }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Prostate MRI Reporter").font(.title2).bold()
                Text("IsiX 6 · v0.85.2 · \(tr("Forschungs- und Testversion"))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(caseSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle(tr("Immer im Vordergrund halten"), isOn: $keepOnTop)
                .help(tr("Hält das Reporter-Fenster über den IsiX-Bildfenstern."))
                .onChange(of: keepOnTop) { setKeepOnTop(keepOnTop) }
            Picker(tr("Sprache"), selection: $uiLanguage) {
                ForEach(ReporterLanguage.allCases) { language in
                    Text(verbatim: language.name).tag(language)
                }
            }
            .fixedSize()
            Button(tr("Aktuellen Fall zurücksetzen"), role: .destructive) { showResetConfirmation = true }
        }
    }

    private var availablePriorImportSlots: Int {
        let used = project.lesions.count == 1 && !project.lesions[0].hasMeaningfulData
            ? 0
            : project.lesions.count
        return max(0, 4 - used)
    }

    private func refreshPriorStudies() {
        viewerBridge.refreshPriorStudies()
        didOfferPriorForStudyUID = nil
        DispatchQueue.main.async { offerLatestPriorStudyIfNeeded(force: true) }
    }

    private func offerLatestPriorStudyIfNeeded(force: Bool = false) {
        guard let currentStudyUID = viewerBridge.studyInstanceUID else { return }
        if !force {
            guard didOfferPriorForStudyUID != currentStudyUID else { return }
            didOfferPriorForStudyUID = currentStudyUID
            guard project.priorStudy == nil else { return }
        }

        for study in viewerBridge.priorStudies where study.hasReporterProject {
            if !force, project.declinedPriorStudyInstanceUID == study.studyInstanceUID { continue }
            guard let sourceProject = CaseProjectStore.savedProject(studyInstanceUID: study.studyInstanceUID) else { continue }
            let snapshot = ReporterProject.makePriorSnapshot(
                sourceStudyInstanceUID: study.studyInstanceUID,
                sourceStudyDate: study.studyDate,
                sourceStudyDescription: study.studyDescription,
                sourceProject: sourceProject
            )
            guard !snapshot.lesions.isEmpty else { continue }
            priorStudyOffer = PriorStudyOffer(study: study, sourceProject: sourceProject, snapshot: snapshot)
            return
        }
    }

    private func offerPriorStudy(_ study: ViewerStudyInfo) {
        guard let sourceProject = CaseProjectStore.savedProject(studyInstanceUID: study.studyInstanceUID) else { return }
        let snapshot = ReporterProject.makePriorSnapshot(
            sourceStudyInstanceUID: study.studyInstanceUID,
            sourceStudyDate: study.studyDate,
            sourceStudyDescription: study.studyDescription,
            sourceProject: sourceProject
        )
        guard !snapshot.lesions.isEmpty else { return }
        priorStudyOffer = PriorStudyOffer(study: study, sourceProject: sourceProject, snapshot: snapshot)
    }

    private var caseSummary: String {
        guard let uid = viewerBridge.studyInstanceUID, !uid.isEmpty else {
            return "Kein StudyInstanceUID verfügbar · allgemeiner lokaler Projektzustand"
        }
        let suffix = uid.count > 12 ? String(uid.suffix(12)) : uid
        return "Studienbezogener lokaler Fall · UID …\(suffix) · \(CaseProjectStore.caseCount()) gespeicherte(r) Fall/Fälle"
    }

    private var lesionSelector: some View {
        HStack(spacing: 8) {
            Text(tr("Läsion:")).font(.headline)
            ForEach(Array(project.lesions.enumerated()), id: \.element.id) { index, lesion in
                Button("\(index + 1)") {
                    project.selectedLesionID = lesion.id
                    if let level = lesion.level { project.selectedLevel = level }
                }
                .buttonStyle(.borderedProminent)
                .tint(project.selectedLesionID == lesion.id ? Color.pirads(lesion.pirads) : .secondary)
                .accessibilityLabel("Läsion \(index + 1) auf der Sektorkarte bearbeiten")
            }
            if project.lesions.count < 4 {
                Button(tr("Neue Läsion {0} hinzufügen", String(describing: project.lesions.count + 1)), systemImage: "plus") { addLesion() }
            } else {
                Text(tr("Maximal 4 Läsionen"))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text("\(project.lesions.count) / 4 Läsionen")
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
    }

    private var mapSummary: String {
        guard let selectedIndex else { return "eingeklappt · keine aktive Läsion" }
        let lesion = project.lesions[selectedIndex]
        let location = lesion.location.isEmpty ? "Lokalisation –" : lesion.location
        return "\(project.lesions.count) Läsion(en) · \(location)"
    }

    private var footer: some View {
        HStack {
            Button(tr("Befundtext kopieren")) {
                if clinicalWarnings.isEmpty { copyReport() }
                else { showCopyWarning = true }
            }
            if !copyStatus.isEmpty { Text(tr(copyStatus)).foregroundStyle(.secondary).font(.footnote) }
            Spacer()
            Text(tr("Studienbezogene lokale Speicherung · PI-RADS v2.1 · keine Bildinterpretation"))
                .foregroundStyle(.secondary)
                .font(.footnote)
        }
    }

    private func addLesion() {
        guard project.lesions.count < 4 else { return }
        let lesion = Lesion()
        project.lesions.append(lesion)
        project.selectedLesionID = lesion.id
    }

    private var contourDecisionTitle: String {
        guard let pendingContour else { return tr("Neue Kontur zuordnen") }
        return tr("Ist das Läsion {0} oder eine neue Läsion?", String(describing: lesionNumber(for: pendingContour.lesionID)))
    }

    private var contourDecisionMessage: String {
        guard let pendingContour else { return "" }
        return tr("Ändert die Kontur auf {0}. Andere Höhen und Tabellenwerte bleiben erhalten.", tr(pendingContour.level.rawValue))
    }

    private func existingContourActionTitle(for pending: PendingContour) -> String {
        let number = lesionNumber(for: pending.lesionID)
        let alreadyHasLevel = project.lesions.first(where: { $0.id == pending.lesionID })?.contour(at: pending.level).isEmpty == false
        return alreadyHasLevel
            ? tr("Kontur von Läsion {0} auf {1} ersetzen", String(describing: number), String(describing: tr(pending.level.rawValue)))
            : tr("Läsion {0} um {1} erweitern", String(describing: number), String(describing: tr(pending.level.rawValue)))
    }

    private func lesionNumber(for id: UUID) -> Int {
        (project.lesions.firstIndex(where: { $0.id == id }) ?? 0) + 1
    }

    private func handleDrawnContour(
        _ points: [NormalizedPoint],
        _ level: GlandLevel,
        _ hits: [SectorReference]
    ) {
        guard let selectedIndex, points.count >= 3 else { return }
        let lesion = project.lesions[selectedIndex]

        if hits.isEmpty || !lesion.hasContour {
            project.applyContour(to: lesion.id, points: points, level: level, hits: hits)
            return
        }

        pendingContour = PendingContour(lesionID: lesion.id, points: points, level: level, hits: hits)
        showContourDecision = true
    }

    private func applyPendingContourToExisting() {
        guard let pendingContour else { return }
        project.applyContour(
            to: pendingContour.lesionID,
            points: pendingContour.points,
            level: pendingContour.level,
            hits: pendingContour.hits
        )
        if let index = project.lesions.firstIndex(where: { $0.id == pendingContour.lesionID }) {
            project.lesions[index].changeNotice = "Kontur auf \(pendingContour.level.rawValue) aktualisiert; andere Höhen und Tabellenwerte wurden beibehalten."
        }
        self.pendingContour = nil
    }

    private func applyPendingContourToNewLesion() {
        guard let pendingContour else { return }
        project.addLesion(
            withContour: pendingContour.points,
            level: pendingContour.level,
            hits: pendingContour.hits
        )
        self.pendingContour = nil
    }

    private func copyReport() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
        copyStatus = "Text kopiert"
    }

    private func savePDF() {
        let studyUID = viewerBridge.studyInstanceUID
        let attach = attachPDFToStudy
        let data: Data
        do {
            let map = pdfOptions.map ? SectorReferenceAsset.image(for: uiLanguage, markings: project.lesions) : nil
            data = try ReportPDF.render(
                body: report, lesions: project.lesions, options: pdfOptions, language: uiLanguage,
                map: map, roiImage: { viewerBridge.reportROIImage($0, studyUID: studyUID) },
                keyImage: { viewerBridge.reportKeyImage($0, studyUID: studyUID) }
            )
        } catch {
            showPDFError = true
            return
        }
        saveReportFile(data, type: .pdf, name: "Prostate-MRI-Report.pdf") { url in
            guard attach else { return }
            do {
                guard let studyUID else { throw ReportPDFError.renderingFailed }
                try viewerBridge.linkStudyReport(url, studyUID: studyUID)
                notifyExport(tr("PDF wurde mit der IsiX-Studie verknüpft."))
            } catch {
                notifyExport(tr("PDF gespeichert. Verknüpfung nicht möglich: Studie gewechselt, gesperrt oder vorhandener Befund."))
            }
        }
    }

    private func exportDOCX(_ template: URL?, _ builtIn: String, _ checkOnly: Bool) {
        let studyUID = viewerBridge.studyInstanceUID
        var fields = viewerBridge.reportFields(studyUID: studyUID, language: uiLanguage)
        fields["report.text"] = report
        fields["report.lesion_table"] = project.lesions.enumerated().map { index, lesion in
            let size = lesion.diameter.isEmpty ? "–" : "\(lesion.diameter) mm"
            return "\(tr("Läsion")) \(index + 1) · \(uiLanguage.location(lesion)) · \(size) · PI-RADS \(lesion.pirads.map(String.init) ?? "–")"
        }.joined(separator: "\n")
        do {
            let output = try ReportDOCX.fill(template: template, builtIn: builtIn, values: fields, translate: { tr($0) })
            if !output.unknown.isEmpty {
                notifyExport(tr("Unbekannte Platzhalter") + ":\n" + output.unknown.joined(separator: "\n"))
            } else if checkOnly || !output.missing.isEmpty || !clinicalWarnings.isEmpty {
                let missing = output.missing.isEmpty ? tr("Alle verwendeten Platzhalter sind befüllt.") :
                    tr("Fehlende Datenfelder") + ":\n" + output.missing.joined(separator: "\n")
                let warnings = checkOnly ? "" : clinicalWarnings.joined(separator: "\n")
                pendingDOCX = checkOnly ? nil : output.data
                exportMessage = [missing, warnings].filter { !$0.isEmpty }.joined(separator: "\n\n")
                showExportMessage = true
            } else {
                saveReportFile(output.data, type: ReportTemplateControls.docx, name: "Prostate-MRI-Report.docx")
            }
        } catch { notifyExport(tr("DOCX-Vorlage konnte nicht gelesen werden.")) }
    }

    private func notifyExport(_ message: String) {
        pendingDOCX = nil
        exportMessage = message
        showExportMessage = true
    }

    private func saveReportFile(_ data: Data, type: UTType, name: String, onSaved: ((URL) -> Void)? = nil) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = name
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            do { try data.write(to: url, options: .atomic); onSaved?(url) }
            catch { notifyExport(tr("Datei konnte nicht gespeichert werden.")) }
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            panel.begin(completionHandler: finish)
        }
    }

    private var report: String {
        ReportNarrative.render(project: project, language: uiLanguage, volume: effectiveVolume,
            estimate: calculatedVolume, density: density, volumeWarning: volumeDiscrepancy ? volumeDifferenceMessage : nil)
    }

}

private struct ReportDraftSection: View {
    @AppStorage(ReporterLanguage.preferenceKey) private var uiLanguage = ReporterLanguage.de

    private func tr(_ key: String, _ arguments: String...) -> String {
        uiLanguage.text(key, arguments)
    }
    @Binding var isExpanded: Bool
    let report: String
    @Binding var options: ReportPDFOptions
    @Binding var attachToStudy: Bool
    let onExportDOCX: (URL?, String, Bool) -> Void
    let onExportText: () -> Void
    let onSavePDF: () -> Void

    var body: some View {
        GroupBox {
            DisclosureGroup(isExpanded: $isExpanded) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 14) {
                        Button(tr("PDF speichern …"), systemImage: "doc.badge.plus", action: onSavePDF)
                            .help(tr("Speichert den Befund und die ausgewählten Anhänge als PDF."))
                        Toggle(tr("PI-RADS-v2.1-Sektorkarte"), isOn: $options.map)
                            .help(tr("Fügt die Karte mit nummerierten Läsionsmarkierungen hinzu."))
                        Toggle(tr("Läsionstabelle"), isOn: $options.lesions)
                            .help(tr("Fügt die Läsionsliste mit Lokalisation, Größe und Scores hinzu."))
                        Toggle(tr("Bildanhang"), isOn: $options.annex)
                            .help(tr("Fügt je Läsion das verknüpfte Keyimage oder die verfügbaren ROI-Bilder hinzu."))
                    }
                    Toggle(tr("PDF als IsiX-Befund verknüpfen"), isOn: $attachToStudy)
                        .help(tr("Beim PDF-Speichern einen Befundpfad zur aktuellen Studie hinzufügen."))
                    ReportTemplateControls(onExport: onExportDOCX, onTextExport: onExportText)
                    Text(report)
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, 10)
            } label: {
                HStack {
                    Label(tr("Exportfenster · Befundentwurf"), systemImage: "square.and.arrow.up")
                        .font(.headline)
                    Spacer()
                    Text(tr("{0} Zeichen · Klartext / Zwischenablage", String(report.count)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct ClinicalSection: View {
    @AppStorage(ReporterLanguage.preferenceKey) private var uiLanguage = ReporterLanguage.de

    private func tr(_ key: String, _ arguments: String...) -> String {
        uiLanguage.text(key, arguments)
    }
    @Binding var isExpanded: Bool
    @Binding var psa: String
    @Binding var manualVolumeText: String
    @Binding var apDiameter: String
    @Binding var transverseDiameter: String
    @Binding var craniocaudalDiameter: String
    @Binding var manualVolume: Bool
    let calculatedVolume: Double?
    let effectiveVolume: Double?
    let density: Double?
    let volumeDiscrepancy: Bool
    let volumeDifferenceMessage: String?

    private var summary: String {
        let psaText = psa.isEmpty ? "PSA –" : "PSA \(psa)"
        let volumeText = effectiveVolume.map { String(format: "Vol. %.1f ml", $0) } ?? "Vol. –"
        let densityText = density.map { String(format: "PSAD %.3f", $0) } ?? "PSAD –"
        return "\(psaText) · \(volumeText) · \(densityText)"
    }

    var body: some View {
        GroupBox {
            DisclosureGroup(isExpanded: $isExpanded) {
                VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    TextField("PSA (ng/ml)", text: $psa).frame(width: 145)
                    Toggle(tr("Volumen manuell eingeben"), isOn: $manualVolume)
                    Spacer()
                    LabeledContent(tr("PSA-Dichte")) {
                        Text(density.map { String(format: "%.3f", $0) } ?? "–").monospacedDigit()
                    }
                }
                HStack(spacing: 12) {
                    TextField("AP (mm)", text: $apDiameter).frame(width: 130)
                    TextField(tr("Transversal (mm)"), text: $transverseDiameter).frame(width: 160)
                    TextField(tr("Kraniokaudal (mm)"), text: $craniocaudalDiameter).frame(width: 170)
                    Spacer()
                    Text("\(tr("Ellipsoid-Schätzwert")): \(calculatedVolume.map { String(format: "%.1f ml", $0) } ?? "–")")
                        .font(.headline)
                        .monospacedDigit()
                }
                if manualVolume {
                    HStack(spacing: 10) {
                        TextField(tr("Manuelles Prostatavolumen (ml)"), text: $manualVolumeText)
                            .frame(width: 245)
                            .foregroundStyle(volumeDiscrepancy ? Color.red : Color.primary)
                        if let effectiveVolume {
                            Text(String(format: "Verwendetes Volumen: %.1f ml", effectiveVolume))
                                .monospacedDigit()
                                .foregroundStyle(volumeDiscrepancy ? Color.red : Color.primary)
                        }
                    }
                    if let volumeDifferenceMessage {
                        Text(volumeDifferenceMessage)
                            .font(.caption.bold())
                            .foregroundStyle(volumeDiscrepancy ? Color.red : Color.secondary)
                    } else if calculatedVolume == nil {
                        Text(tr("Für einen Vergleich bitte zusätzlich alle drei Prostatadurchmesser eingeben."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(tr("Ellipsoidformel: AP × transversal × kraniokaudal × π / 6000. Die PSA-Dichte verwendet das ausgewählte Volumen."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .padding(.top, 10)
            } label: {
                HStack {
                    Label(tr("Klinische Angaben · Prostatavolumen"), systemImage: "stethoscope")
                        .font(.headline)
                    Spacer()
                    Text(summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct LesionTableSection: View {
    @AppStorage(ReporterLanguage.preferenceKey) private var uiLanguage = ReporterLanguage.de

    private func tr(_ key: String, _ arguments: String...) -> String {
        uiLanguage.text(key, arguments)
    }
    @Binding var lesions: [Lesion]
    @Binding var selectedLesionID: UUID?
    @Binding var hoveredLesionID: UUID?
    let openMap: () -> Void
    let openROI: (UUID) -> Void
    @State private var hoverHelp: String?
    @State private var scoreGuideRequest: ScoreGuideRequest?

    var body: some View {
        GroupBox(tr("Läsionstabelle · Tabelle, Freitext und Karte werden gemeinsam aktualisiert")) {
            VStack(alignment: .leading, spacing: 8) {
                ScrollView(.horizontal) {
                    VStack(alignment: .leading, spacing: 6) {
                        tableHeader
                        Divider()
                        ForEach(Array(lesions.enumerated()), id: \.element.id) { index, lesion in
                            LesionRow(
                                number: index + 1,
                                lesion: binding(for: lesion.id),
                                isSelected: selectedLesionID == lesion.id,
                                isHovered: hoveredLesionID == lesion.id,
                                canDelete: lesions.count > 1,
                                select: {
                                    selectedLesionID = lesion.id
                                    openMap()
                                },
                                openROI: { openROI(lesion.id) },
                                openScoreGuide: { kind in
                                    scoreGuideRequest = ScoreGuideRequest(lesionID: lesion.id, lesionNumber: index + 1, kind: kind)
                                },
                                delete: { delete(lesion.id) },
                                showHelp: { hoverHelp = $0 },
                                hoverChanged: { inside in
                                    if inside { hoveredLesionID = lesion.id }
                                    else if hoveredLesionID == lesion.id { hoveredLesionID = nil }
                                }
                            )
                            if index < lesions.count - 1 { Divider() }
                        }
                    }
                    .padding(8)
                }
                Label(
                    hoverHelp ?? tr("Maus über eine Tabellenüberschrift oder Eingabe bewegen, um die Bedeutung direkt anzuzeigen."),
                    systemImage: "info.circle"
                )
                .font(.caption)
                .foregroundStyle(hoverHelp == nil ? Color.secondary : Color.primary)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
            }
        }
        .sheet(item: $scoreGuideRequest) { request in
            ScoreGuideView(
                lesion: binding(for: request.lesionID),
                lesionNumber: request.lesionNumber,
                kind: request.kind
            )
        }
    }

    private var tableHeader: some View {
        HStack(spacing: 8) {
            header(tr("Nr."), 38, help: tr("Läsionsnummer; öffnet die Sektorkarte der Läsion"))
            header(tr("Zone"), 82, help: tr("Anatomische Prostatazone"))
            header(tr("Sektor"), 78, help: tr("PI-RADS-Sektor der Läsion"))
            header(tr("Ebene"), 86, help: tr("Höhenlokalisation: Basis, Mitte oder Apex"))
            header(tr("Seite"), 80, help: tr("Patientenseite in radiologischer Konvention"))
            header(tr("Lokalisation"), 210, help: tr("Freitext; aktualisiert Zone, Sektor, Ebene und Seite soweit eindeutig"))
            header(tr("Größe mm"), 86, help: tr("Größter Läsionsdurchmesser in Millimetern"))
            header("T2", 62, help: tr("T2-Kriterien und Referenzbilder öffnen"))
            header("DWI", 62, help: tr("DWI-Kriterien und Referenzbilder öffnen"))
            header("DCE", 120, help: tr("DCE-Kriterien und Referenzbilder öffnen"))
            header(tr("Serie"), 68, help: tr("Seriennummer der dokumentierten Bildreferenz"))
            header(tr("Bild"), 68, help: tr("Bild- oder Instanznummer der dokumentierten Referenz"))
            header("EPE", 48, help: tr("Definitive extraprostatische Extension"))
            header(tr("Manuell"), 62, help: tr("Manuelle Eingabe des PI-RADS-Wertes"))
            header("PI-RADS", 86, help: tr("Berechneter oder manuell festgelegter PI-RADS-Wert"))
            header("Viewer-ROI", 112, help: tr("Beliebig viele sequenz- und orientierungsspezifische ROIs der Läsion verknüpfen"))
            header("", 120, help: tr("Läsion auf der Karte öffnen oder löschen"))
        }
        .font(.caption.bold())
    }

    private func header(_ title: String, _ width: CGFloat, help: String) -> some View {
        Text(title)
            .frame(width: width, alignment: .leading)
            .help(help)
            .instantHelp(help, show: { hoverHelp = $0 })
    }

    private func binding(for id: UUID) -> Binding<Lesion> {
        Binding(
            get: { lesions.first(where: { $0.id == id }) ?? Lesion(id: id) },
            set: { updated in
                guard let index = lesions.firstIndex(where: { $0.id == id }) else { return }
                lesions[index] = updated
            }
        )
    }

    private func delete(_ id: UUID) {
        guard lesions.count > 1, let index = lesions.firstIndex(where: { $0.id == id }) else { return }
        lesions.remove(at: index)
        if selectedLesionID == id { selectedLesionID = lesions.first?.id }
    }
}

private struct LesionRow: View {
    @AppStorage(ReporterLanguage.preferenceKey) private var uiLanguage = ReporterLanguage.de

    private func tr(_ key: String, _ arguments: String...) -> String {
        uiLanguage.text(key, arguments)
    }
    let number: Int
    @Binding var lesion: Lesion
    let isSelected: Bool
    let isHovered: Bool
    let canDelete: Bool
    let select: () -> Void
    let openROI: () -> Void
    let openScoreGuide: (ScoreGuideKind) -> Void
    let delete: () -> Void
    let showHelp: (String?) -> Void
    let hoverChanged: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Button("\(number)", action: select)
                    .buttonStyle(.borderedProminent)
                    .tint(isSelected ? .accentColor : .secondary)
                    .frame(width: 38)
                    .help(tr("Läsion {0} auswählen und in der Sektorkarte öffnen", String(describing: number)))
                    .instantHelp(tr("Läsion {0} auswählen und in der Sektorkarte öffnen", String(describing: number)), show: showHelp)
                Picker("", selection: zoneBinding) {
                    Text("–").tag(Optional<ProstateZone>.none)
                    ForEach(ProstateZone.allCases) { zone in Text(zone.abbreviation).tag(Optional(zone)) }
                }.labelsHidden().frame(width: 82).help(tr("Anatomische Prostatazone")).instantHelp(tr("Anatomische Prostatazone"), show: showHelp)
                Picker("", selection: sectorBinding) {
                    ForEach(["", "PZpl", "PZpm", "PZa", "TZa", "TZp", "AS", "CZ"], id: \.self) { value in
                        Text(value.isEmpty ? "–" : value).tag(value)
                    }
                }.labelsHidden().frame(width: 78).help(tr("PI-RADS-Sektor der Läsion")).instantHelp(tr("PI-RADS-Sektor der Läsion"), show: showHelp)
                Picker("", selection: levelBinding) {
                    Text("–").tag(Optional<GlandLevel>.none)
                    ForEach(GlandLevel.allCases) { level in Text(tr(level.rawValue)).tag(Optional(level)) }
                }.labelsHidden().frame(width: 86).help(tr("Höhenlokalisation: Basis, Mitte oder Apex")).instantHelp(tr("Höhenlokalisation: Basis, Mitte oder Apex"), show: showHelp)
                Picker("", selection: sideBinding) {
                    Text("–").tag(Optional<PatientSide>.none)
                    ForEach(PatientSide.allCases) { side in Text(tr(side.rawValue)).tag(Optional(side)) }
                }.labelsHidden().frame(width: 80).help(tr("Patientenseite in radiologischer Konvention")).instantHelp(tr("Patientenseite in radiologischer Konvention"), show: showHelp)
                TextField(tr("z. B. PZpl mittig links"), text: locationBinding).frame(width: 210).help(tr("Freitext der anatomischen Lokalisation")).instantHelp(tr("Freitext; aktualisiert Zone, Sektor, Ebene und Seite soweit eindeutig"), show: showHelp)
                TextField("mm", text: $lesion.diameter).frame(width: 86).help(tr("Größter Läsionsdurchmesser in Millimetern")).instantHelp(tr("Größter Läsionsdurchmesser in Millimetern"), show: showHelp)
                guideButton(
                    lesion.t2Score.map(String.init) ?? "–",
                    width: 62,
                    kind: .t2,
                    color: Color.pirads(lesion.t2Score),
                    help: tr("T2-Kriterien und Referenzbilder öffnen")
                )
                guideButton(
                    lesion.dwiScore.map(String.init) ?? "–",
                    width: 62,
                    kind: .dwi,
                    color: Color.pirads(lesion.dwiScore),
                    help: tr("DWI-Kriterien und Referenzbilder öffnen")
                )
                guideButton(
                    dceLabel,
                    width: 120,
                    kind: .dce,
                    color: lesion.dce == .positive ? .red : .primary,
                    help: tr("DCE-Kriterien und Referenzbilder öffnen")
                )
                TextField(tr("Serie"), text: $lesion.seriesNumber).frame(width: 68).help(tr("Seriennummer der Bildreferenz")).instantHelp(tr("Seriennummer der dokumentierten Bildreferenz"), show: showHelp)
                TextField(tr("Bild"), text: $lesion.imageNumber).frame(width: 68).help(tr("Bild- oder Instanznummer")).instantHelp(tr("Bild- oder Instanznummer der dokumentierten Referenz"), show: showHelp)
                Toggle("", isOn: $lesion.epe).labelsHidden().frame(width: 48).help(tr("Definitive extraprostatische Extension")).instantHelp(tr("Definitive extraprostatische Extension"), show: showHelp)
                Toggle("", isOn: manualBinding).labelsHidden().frame(width: 62).help(tr("Manuelle Eingabe des PI-RADS-Wertes")).instantHelp(tr("Manuelle Eingabe des PI-RADS-Wertes"), show: showHelp)
                if lesion.manualPIRADS {
                    scorePicker($lesion.manualScore, width: 86)
                        .foregroundStyle(lesion.manualDiscrepancy ? Color.red : Color.primary)
                        .background(Color.pirads(lesion.manualScore).opacity(0.22), in: Capsule())
                        .help(tr("Manuell festgelegter PI-RADS-Wert"))
                        .instantHelp(tr("Manuell festgelegter PI-RADS-Wert"), show: showHelp)
                } else {
                    PIRADSBadge(score: lesion.calculatedPIRADS, isManual: false)
                        .frame(width: 86)
                        .help(tr("Aus Zone und Sequenzscores berechneter PI-RADS-Wert"))
                        .instantHelp(tr("Aus Zone und Sequenzscores berechneter PI-RADS-Wert"), show: showHelp)
                }
                Button(action: openROI) {
                    Label(
                        lesion.viewerROILinkCount > 0 ? "\(lesion.viewerROILinkCount) ROI" : (lesion.linkedROIID != nil ? tr("v0.6 verknüpft") : tr("ROI hinzufügen")),
                        systemImage: lesion.hasViewerROI ? "link" : "link.badge.plus"
                    )
                    .font(.caption)
                    .foregroundStyle(lesion.hasViewerROI ? Color.green : Color.accentColor)
                    .frame(width: 112, alignment: .leading)
                }
                .buttonStyle(.plain)
                .help(tr("ROI-Verknüpfungen für Läsion {0} öffnen", String(describing: number)))
                .instantHelp(tr("ROI-Verknüpfungen für Läsion {0} öffnen", String(describing: number)), show: showHelp)
                HStack(spacing: 4) {
                    Button(tr("Karte"), action: select)
                    Button(tr("Löschen"), role: .destructive, action: delete).disabled(!canDelete)
                }.frame(width: 120)
            }
            if lesion.extentSectorCount > 0 {
                Label(
                    "Ausdehnung: \(lesion.extentSummary) · \(lesion.extentSectorCount) Sektor(en) auf \(lesion.extentLevelCount) Höhe(n)",
                    systemImage: "map"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            }
            if let prior = lesion.priorReference {
                HStack(spacing: 10) {
                    Label("Voruntersuchung · Vorläsion \(prior.sourceLesionNumber): \(prior.compactSummary)", systemImage: "clock.arrow.circlepath")
                        .font(.caption.bold())
                    Picker(tr("Verlauf"), selection: priorStatusBinding) {
                        ForEach(PriorLesionStatus.allCases) { status in
                            Text(tr(status.rawValue)).tag(status)
                        }
                    }
                    .frame(width: 270)
                    .help(tr("Zuordnung und Sichtbarkeit der Vorläsion in der aktuellen Untersuchung"))
                }
                Text(priorComparisonText(prior))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let notice = lesion.changeNotice {
                Text("\(tr("Läsion")) \(number): \(uiLanguage.message(notice))").font(.caption).foregroundStyle(.secondary)
            }
            if let discrepancy = lesion.discrepancyMessage {
                Text("\(tr("Läsion")) \(number): \(uiLanguage.message(discrepancy))").font(.caption.bold()).foregroundStyle(.red)
            }
            ForEach(lesion.warnings, id: \.self) { warning in
                Text("\(tr("Prüfhinweis")) · \(tr("Läsion")) \(number): \(uiLanguage.message(warning))").font(.caption).foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 5)
        .background(isHovered ? Color.primary.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(isHovered ? Color.white.opacity(0.95) : Color.clear, lineWidth: 2)
        }
        .shadow(color: isHovered ? Color.white.opacity(0.35) : .clear, radius: 5)
        .animation(.easeInOut(duration: 0.12), value: isHovered)
        .onHover(perform: hoverChanged)
    }

    private var zoneBinding: Binding<ProstateZone?> {
        Binding(get: { lesion.zone }, set: { lesion.setZone($0) })
    }
    private var sectorBinding: Binding<String> {
        Binding(get: { lesion.sector }, set: { lesion.setSector($0) })
    }
    private var levelBinding: Binding<GlandLevel?> {
        Binding(get: { lesion.level }, set: { lesion.setLevel($0) })
    }
    private var sideBinding: Binding<PatientSide?> {
        Binding(get: { lesion.side }, set: { lesion.setSide($0) })
    }
    private var locationBinding: Binding<String> {
        Binding(get: { lesion.location }, set: { lesion.updateLocation($0) })
    }
    private var manualBinding: Binding<Bool> {
        Binding(get: { lesion.manualPIRADS }, set: { value in
            if value { lesion.manualScore = lesion.calculatedPIRADS }
            lesion.manualPIRADS = value
        })
    }

    private var priorStatusBinding: Binding<PriorLesionStatus> {
        Binding(
            get: { lesion.priorStatus ?? .pending },
            set: { lesion.priorStatus = $0 }
        )
    }

    private func priorComparisonText(_ prior: PriorLesionReference) -> String {
        let currentSize = lesion.diameter.isEmpty ? "aktuell neu messen" : "aktuell \(lesion.diameter) mm"
        let sizeChange: String
        if let old = parseNumber(prior.diameter), let new = parseNumber(lesion.diameter) {
            sizeChange = String(format: " · Änderung %+.1f mm", new - old)
        } else {
            sizeChange = ""
        }
        let currentPIRADS = lesion.pirads.map { "aktuell PI-RADS \($0)" } ?? "aktueller PI-RADS ausstehend"
        return "Vorwert \(prior.diameter.isEmpty ? "–" : "\(prior.diameter) mm") → \(currentSize)\(sizeChange) · \(currentPIRADS)"
    }

    private var dceLabel: String {
        switch lesion.dce {
        case .negative: return "DCE −"
        case .positive: return "DCE +"
        case .unavailable: return tr("nicht beurteilbar")
        case nil: return "–"
        }
    }

    private func guideButton(_ title: String, width: CGFloat, kind: ScoreGuideKind, color: Color, help: String) -> some View {
        Button {
            openScoreGuide(kind)
        } label: {
            HStack(spacing: 3) {
                Text(title)
                    .lineLimit(1)
                Spacer(minLength: 1)
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(color)
            .frame(width: max(30, width - 16), alignment: .leading)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .frame(width: width)
        .help(help)
        .instantHelp(help, show: showHelp)
    }

    private func scorePicker(_ score: Binding<Int?>, width: CGFloat) -> some View {
        Picker("", selection: score) {
            Text("–").tag(Optional<Int>.none)
            ForEach(1...5, id: \.self) { value in Text("\(value)").tag(Optional(value)) }
        }
        .labelsHidden()
        .frame(width: width)
    }
}

private extension View {
    func instantHelp(_ text: String, show: @escaping (String?) -> Void) -> some View {
        onHover { isInside in show(isInside ? text : nil) }
    }
}
