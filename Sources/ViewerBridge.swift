import CoreGraphics
import Foundation
import Observation
import IsiXPluginKit

struct ViewerROIItem: Identifiable, Equatable {
    let id: String
    let name: String
    let kind: String
    let slice: Int
    let phase: Int
    let isSelected: Bool

    var displayName: String {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Unbenannte ROI" : name
        return "\(title) · \(kind) · Schicht \(slice + 1)"
    }
}

struct ViewerLinkSnapshot: Equatable {
    let roiID: String
    let roiName: String
    let viewerID: String
    let seriesInstanceUID: String?
    let sopInstanceUID: String?
    let slice: Int
    let phase: Int
    let seriesNumber: Int?
    let instanceNumber: Int?
}

struct ViewerStudyInfo: Identifiable, Equatable {
    let studyInstanceUID: String
    let patientID: String?
    let patientName: String?
    let patientBirthDate: Date?
    let studyDate: Date?
    let studyDescription: String?
    let hasDatabaseReport: Bool
    let hasReporterProject: Bool

    var id: String { studyInstanceUID }
}

enum ViewerBridgeError: LocalizedError {
    case noViewer
    case roiUnavailable
    case seriesMismatch
    case seriesUnavailable

    var errorDescription: String? {
        switch self {
        case .noViewer: return "Kein verbundener IsiX-Viewer verfügbar."
        case .roiUnavailable: return "Die ausgewählte ROI ist auf der aktuellen Schicht nicht mehr verfügbar."
        case .seriesMismatch: return "Die verknüpfte ROI gehört zu einer anderen Serie. Bitte diese Serie zuerst im IsiX-Viewer öffnen."
        case .seriesUnavailable: return "Die gespeicherte Serie konnte in der lokalen IsiX-Datenbank nicht geöffnet werden."
        }
    }
}

@MainActor
@Observable
final class ViewerBridge {
    @ObservationIgnored private let context: IsiXPluginContext
    @ObservationIgnored private var viewer: IsiXViewer?
    @ObservationIgnored private var roiHandles: [String: IsiXROIID] = [:]

    private(set) var isConnected = false
    private(set) var viewerID: String?
    private(set) var studyInstanceUID: String?
    private(set) var seriesInstanceUID: String?
    private(set) var sopInstanceUID: String?
    private(set) var seriesDescription: String?
    private(set) var modality: String?
    private(set) var seriesNumber: Int?
    private(set) var instanceNumber: Int?
    private(set) var currentSlice: Int?
    private(set) var currentPhase: Int?
    private(set) var sliceCount: Int?
    private(set) var phaseCount: Int?
    private(set) var rois: [ViewerROIItem] = []
    private(set) var errorMessage: String?
    private(set) var currentStudyInfo: ViewerStudyInfo?
    private(set) var priorStudies: [ViewerStudyInfo] = []
    private(set) var priorLookupMessage: String?

    init(context: IsiXPluginContext) {
        self.context = context
    }

    static func displayError(_ error: Error) -> String {
        (error as? ViewerBridgeError)?.errorDescription ?? "IsiX-Vorgang fehlgeschlagen."
    }

    func connect(_ viewer: IsiXViewer) {
        self.viewer = viewer
        viewerID = viewer.id.description
        refresh()
    }

    func handle(_ event: IsiXEvent) {
        switch event {
        case .sliceChanged(let id, _), .roiChanged(let id, _, _):
            if id.description == viewerID { refresh() }
        case .viewerWillClose(let id):
            if id.description == viewerID { disconnect() }
        case .viewerOpened, .imagesAdded:
            break
        @unknown default:
            break
        }
    }

    func refresh() {
        guard let viewer, viewer.isOpen else {
            disconnect()
            return
        }

        do {
            let series = try viewer.series()
            let position = try viewer.currentPosition()
            let attributes = try viewer.attributes()
            let currentROIs = try viewer.rois()

            isConnected = true
            viewerID = viewer.id.description
            studyInstanceUID = attributes.studyInstanceUID ?? series.studyInstanceUID
            seriesInstanceUID = attributes.seriesInstanceUID ?? series.seriesInstanceUID
            sopInstanceUID = attributes.sopInstanceUID
            seriesDescription = series.seriesDescription
            modality = series.modality ?? attributes.modality
            currentSlice = position.slice
            currentPhase = position.phase
            sliceCount = series.sliceCount
            phaseCount = series.phaseCount
            roiHandles = Dictionary(uniqueKeysWithValues: currentROIs.map { ($0.id.description, $0.id) })
            rois = currentROIs.map { roi in
                ViewerROIItem(
                    id: roi.id.description,
                    name: roi.name,
                    kind: Self.name(for: roi.kind),
                    slice: roi.slice,
                    phase: roi.phase,
                    isSelected: roi.isSelected
                )
            }
            .sorted { lhs, rhs in
                if lhs.isSelected != rhs.isSelected { return lhs.isSelected && !rhs.isSelected }
                return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
            }
            refreshDatabaseNumbers()
            refreshStudyContext()
            errorMessage = nil
        } catch {
            errorMessage = Self.displayError(error)
            isConnected = false
            rois = []
            roiHandles = [:]
        }
    }

    func selectedROIItem() -> ViewerROIItem? {
        rois.first(where: \.isSelected) ?? rois.first
    }

    func linkSnapshot(for roiID: String) -> ViewerLinkSnapshot? {
        guard let roi = rois.first(where: { $0.id == roiID }), let viewerID else { return nil }
        return ViewerLinkSnapshot(
            roiID: roi.id,
            roiName: roi.name,
            viewerID: viewerID,
            seriesInstanceUID: seriesInstanceUID,
            sopInstanceUID: sopInstanceUID,
            slice: roi.slice,
            phase: roi.phase,
            seriesNumber: seriesNumber,
            instanceNumber: instanceNumber
        )
    }

    func renameROI(_ roiID: String, to name: String) throws {
        guard let viewer, viewer.isOpen else { throw ViewerBridgeError.noViewer }
        guard let handle = roiHandles[roiID] else { throw ViewerBridgeError.roiUnavailable }
        _ = try viewer.updateROI(handle, IsiXROIUpdate(name: name, isSelected: true, showsTextBox: true))
        refresh()
    }

    func reportFields(studyUID: String?, language: ReporterLanguage) -> [String: String] {
        guard let studyUID, !studyUID.isEmpty, studyUID == studyInstanceUID,
              let study = try? context.database().study(withInstanceUID: studyUID),
              study.studyInstanceUID == studyUID else { return [:] }
        func date(_ value: Date?) -> String {
            value?.formatted(.dateTime.day().month().year().locale(language.locale)) ?? ""
        }
        return [
            "patient.name": study.patientName?.replacingOccurrences(of: "^", with: " ") ?? "",
            "patient.birth_date": date(study.patientBirthDate), "patient.id": study.patientID ?? "",
            "patient.sex": study.patientSex ?? "", "study.date": date(study.studyDate),
            "study.description": study.studyDescription ?? "", "study.accession_number": study.accessionNumber ?? "",
            "study.id": study.studyID ?? "", "institution.name": study.institutionName ?? "",
            "referring_physician.name": study.referringPhysician ?? "",
            "performing_physician.name": study.performingPhysician ?? ""
        ]
    }

    func linkStudyReport(_ url: URL, studyUID: String) throws {
        guard studyInstanceUID == studyUID, url.isFileURL,
              url.pathExtension.lowercased() == "pdf", FileManager.default.isReadableFile(atPath: url.path)
        else { throw ViewerBridgeError.seriesMismatch }
        let database = try context.database()
        guard let study = try database.study(withInstanceUID: studyUID), study.studyInstanceUID == studyUID,
              study.report?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false
        else { throw ViewerBridgeError.seriesMismatch }
        _ = try database.updateStudy(studyUID, IsiXStudyUpdate(report: url.path))
    }

    func currentKeyImage(studyUID: String?) -> LesionKeyImage? {
        guard let studyUID, !studyUID.isEmpty,
              let target = try? context.frontmostViewer(), target.isOpen,
              let position = try? target.currentPosition(),
              let attributes = try? target.attributes(slice: position.slice, phase: position.phase),
              attributes.studyInstanceUID == studyUID,
              let series = try? target.series(), let seriesUID = series.seriesInstanceUID, !seriesUID.isEmpty,
              let sopUID = attributes.sopInstanceUID, !sopUID.isEmpty else { return nil }
        let images = try? context.database().images(withSOPInstanceUID: sopUID)
        let instance = images?.first { $0.studyInstanceUID == studyUID && $0.seriesInstanceUID == seriesUID }
        return LesionKeyImage(studyUID: studyUID, seriesUID: seriesUID, sopUID: sopUID,
            slice: position.slice, phase: position.phase, seriesLabel: series.seriesDescription ?? "",
            instanceNumber: instance?.instanceNumber)
    }

    func reportKeyImage(_ link: LesionKeyImage, studyUID: String?) -> ReportROIImage? {
        guard studyUID == link.studyUID, let viewers = try? context.openViewers() else { return nil }
        for target in viewers where target.isOpen {
            guard let series = try? target.series(), series.seriesInstanceUID == link.seriesUID,
                  (0..<series.sliceCount).contains(link.slice), (0..<series.phaseCount).contains(link.phase),
                  let attributes = try? target.attributes(slice: link.slice, phase: link.phase),
                  attributes.studyInstanceUID == link.studyUID, attributes.sopInstanceUID == link.sopUID,
                  let image = try? target.image(slice: link.slice, phase: link.phase),
                  image.attributes.sopInstanceUID == link.sopUID else { continue }
            if let result = Self.keyImageBitmap(image, window: try? target.windowLevel()) { return result }
        }
        return nil
    }

    func goToKeyImage(_ link: LesionKeyImage) throws {
        guard studyInstanceUID == link.studyUID,
              try context.database().images(withSOPInstanceUID: link.sopUID).contains(where: {
                  $0.studyInstanceUID == link.studyUID && $0.seriesInstanceUID == link.seriesUID
              }) else { throw ViewerBridgeError.seriesMismatch }
        let target = try viewerForNavigation(seriesInstanceUID: link.seriesUID)
        let attributes = try target.attributes(slice: link.slice, phase: link.phase)
        guard attributes.studyInstanceUID == link.studyUID, attributes.sopInstanceUID == link.sopUID
        else { throw ViewerBridgeError.seriesMismatch }
        try target.setCurrentPhase(link.phase)
        try target.setCurrentSlice(link.slice)
        refresh()
    }

    private static func keyImageBitmap(_ image: IsiXImage, window: IsiXWindowLevel?) -> ReportROIImage? {
        let data: Data, width: Int, height: Int, channels: Int
        switch image.pixels {
        case .rgba8(let pixels):
            guard pixels.channels == 4, (1...8192).contains(pixels.width), (1...8192).contains(pixels.height) else { return nil }
            width = pixels.width; height = pixels.height; channels = 4
            data = Data(pixels.samples)
        case .float32(let pixels):
            guard pixels.channels == 1, (1...8192).contains(pixels.width), (1...8192).contains(pixels.height),
                  let window, window.width.isFinite, window.width > 0, window.center.isFinite else { return nil }
            width = pixels.width; height = pixels.height; channels = 1
            let low = window.center - window.width / 2
            data = Data(pixels.samples.map { sample in
                let normalized = (Double(sample) - low) / window.width
                return normalized.isFinite ? UInt8((min(1, max(0, normalized)) * 255).rounded()) : 0
            })
        @unknown default: return nil
        }
        guard data.count == width * height * channels, let provider = CGDataProvider(data: data as CFData),
              let bitmap = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8 * channels,
                bytesPerRow: width * channels, space: channels == 4 ? CGColorSpaceCreateDeviceRGB() : CGColorSpaceCreateDeviceGray(),
                bitmapInfo: channels == 4 ? CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue) : [],
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        let ratio = image.geometry.columnSpacing / image.geometry.rowSpacing
        let aspect = Double(width) / Double(height) * (ratio.isFinite && ratio > 0 ? ratio : 1)
        return ReportROIImage(pixels: bitmap, outline: [], closed: false, displayAspect: aspect)
    }

    /// Reads the exact linked slice from an already open viewer without changing it.
    func reportROIImage(_ link: ViewerROILink, studyUID: String?) -> ReportROIImage? {
        guard let studyUID, !studyUID.isEmpty,
              let seriesUID = link.seriesInstanceUID, !seriesUID.isEmpty,
              let sopUID = link.sopInstanceUID, !sopUID.isEmpty,
              let viewers = try? context.openViewers() else { return nil }
        for candidate in viewers where candidate.isOpen {
            guard let series = try? candidate.series(), series.seriesInstanceUID == seriesUID,
                  (0..<series.sliceCount).contains(link.slice), (0..<series.phaseCount).contains(link.phase),
                  let attributes = try? candidate.attributes(slice: link.slice, phase: link.phase),
                  attributes.studyInstanceUID == studyUID, attributes.sopInstanceUID == sopUID,
                  let roi = (try? candidate.rois(slice: link.slice, phase: link.phase))?
                    .first(where: { $0.id.description == link.roiID && $0.slice == link.slice && $0.phase == link.phase }),
                  let image = try? candidate.image(slice: link.slice, phase: link.phase),
                  image.attributes.sopInstanceUID == sopUID,
                  let window = try? candidate.windowLevel(),
                  let result = Self.reportCrop(image: image, roi: roi, window: window) else { continue }
            return result
        }
        return nil
    }

    private static func reportCrop(image: IsiXImage, roi: IsiXROI, window: IsiXWindowLevel) -> ReportROIImage? {
        guard let pixels = image.scalarPixels, pixels.width > 0, pixels.height > 0,
              window.width.isFinite, window.width > 0, window.center.isFinite else { return nil }
        let points = roi.points
        guard !points.isEmpty, points.allSatisfy({
            $0.x.isFinite && $0.y.isFinite && $0.x >= -0.5 && $0.y >= -0.5 &&
                $0.x <= Double(pixels.width) - 0.5 && $0.y <= Double(pixels.height) - 0.5
        }) else { return nil }
        let closed: Bool
        switch roi.kind {
        case .polygon: guard points.count >= 3 else { return nil }; closed = true
        case .line, .polyline: guard points.count >= 2 else { return nil }; closed = false
        case .point: guard points.count == 1 else { return nil }; closed = false
        default: return nil
        }
        let minX = points.map(\.x).min() ?? 0
        let maxX = points.map(\.x).max() ?? 0
        let minY = points.map(\.y).min() ?? 0
        let maxY = points.map(\.y).max() ?? 0
        let margin = max(24, max(maxX - minX, maxY - minY) * 0.6)
        let x = Int(max(0, floor(minX - margin)))
        let y = Int(max(0, floor(minY - margin)))
        let width = Int(min(Double(pixels.width), ceil(maxX + margin + 1))) - x
        let height = Int(min(Double(pixels.height), ceil(maxY + margin + 1))) - y
        guard (1...2048).contains(width), (1...2048).contains(height) else { return nil }
        let low = window.center - window.width / 2
        var buffer = Data(count: width * height)
        buffer.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
            for row in 0..<height {
                for col in 0..<width {
                    let normalized = (Double(pixels[col + x, row + y]) - low) / window.width
                    bytes[row * width + col] = normalized.isFinite ? UInt8((min(1, max(0, normalized)) * 255).rounded()) : 0
                }
            }
        }
        guard let provider = CGDataProvider(data: buffer as CFData),
              let bitmap = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8,
                  bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [],
                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        let spacing = image.geometry.columnSpacing / image.geometry.rowSpacing
        let aspect = Double(width) / Double(height) * (spacing.isFinite && spacing > 0 ? spacing : 1)
        return ReportROIImage(pixels: bitmap, outline: points.map {
            CGPoint(x: ($0.x + 0.5 - Double(x)) / Double(width), y: ($0.y + 0.5 - Double(y)) / Double(height))
        }, closed: closed, displayAspect: aspect)
    }

    func goToLinkedROI(_ link: ViewerROILink) throws {
        let targetViewer = try viewerForNavigation(seriesInstanceUID: link.seriesInstanceUID)
        try targetViewer.setCurrentPhase(link.phase)
        try targetViewer.setCurrentSlice(link.slice)
        refresh()
        try selectLinkedROI(id: link.roiID, name: link.roiName)
    }

    func goToLegacyLinkedROI(in lesion: Lesion) throws {
        let targetViewer = try viewerForNavigation(seriesInstanceUID: lesion.linkedSeriesInstanceUID)
        if let phase = lesion.linkedPhase { try targetViewer.setCurrentPhase(phase) }
        if let slice = lesion.linkedSlice { try targetViewer.setCurrentSlice(slice) }
        refresh()
        if let id = lesion.linkedROIID {
            try selectLinkedROI(id: id, name: lesion.linkedROIName ?? "")
        }
    }

    func captureCurrentPosition(in lesion: inout Lesion) {
        if let seriesNumber { lesion.seriesNumber = String(seriesNumber) }
        if let instanceNumber { lesion.imageNumber = String(instanceNumber) }
        lesion.linkedViewerID = viewerID
        lesion.linkedSeriesInstanceUID = seriesInstanceUID
        lesion.linkedSOPInstanceUID = sopInstanceUID
        lesion.linkedSlice = currentSlice
        lesion.linkedPhase = currentPhase
        lesion.changeNotice = "Aktuelle IsiX-Serie und Viewer-Position wurden übernommen."
    }

    func disconnect() {
        isConnected = false
        viewer = nil
        rois = []
        roiHandles = [:]
        currentStudyInfo = nil
        priorStudies = []
        errorMessage = "Der verbundene IsiX-Viewer wurde geschlossen."
    }

    func refreshPriorStudies() {
        refreshStudyContext()
    }

    private func refreshDatabaseNumbers() {
        seriesNumber = nil
        instanceNumber = nil
        do {
            let database = try context.database()
            if let seriesInstanceUID,
               let databaseSeries = try database.series(withInstanceUID: seriesInstanceUID) {
                seriesNumber = databaseSeries.seriesNumber
            }
            if let sopInstanceUID {
                instanceNumber = try database.images(withSOPInstanceUID: sopInstanceUID).first?.instanceNumber
            }
        } catch {
            // Viewer integration remains useful when the image is not present in the local database.
        }
    }

    private func refreshStudyContext() {
        currentStudyInfo = nil
        priorStudies = []
        priorLookupMessage = nil
        guard let studyInstanceUID else {
            priorLookupMessage = "Keine StudyInstanceUID verfügbar; Voraufnahmen können nicht sicher zugeordnet werden."
            return
        }

        do {
            let database = try context.database()
            guard let current = try database.study(withInstanceUID: studyInstanceUID) else {
                priorLookupMessage = "Die aktuelle Studie wurde in der lokalen IsiX-Datenbank nicht gefunden."
                return
            }
            currentStudyInfo = Self.info(from: current)
            guard let patientID = current.patientID?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !patientID.isEmpty else {
                priorLookupMessage = "Keine Patient-ID verfügbar; aus Sicherheitsgründen erfolgt keine automatische Voraufnahmensuche."
                return
            }

            let matches = try database.studies(matching: IsiXStudyQuery(patientID: patientID, limit: 100))
            priorStudies = matches
                .filter { candidate in
                    guard candidate.studyInstanceUID != current.studyInstanceUID else { return false }
                    if let currentBirthDate = current.patientBirthDate {
                        guard let candidateBirthDate = candidate.patientBirthDate,
                              Calendar.current.isDate(currentBirthDate, inSameDayAs: candidateBirthDate) else { return false }
                    }
                    if let currentDate = current.studyDate {
                        guard let candidateDate = candidate.studyDate else { return false }
                        return candidateDate < currentDate
                    }
                    return true
                }
                .map(Self.info(from:))
                .sorted { lhs, rhs in
                    switch (lhs.studyDate, rhs.studyDate) {
                    case let (left?, right?): return left > right
                    case (.some, .none): return true
                    case (.none, .some): return false
                    case (.none, .none): return lhs.studyInstanceUID < rhs.studyInstanceUID
                    }
                }
            if priorStudies.isEmpty {
                priorLookupMessage = "Keine passende Voruntersuchung verfügbar."
            }
        } catch {
            priorLookupMessage = "Voraufnahmensuche nicht möglich."
        }
    }

    private static func info(from study: IsiXStudy) -> ViewerStudyInfo {
        ViewerStudyInfo(
            studyInstanceUID: study.studyInstanceUID,
            patientID: study.patientID,
            patientName: study.patientName,
            patientBirthDate: study.patientBirthDate,
            studyDate: study.studyDate,
            studyDescription: study.studyDescription,
            hasDatabaseReport: !(study.report?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true),
            hasReporterProject: CaseProjectStore.savedProject(studyInstanceUID: study.studyInstanceUID) != nil
        )
    }

    private func viewerForNavigation(seriesInstanceUID targetSeriesUID: String?) throws -> IsiXViewer {
        if let viewer, viewer.isOpen,
           targetSeriesUID == nil || targetSeriesUID == seriesInstanceUID {
            return viewer
        }
        guard let targetSeriesUID else { throw ViewerBridgeError.noViewer }

        if let existing = try context.openViewers().first(where: { candidate in
            (try? candidate.series().seriesInstanceUID) == targetSeriesUID
        }) {
            connect(existing)
            return existing
        }

        let database = try context.database()
        guard try database.series(withInstanceUID: targetSeriesUID) != nil,
              let opened = try database.openViewer(forSeries: targetSeriesUID) else {
            throw ViewerBridgeError.seriesUnavailable
        }
        connect(opened)
        return opened
    }

    private func selectLinkedROI(id: String, name: String) throws {
        guard let viewer, viewer.isOpen else { throw ViewerBridgeError.noViewer }
        let resolvedID: String?
        if roiHandles[id] != nil {
            resolvedID = id
        } else {
            resolvedID = rois.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame })?.id
        }
        guard let resolvedID, let handle = roiHandles[resolvedID] else {
            throw ViewerBridgeError.roiUnavailable
        }
        _ = try viewer.updateROI(handle, IsiXROIUpdate(isSelected: true, showsTextBox: true))
        refresh()
    }

    private static func name(for kind: IsiXROIKind) -> String {
        switch kind {
        case .point: return "Punkt"
        case .line: return "Linie"
        case .rectangle: return "Rechteck"
        case .oval: return "Oval"
        case .polygon: return "Polygon"
        case .polyline: return "Polylinie"
        case .angle: return "Winkel"
        case .text: return "Text"
        case .brush: return "Pinsel"
        case .other: return "Sonstige"
        @unknown default: return "Unbekannt"
        }
    }
}
