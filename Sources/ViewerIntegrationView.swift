import SwiftUI

private struct PendingViewerROILink {
    let lesionIndex: Int
    let link: ViewerROILink
    let desiredName: String
    let replacedLink: ViewerROILink
    let anatomy: AnatomyAssignment?
}

struct ViewerIntegrationSection: View {
    @AppStorage(ReporterLanguage.preferenceKey) private var uiLanguage = ReporterLanguage.de

    private func tr(_ key: String, _ arguments: String...) -> String {
        uiLanguage.text(key, arguments)
    }
    let bridge: ViewerBridge
    @Binding var project: ReporterProject
    @Binding var isExpanded: Bool
    @State private var selectedROIID = ""
    @State private var selectedSequence = ROISequenceType.t2
    @State private var selectedOrientation = ROIOrientation.transverse
    @State private var actionStatus = ""
    @State private var pendingReplacement: PendingViewerROILink?
    @State private var showReplacementConfirmation = false

    private var selectedIndex: Int? {
        guard let id = project.selectedLesionID else { return nil }
        return project.lesions.firstIndex(where: { $0.id == id })
    }

    private var selectedLesionNumber: Int { (selectedIndex ?? 0) + 1 }

    private var selectedLesionLinks: [ViewerROILink] {
        guard let selectedIndex else { return [] }
        return project.lesions[selectedIndex].allViewerROILinks
    }

    private var summary: String {
        guard let selectedIndex else { return "keine aktive Läsion" }
        let count = project.lesions[selectedIndex].viewerROILinkCount
        return "Läsion \(selectedIndex + 1) · \(count) ROI-Verknüpfung\(count == 1 ? "" : "en")"
    }

    private var actionStatusColor: Color {
        if actionStatus.hasPrefix("Fehler") { return .red }
        if actionStatus.contains(tr("Prüfhinweis") + ":") { return .orange }
        return .secondary
    }

    var body: some View {
        GroupBox {
            DisclosureGroup(isExpanded: $isExpanded) {
                VStack(alignment: .leading, spacing: 10) {
                    connectionHeader

                    if bridge.isConnected {
                        Divider()
                        linkControls
                        Divider()
                        linkedROIList
                    }

                    if !actionStatus.isEmpty {
                        Text(actionStatus.hasPrefix("Fehler: ") ? uiLanguage.message(String(actionStatus.dropFirst(8))) : uiLanguage.message(actionStatus))
                            .font(.caption)
                            .foregroundStyle(actionStatusColor)
                    }
                    if let error = bridge.errorMessage {
                        Label(uiLanguage.message(error), systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }

                    Label(
                        "Pro Läsion ist in derselben Serie nur eine ROI zulässig. Kopien derselben Kontur in unterschiedlichen Serien sind ausdrücklich erlaubt.",
                        systemImage: "checkmark.shield"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .padding(.top, 10)
            } label: {
                HStack {
                    Label(tr("ROI-Verknüpfungen"), systemImage: "link.circle")
                        .font(.headline)
                    Spacer()
                    Text(summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .onAppear {
            inferFromCurrentSeries()
            chooseSuggestedROI()
        }
        .onChange(of: bridge.rois) {
            chooseSuggestedROI()
            applyParsedNameSuggestion()
        }
        .onChange(of: bridge.seriesInstanceUID) {
            inferFromCurrentSeries()
            chooseSuggestedROI()
        }
        .onChange(of: project.selectedLesionID) { chooseSuggestedROI() }
        .onChange(of: selectedROIID) { applyParsedNameSuggestion() }
        .confirmationDialog(tr("Vorhandene ROI-Verknüpfung ersetzen?"), isPresented: $showReplacementConfirmation) {
            Button(tr("Vorhandene Verknüpfung ersetzen"), role: .destructive) { commitPendingReplacement() }
            Button(tr("Abbrechen"), role: .cancel) { pendingReplacement = nil }
        } message: {
            Text(tr("Die vorhandene ROI-Verknüpfung wird ersetzt. Die ROI im Viewer bleibt erhalten."))
        }
    }

    private var connectionHeader: some View {
        HStack(spacing: 12) {
            Label(
                bridge.isConnected ? tr("Viewer verbunden") : tr("Viewer nicht verbunden"),
                systemImage: bridge.isConnected ? "display.and.arrow.down" : "display.trianglebadge.exclamationmark"
            )
            .font(.headline)
            .foregroundStyle(bridge.isConnected ? Color.green : Color.orange)

            if bridge.isConnected {
                Text(bridge.seriesDescription ?? "Serie ohne Beschreibung")
                if let seriesNumber = bridge.seriesNumber { Text("Serie \(seriesNumber)") }
                if let slice = bridge.currentSlice, let count = bridge.sliceCount {
                    Text("Schicht \(slice + 1)/\(count)")
                }
                if let instanceNumber = bridge.instanceNumber { Text("Bild \(instanceNumber)") }
                Text("· \(bridge.rois.count) ROI(s) auf dieser Schicht")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(tr("Viewer aktualisieren"), systemImage: "arrow.clockwise") { bridge.refresh() }
                .disabled(!bridge.isConnected)
                .help(tr("ROI-Liste und aktuelle Viewer-Position neu einlesen"))
        }
    }

    private var linkControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { linkPickers; linkButtons }
                VStack(alignment: .leading, spacing: 8) { linkPickers; linkButtons }
            }
            Text("Namensschema: lesion 1 T2 ax TZa mittig links · Läsion, Sequenz, Orientierung und eine vollständig benannte anatomische Lokalisation werden erkannt. Anatomie wird erst beim Verknüpfen und nur ohne vorhandenen Widerspruch übernommen.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var linkPickers: some View {
        HStack(spacing: 10) {
            Picker(tr("Sequenz"), selection: $selectedSequence) {
                ForEach(ROISequenceType.allCases) { sequence in
                    Text(sequence.rawValue).tag(sequence)
                }
            }
            .frame(width: 145)

            Picker(tr("Orientierung"), selection: $selectedOrientation) {
                ForEach(ROIOrientation.allCases) { orientation in
                    Text(tr(orientation.displayName)).tag(orientation)
                }
            }
            .frame(width: 170)

            Picker(tr("ROI auf aktueller Schicht"), selection: $selectedROIID) {
                Text(tr("– keine ROI gewählt –")).tag("")
                ForEach(bridge.rois) { roi in
                    Text(roi.displayName).tag(roi.id)
                }
            }
            .frame(minWidth: 360)
        }
    }

    private var linkButtons: some View {
        HStack(spacing: 10) {
            Button(tr("Mit Läsion {0} verknüpfen", String(describing: selectedLesionNumber))) { prepareSelectedROILink() }
                .disabled(selectedROIID.isEmpty || selectedIndex == nil)
            Button(tr("Aktuelle Position übernehmen")) { captureCurrentPosition() }
                .disabled(selectedIndex == nil)
        }
    }

    private var linkedROIList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(tr("Verknüpfte ROIs der aktiven Läsion"))
                .font(.subheadline.bold())
            if selectedLesionLinks.isEmpty {
                Text(tr("Noch keine sequenzspezifische ROI verknüpft."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(selectedLesionLinks, id: \.id) { link in
                    linkedROIRow(link)
                }
            }
            if let selectedIndex, project.lesions[selectedIndex].linkedROIID != nil {
                legacyROIRow(project.lesions[selectedIndex])
            }
            if let selectedIndex {
                HStack {
                    if let image = project.lesions[selectedIndex].keyImage {
                        Label("\(tr("Keyimage")) · \(image.seriesLabel) · \(tr("Bild")) \(image.instanceNumber.map(String.init) ?? "–")", systemImage: "photo")
                        Button(tr("Keyimage anzeigen")) {
                            do {
                                try bridge.goToKeyImage(image)
                                actionStatus = ""
                            } catch { actionStatus = "Fehler: " + ViewerBridge.displayError(error) }
                        }
                        .help(tr("Springt zum verknüpften DICOM-Bild der Läsion."))
                        Button(tr("Lösen")) {
                            project.lesions[selectedIndex].keyImage = nil
                            actionStatus = ""
                        }
                    }
                    Button(tr("Aktuelles DICOM-Bild zuordnen"), systemImage: "photo.badge.plus") {
                        if let image = bridge.currentKeyImage(studyUID: bridge.studyInstanceUID) {
                            project.lesions[selectedIndex].keyImage = image
                            actionStatus = ""
                        } else {
                            actionStatus = "Fehler: " + tr("Kein eindeutig zuordenbares DICOM-Bild der aktuellen Studie verfügbar.")
                        }
                    }
                    .help(tr("Verknüpft das aktuelle Viewer-Bild mit der gewählten Läsion."))
                }
            }
        }
    }

    private func linkedROIRow(_ link: ViewerROILink) -> some View {
        HStack(spacing: 10) {
            Text(link.compactLabel)
                .font(.headline)
                .frame(width: 92, alignment: .leading)
            Label(
                "\(link.roiName) · Serie \(link.seriesNumber.map(String.init) ?? "–") · Bild \(link.instanceNumber.map(String.init) ?? "–")",
                systemImage: "link.circle.fill"
            )
            .foregroundStyle(.green)
            .frame(minWidth: 390, alignment: .leading)
            Button(tr("Zur ROI springen")) { goToLinkedROI(link) }
            Button(tr("Lösen"), role: .destructive) { unlinkROI(link) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(link.compactLabel)-ROI")
    }

    private func legacyROIRow(_ lesion: Lesion) -> some View {
        HStack(spacing: 10) {
            Text("v0.6")
                .font(.headline)
                .frame(width: 92, alignment: .leading)
            Label(lesion.linkedROIName ?? "ROI ohne Sequenzzuordnung", systemImage: "exclamationmark.link")
                .foregroundStyle(.orange)
                .frame(minWidth: 390, alignment: .leading)
            Button(tr("Zur ROI springen")) { goToLegacyROI() }
            Button(tr("Lösen"), role: .destructive) { unlinkLegacyROI() }
        }
    }

    private func chooseSuggestedROI() {
        if !bridge.rois.contains(where: { $0.id == selectedROIID }) {
            selectedROIID = bridge.selectedROIItem()?.id ?? ""
        }
    }

    private func inferFromCurrentSeries() {
        guard let description = bridge.seriesDescription else { return }
        if let detected = ROISequenceType.detect(in: description) { selectedSequence = detected }
        if let detected = ROIOrientation.detect(in: description) { selectedOrientation = detected }
    }

    private func applyParsedNameSuggestion() {
        guard let roi = bridge.rois.first(where: { $0.id == selectedROIID }),
              let assignment = ROINameAssignment.parse(roi.name) else { return }

        while project.lesions.count < assignment.lesionNumber, project.lesions.count < 4 {
            project.lesions.append(Lesion())
        }
        guard project.lesions.indices.contains(assignment.lesionNumber - 1) else { return }
        project.selectedLesionID = project.lesions[assignment.lesionNumber - 1].id
        selectedSequence = assignment.sequence
        selectedOrientation = assignment.orientation
        let anatomyText: String
        if let anatomy = assignment.anatomy,
           let sector = anatomy.sector,
           let level = anatomy.level,
           let side = anatomy.side {
            anatomyText = ", \(sector) \(level.locationWord) \(side.rawValue)"
        } else {
            anatomyText = "; keine vollständige anatomische Lokalisation im Namen"
        }
        actionStatus = "ROI-Name erkannt: Läsion \(assignment.lesionNumber), \(assignment.sequence.rawValue), \(assignment.orientation.displayName)\(anatomyText)."
    }

    private func prepareSelectedROILink() {
        guard let selectedIndex,
              let snapshot = bridge.linkSnapshot(for: selectedROIID) else {
            actionStatus = "Fehler: Die ausgewählte ROI ist auf der aktuellen Schicht nicht mehr verfügbar."
            return
        }

        let desiredName = ROINameAssignment(
            lesionNumber: selectedIndex + 1,
            sequence: selectedSequence,
            orientation: selectedOrientation
        ).canonicalName
        let parsedName = bridge.rois.first(where: { $0.id == selectedROIID }).flatMap { ROINameAssignment.parse($0.name) }
        let parsedAnatomy = parsedName?.lesionNumber == selectedIndex + 1 ? parsedName?.anatomy : nil
        let link = ViewerROILink(
            roiID: snapshot.roiID,
            roiName: desiredName,
            viewerID: snapshot.viewerID,
            seriesInstanceUID: snapshot.seriesInstanceUID,
            sopInstanceUID: snapshot.sopInstanceUID,
            slice: snapshot.slice,
            phase: snapshot.phase,
            seriesNumber: snapshot.seriesNumber,
            instanceNumber: snapshot.instanceNumber,
            sequence: selectedSequence,
            orientation: selectedOrientation
        )

        if let conflict = project.conflictingLesionIndex(for: link, excluding: selectedIndex) {
            actionStatus = "Fehler: " + tr("Diese ROI ist bereits Läsion {0} zugeordnet.", String(conflict + 1))
            return
        }

        if let existing = project.lesions[selectedIndex].viewerROILink(inSeries: link.seriesKey), existing.id != link.id {
            pendingReplacement = PendingViewerROILink(
                lesionIndex: selectedIndex,
                link: link,
                desiredName: desiredName,
                replacedLink: existing,
                anatomy: parsedAnatomy
            )
            showReplacementConfirmation = true
            return
        }
        commit(link: link, desiredName: desiredName, lesionIndex: selectedIndex, anatomy: parsedAnatomy)
    }

    private func commitPendingReplacement() {
        guard let pendingReplacement else { return }
        commit(
            link: pendingReplacement.link,
            desiredName: pendingReplacement.desiredName,
            lesionIndex: pendingReplacement.lesionIndex,
            anatomy: pendingReplacement.anatomy
        )
        self.pendingReplacement = nil
    }

    private func commit(link: ViewerROILink, desiredName: String, lesionIndex: Int, anatomy: AnatomyAssignment?) {
        do {
            try bridge.renameROI(link.roiID, to: desiredName)
            _ = project.lesions[lesionIndex].upsertViewerROILink(link)
            if let number = link.seriesNumber { project.lesions[lesionIndex].seriesNumber = String(number) }
            if let number = link.instanceNumber { project.lesions[lesionIndex].imageNumber = String(number) }
            let anatomyNotice = applyROIAnatomy(anatomy, to: lesionIndex)
            project.lesions[lesionIndex].changeNotice = "ROI verknüpft."
            actionStatus = tr("ROI verknüpft.") + anatomyNotice
        } catch {
            actionStatus = "Fehler: " + ViewerBridge.displayError(error)
        }
    }

    private func applyROIAnatomy(_ anatomy: AnatomyAssignment?, to lesionIndex: Int) -> String {
        guard let anatomy else { return "" }
        switch project.lesions[lesionIndex].applyROINameAnatomy(anatomy) {
        case .applied, .alreadyMatches:
            return " " + tr("Lokalisation übernommen: {0}.", uiLanguage.location(project.lesions[lesionIndex]))
        case .conflict(let existing, let proposed):
            return " \(tr("Prüfhinweis")): " + tr("Die vorhandene Lokalisation {0} wurde beibehalten. Die ROI schlägt {1} vor.", existing, proposed)
        }
    }

    private func captureCurrentPosition() {
        guard let selectedIndex else { return }
        bridge.captureCurrentPosition(in: &project.lesions[selectedIndex])
        actionStatus = tr("Aktuelle Viewer-Position übernommen.")
    }

    private func goToLinkedROI(_ link: ViewerROILink) {
        do {
            try bridge.goToLinkedROI(link)
            selectedSequence = link.sequence ?? selectedSequence
            selectedOrientation = link.orientation ?? selectedOrientation
            chooseSuggestedROI()
            actionStatus = tr("Aktuelle Viewer-Position übernommen.")
        } catch {
            actionStatus = "Fehler: " + ViewerBridge.displayError(error)
        }
    }

    private func unlinkROI(_ link: ViewerROILink) {
        guard let selectedIndex else { return }
        project.lesions[selectedIndex].removeViewerROILink(id: link.id)
        project.lesions[selectedIndex].changeNotice = "ROI-Verknüpfung gelöst."
        actionStatus = tr("ROI-Verknüpfung gelöst.")
        chooseSuggestedROI()
    }

    private func goToLegacyROI() {
        guard let selectedIndex else { return }
        do {
            try bridge.goToLegacyLinkedROI(in: project.lesions[selectedIndex])
            actionStatus = tr("Aktuelle Viewer-Position übernommen.")
        } catch {
            actionStatus = "Fehler: " + ViewerBridge.displayError(error)
        }
    }

    private func unlinkLegacyROI() {
        guard let selectedIndex else { return }
        project.lesions[selectedIndex].clearLegacyViewerROILink()
        actionStatus = tr("ROI-Verknüpfung gelöst.")
    }
}
