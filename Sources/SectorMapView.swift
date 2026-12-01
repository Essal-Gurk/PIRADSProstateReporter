import AppKit
import SwiftUI

private enum MapTool: String, CaseIterable, Identifiable {
    case sector = "Sektoren markieren"
    case contour = "Kontur zeichnen"
    case move = "Kontur verschieben"
    var id: String { rawValue }
}

struct SectorMapSection: View {
    @AppStorage(ReporterLanguage.preferenceKey) private var uiLanguage = ReporterLanguage.de

    private func tr(_ key: String, _ arguments: String...) -> String {
        uiLanguage.text(key, arguments)
    }
    @Binding var lesion: Lesion
    let lesions: [Lesion]
    @Binding var selectedLevel: GlandLevel
    @Binding var hoveredLesionID: UUID?
    let activeLesionID: UUID
    let onSelectLesion: (UUID) -> Void
    let onContourDrawn: ([NormalizedPoint], GlandLevel, [SectorReference]) -> Void
    @State private var tool: MapTool = .sector
    @State private var zoom: CGFloat = 1
    @State private var gestureStartZoom: CGFloat = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            controls
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 18) {
                    ExactReferenceMap(
                        lesion: $lesion,
                        lesions: lesions,
                        selectedLevel: $selectedLevel,
                        hoveredLesionID: $hoveredLesionID,
                        activeLesionID: activeLesionID,
                        tool: tool,
                        onSelectLesion: onSelectLesion,
                        onContourDrawn: onContourDrawn
                    )
                    .frame(width: 618 * zoom, height: 878 * zoom)
                    .gesture(
                        MagnifyGesture()
                            .onChanged { value in zoom = clamped(gestureStartZoom * value.magnification) }
                            .onEnded { _ in gestureStartZoom = zoom }
                    )
                    LesionMapSummary(lesion: lesion)
                        .frame(width: 340, alignment: .leading)
                        .padding(.top, 8)
                }
                .padding(.vertical, 2)
            }
        }
        .padding(8)
        .onChange(of: lesion.level) {
            if let level = lesion.level { selectedLevel = level }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    toolPicker
                    zoomControls
                    contourMenu
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        toolPicker
                        contourMenu
                        Spacer(minLength: 0)
                    }
                    zoomControls
                }
            }
            Text(tr("Klick: Sektoren · Ziehen: Kontur zeichnen oder aktive Kontur verschieben · Aufziehen: Zoom"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Werkzeuge der Sektorenkarte")
    }

    private var toolPicker: some View {
        Picker(tr("Werkzeug"), selection: $tool) {
            ForEach(MapTool.allCases) { Text(tr($0.rawValue)).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(minWidth: 490, idealWidth: 520, maxWidth: 560)
        .accessibilityLabel(tr("Werkzeug"))
        .fixedSize(horizontal: true, vertical: false)
    }

    private var zoomControls: some View {
        HStack(spacing: 8) {
            Button { setZoom(zoom - 0.25) } label: { Image(systemName: "minus.magnifyingglass") }
                .help(tr("Sektorenkarte verkleinern")).disabled(zoom <= 0.75)
            Button { setZoom(zoom + 0.25) } label: { Image(systemName: "plus.magnifyingglass") }
                .help(tr("Sektorenkarte vergrößern")).disabled(zoom >= 2.5)
            Button(tr("Einpassen")) { setZoom(1) }
                .help(tr("Sektorenkarte auf Standardgröße zurücksetzen"))
            Text("\(Int((zoom * 100).rounded())) %")
                .font(.caption.monospacedDigit()).frame(width: 48)
        }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Zoom der Sektorenkarte")
    }

    private var contourMenu: some View {
        Menu(tr("Kontur löschen")) {
            Button(tr("Kontur auf {0} löschen", String(describing: tr(selectedLevel.rawValue))), role: .destructive) {
                lesion.clearContour(at: selectedLevel, notice: "Kontur auf \(selectedLevel.rawValue) samt ihrer automatisch abgeleiteten Sektorzuordnung gelöscht.")
            }
            .disabled(lesion.contour(at: selectedLevel).isEmpty)
            Button(tr("Alle Konturen dieser Läsion löschen"), role: .destructive) {
                lesion.clearContour(notice: "Alle Freihandkonturen samt automatisch abgeleiteten Sektorzuordnungen gelöscht.")
            }
            .disabled(!lesion.hasContour)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func clamped(_ value: CGFloat) -> CGFloat { min(2.5, max(0.75, value)) }
    private func setZoom(_ value: CGFloat) {
        withAnimation(.easeInOut(duration: 0.18)) { zoom = clamped(value) }
        gestureStartZoom = clamped(value)
    }
}

private struct ExactReferenceMap: View {
    @AppStorage(ReporterLanguage.preferenceKey) private var uiLanguage = ReporterLanguage.de
    @Binding var lesion: Lesion
    let lesions: [Lesion]
    @Binding var selectedLevel: GlandLevel
    @Binding var hoveredLesionID: UUID?
    let activeLesionID: UUID
    let tool: MapTool
    let onSelectLesion: (UUID) -> Void
    let onContourDrawn: ([NormalizedPoint], GlandLevel, [SectorReference]) -> Void
    private func overlayFrame(for level: GlandLevel, in size: CGSize) -> CGRect {
        let frame = SectorGeometry.frame(for: level)
        let box = SectorGeometry.viewBox
        return CGRect(
            x: (frame.minX - box.minX) / box.width * size.width,
            y: (frame.minY - box.minY) / box.height * size.height,
            width: frame.width / box.width * size.width,
            height: frame.height / box.height * size.height
        )
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack(alignment: .topLeading) {
                Color.white
                if let image = SectorReferenceAsset.image(for: uiLanguage) {
                    Image(nsImage: image).resizable().interpolation(.high)
                        .frame(width: size.width, height: size.height)
                        .accessibilityLabel("Vektorisierte PI-RADS-Prostatazeichnung")
                    ForEach(GlandLevel.allCases) { level in
                        let frame = overlayFrame(for: level, in: size)
                        InteractiveAxialOverlay(
                            lesion: $lesion,
                            lesions: lesions,
                            hoveredLesionID: $hoveredLesionID,
                            activeLesionID: activeLesionID,
                            level: level,
                            tool: tool,
                            isActiveLevel: selectedLevel == level,
                            onInteraction: { selectedLevel = level },
                            onSelectLesion: onSelectLesion,
                            onContourDrawn: onContourDrawn
                        )
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
                    }
                } else {
                    ContentUnavailableView(uiLanguage.text("Referenzzeichnung fehlt"), systemImage: "photo.badge.exclamationmark")
                        .frame(width: size.width, height: size.height)
                }
            }
            .clipShape(.rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.35)))
        }
        .aspectRatio(544 / 774, contentMode: .fit)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Prostataübersicht mit sagittalen Zeichnungen und drei axialen Sektorkarten")
    }
}

private struct InteractiveAxialOverlay: View {
    @Binding var lesion: Lesion
    let lesions: [Lesion]
    @Binding var hoveredLesionID: UUID?
    let activeLesionID: UUID
    let level: GlandLevel
    let tool: MapTool
    let isActiveLevel: Bool
    let onInteraction: () -> Void
    let onSelectLesion: (UUID) -> Void
    let onContourDrawn: ([NormalizedPoint], GlandLevel, [SectorReference]) -> Void
    @State private var draftContour: [NormalizedPoint] = []
    @State private var moveStartContour: [NormalizedPoint] = []
    @State private var movePreview: [NormalizedPoint] = []
    private var regions: [SectorRegion] { SectorGeometry.regions(for: level) }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                sectorButtons
                ForEach(Array(lesions.enumerated()), id: \.element.id) { index, item in
                    lesionOverlay(item, number: index + 1, size: proxy.size)
                }
                if !draftContour.isEmpty {
                    ContourShape(points: draftContour)
                        .stroke(.black.opacity(0.65), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                        .overlay(ContourShape(points: draftContour).stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round)))
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                drawGesture(in: proxy.size),
                including: tool == .contour ? .all : .none
            )
            .highPriorityGesture(
                moveGesture(in: proxy.size),
                including: tool == .move ? .all : .none
            )
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(isActiveLevel ? Color.primary.opacity(0.7) : .clear, style: StrokeStyle(lineWidth: 2, dash: [5, 4])))
        }
        .onChange(of: lesion.id) { resetTransientContours() }
        .onChange(of: tool) { resetTransientContours() }
    }

    private var sectorButtons: some View {
        ForEach(regions) { region in
            let shape = NormalizedPolygonShape(points: region.polygon)
            Button {
                onInteraction()
                lesion.toggleSector(region.reference)
            } label: {
                shape
                    .fill(lesion.allAffectedSectors.contains(region.reference) ? Color.primary.opacity(0.10) : .clear)
                    .overlay(shape.stroke(lesion.allAffectedSectors.contains(region.reference) ? Color.primary.opacity(0.75) : .clear, lineWidth: 2))
            }
            .buttonStyle(.plain).contentShape(shape).disabled(tool != .sector)
            .accessibilityLabel("\(region.reference.code), \(region.reference.level.rawValue), Patient \(region.reference.side.rawValue)")
            .accessibilityHint("Fügt diesen Sektor zur Ausdehnung der aktiven Läsion hinzu oder entfernt ihn")
        }
    }

    @ViewBuilder
    private func lesionOverlay(_ item: Lesion, number: Int, size: CGSize) -> some View {
        let storedPoints = item.contour(at: level)
        let points = item.id == activeLesionID && !movePreview.isEmpty ? movePreview : storedPoints
        if points.count >= 3 {
            let shape = ContourShape(points: points)
            let hovered = hoveredLesionID == item.id
            shape
                .fill(Color.pirads(item.pirads).opacity(0.30))
                .overlay(shape.stroke(.black.opacity(hovered ? 0.8 : 0.35), style: StrokeStyle(lineWidth: hovered ? 9 : 5, lineJoin: .round)))
                .overlay(shape.stroke(Color.pirads(item.pirads), style: StrokeStyle(lineWidth: 3, lineJoin: .round)))
                .overlay(shape.stroke(item.id == activeLesionID ? Color.primary.opacity(0.8) : .clear, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])))
                .overlay(shape.stroke(hovered ? Color.white : .clear, style: StrokeStyle(lineWidth: 5, lineJoin: .round)))
                .contentShape(shape)
                .allowsHitTesting(true)
                .onHover { inside in updateHover(inside, id: item.id) }
                .onTapGesture { onSelectLesion(item.id) }
                .accessibilityLabel("Kontur Läsion \(number), PI-RADS \(item.pirads.map(String.init) ?? "nicht bestimmt")")
        } else {
            let hovered = hoveredLesionID == item.id
            let references = item.allAffectedSectors.filter { $0.level == level }
            if !references.isEmpty {
                ZStack {
                    ForEach(references) { reference in
                        if let region = regions.first(where: { $0.reference == reference }) {
                            let shape = NormalizedPolygonShape(points: region.polygon)
                            shape
                                .fill(Color.pirads(item.pirads).opacity(0.15))
                                .overlay(shape.stroke(Color.pirads(item.pirads), lineWidth: 2.5))
                                .overlay(shape.stroke(item.id == activeLesionID ? Color.primary.opacity(0.8) : .clear, style: StrokeStyle(lineWidth: 1.3, dash: [4, 3])))
                                .overlay(shape.stroke(hovered ? Color.white : .clear, lineWidth: 4))
                                .contentShape(shape)
                                .allowsHitTesting(true)
                                .onHover { inside in updateHover(inside, id: item.id) }
                                .onTapGesture {
                                    if tool == .sector && item.id == activeLesionID {
                                        onInteraction()
                                        lesion.toggleSector(reference)
                                    } else {
                                        onSelectLesion(item.id)
                                    }
                                }
                        }
                    }
                    if let marker = markerPoint(for: item, size: size) {
                        ZStack {
                            Circle().fill(Color.pirads(item.pirads))
                                .overlay(Circle().stroke(hovered ? Color.white : Color.black.opacity(0.55), lineWidth: hovered ? 4 : 1.5))
                            Text("\(number)").font(.caption2.bold()).foregroundStyle(.white).shadow(radius: 1)
                        }
                        .frame(width: hovered ? 27 : 23, height: hovered ? 27 : 23)
                        .position(marker)
                        .allowsHitTesting(false)
                    }
                }
            }
        }
    }

    private func updateHover(_ inside: Bool, id: UUID) {
        if inside { hoveredLesionID = id }
        else if hoveredLesionID == id { hoveredLesionID = nil }
    }

    private func markerPoint(for item: Lesion, size: CGSize) -> CGPoint? {
        guard let reference = item.allAffectedSectors.first(where: { $0.level == level }),
              let region = regions.first(where: { $0.reference == reference }) else { return nil }
        return CGPoint(x: region.centroid.x * size.width, y: region.centroid.y * size.height)
    }

    private func drawGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                onInteraction()
                let point = NormalizedPoint(x: min(1, max(0, value.location.x / size.width)), y: min(1, max(0, value.location.y / size.height)))
                if let last = draftContour.last, hypot(point.x - last.x, point.y - last.y) < 0.006 { return }
                draftContour.append(point)
            }
            .onEnded { _ in
                let points = SectorGeometry.processedContour(draftContour)
                onContourDrawn(points, level, SectorGeometry.rankedHits(points: points, level: level))
                draftContour = []
            }
    }

    private func moveGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .local)
            .onChanged { value in
                onInteraction()
                if moveStartContour.isEmpty {
                    let existing = lesion.contour(at: level)
                    let start = normalized(value.startLocation, in: size)
                    guard existing.count >= 3,
                          SectorGeometry.polygonContains(start, polygon: existing) else { return }
                    moveStartContour = existing
                    hoveredLesionID = lesion.id
                }
                guard !moveStartContour.isEmpty else { return }
                movePreview = SectorGeometry.translated(
                    moveStartContour,
                    dx: Double(value.translation.width / size.width),
                    dy: Double(value.translation.height / size.height)
                )
            }
            .onEnded { _ in
                guard movePreview.count >= 3 else {
                    moveStartContour = []
                    return
                }
                let moved = movePreview
                lesion.setContour(moved, level: level, hits: SectorGeometry.rankedHits(points: moved, level: level))
                lesion.changeNotice = "Kontur auf \(level.rawValue) verschoben; Lokalisation und Sektorausdehnung wurden neu berechnet."
                moveStartContour = []
                movePreview = []
            }
    }

    private func normalized(_ point: CGPoint, in size: CGSize) -> NormalizedPoint {
        NormalizedPoint(
            x: Double(min(1, max(0, point.x / size.width))),
            y: Double(min(1, max(0, point.y / size.height)))
        )
    }

    private func resetTransientContours() {
        draftContour = []
        moveStartContour = []
        movePreview = []
    }
}

private struct LesionMapSummary: View {
    @AppStorage(ReporterLanguage.preferenceKey) private var uiLanguage = ReporterLanguage.de

    private func tr(_ key: String, _ arguments: String...) -> String {
        uiLanguage.text(key, arguments)
    }
    let lesion: Lesion
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(tr("Radiologische Ansicht"), systemImage: "eye").font(.headline)
            Text(tr("Bild links = Patient rechts (R), Bild rechts = Patient links (L).") + " " +
                 tr("PI-RADS bestimmt die Farbe. Ein weißer Rand zeigt die Mauszuordnung.")).font(.callout)
            Divider()
            LabeledContent(tr("Aktive Läsion"), value: uiLanguage.location(lesion))
            LabeledContent(tr("Ausdehnung")) {
                Text(tr("{0} Sektor(en) · {1} Höhe(n)", String(lesion.extentSectorCount), String(lesion.extentLevelCount)))
            }
            if lesion.extentSectorCount > 0 { Text(uiLanguage.extent(lesion)).font(.caption).textSelection(.enabled) }
            if let warning = lesion.localizationWarning {
                Label(uiLanguage.message(warning), systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
            } else if !lesion.hasContour {
                Text(tr("Sektorklicks markieren die Ausdehnung. Konturen werden separat gezeichnet.")).font(.caption).foregroundStyle(.secondary)
            } else {
                Text(tr("Freihandkontur auf {0} Höhe(n) lokal gespeichert", String(lesion.allLevelExtents.filter(\.hasContour).count))).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct NormalizedPolygonShape: Shape {
    let points: [NormalizedPoint]
    func path(in rect: CGRect) -> Path {
        var path = Path(); guard let first = points.first else { return path }
        path.move(to: CGPoint(x: first.x * rect.width, y: first.y * rect.height))
        for point in points.dropFirst() { path.addLine(to: CGPoint(x: point.x * rect.width, y: point.y * rect.height)) }
        path.closeSubpath(); return path
    }
}

private struct ContourShape: Shape {
    let points: [NormalizedPoint]
    func path(in rect: CGRect) -> Path {
        var path = Path(); guard let first = points.first else { return path }
        path.move(to: CGPoint(x: first.x * rect.width, y: first.y * rect.height))
        for point in points.dropFirst() { path.addLine(to: CGPoint(x: point.x * rect.width, y: point.y * rect.height)) }
        if points.count >= 3 { path.closeSubpath() }; return path
    }
}
