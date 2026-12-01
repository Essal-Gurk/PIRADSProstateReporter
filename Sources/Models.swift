import Foundation

enum ProstateZone: String, CaseIterable, Codable, Identifiable {
    case pz = "Periphere Zone (PZ)"
    case tz = "Transitionszone (TZ)"
    case asZone = "Anteriores fibromuskuläres Stroma (AS)"
    case cz = "Zentrale Zone (CZ)"

    var id: String { rawValue }

    var abbreviation: String {
        switch self {
        case .pz: return "PZ"
        case .tz: return "TZ"
        case .asZone: return "AS"
        case .cz: return "CZ"
        }
    }
}

enum DCEStatus: String, CaseIterable, Codable, Identifiable {
    case negative = "Negativ"
    case positive = "Positiv"
    case unavailable = "Nicht beurteilbar / nicht erfolgt"
    var id: String { rawValue }
}

enum GlandLevel: String, CaseIterable, Codable, Identifiable {
    case base = "Basis"
    case mid = "Mitte"
    case apex = "Apex"

    var id: String { rawValue }
    var locationWord: String {
        switch self {
        case .base: return "basal"
        case .mid: return "mittig"
        case .apex: return "apikal"
        }
    }
}

enum PatientSide: String, CaseIterable, Codable, Identifiable {
    case right = "rechts"
    case left = "links"
    var id: String { rawValue }
}

enum LocalizationSource: String, Codable {
    case text
    case structured
    case sectorMap
    case freehand
}

enum ROISequenceType: String, CaseIterable, Codable, Identifiable {
    case t2 = "T2"
    case b1600 = "b1600"
    case adc = "ADC"
    case dwi = "DWI"
    case dce = "DCE"

    var id: String { rawValue }

    var explanation: String {
        switch self {
        case .t2: return "T2-gewichtete Referenz-ROI"
        case .b1600: return "Diffusions-ROI im hohen b-Wert (b1600)"
        case .adc: return "Korrespondierende ROI in der ADC-Karte"
        case .dwi: return "Referenz-ROI in einer weiteren Diffusionsserie"
        case .dce: return "Korrespondierende ROI in der dynamischen Kontrastmittelserie"
        }
    }

    var nameCode: String { rawValue.lowercased() }

    static func detect(in text: String) -> ROISequenceType? {
        let tokens = Set(ROINameAssignment.normalizedTokens(text))
        if tokens.contains("b1600") || tokens.contains("b1600s") { return .b1600 }
        if tokens.contains("adc") { return .adc }
        if tokens.contains("dce") || tokens.contains("km") { return .dce }
        if tokens.contains("dwi") || tokens.contains("diffusion") { return .dwi }
        if tokens.contains("t2") || tokens.contains("t2w") { return .t2 }
        return nil
    }
}

enum ROIOrientation: String, CaseIterable, Codable, Identifiable {
    case transverse = "tra"
    case sagittal = "sag"
    case coronal = "cor"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .transverse: return "transversal"
        case .sagittal: return "sagittal"
        case .coronal: return "koronar"
        }
    }

    static func detect(in text: String) -> ROIOrientation? {
        let tokens = Set(ROINameAssignment.normalizedTokens(text))
        if !tokens.isDisjoint(with: ["tra", "trans", "transversal", "transverse", "ax", "axial"]) { return .transverse }
        if !tokens.isDisjoint(with: ["sag", "sagittal", "sagittale"]) { return .sagittal }
        if !tokens.isDisjoint(with: ["cor", "kor", "coronal", "koronar"]) { return .coronal }
        return nil
    }
}

struct ROINameAssignment: Equatable {
    var lesionNumber: Int
    var sequence: ROISequenceType
    var orientation: ROIOrientation
    var anatomy: AnatomyAssignment? = nil

    var canonicalName: String {
        "lesion\(lesionNumber)_\(sequence.nameCode)_\(orientation.rawValue)"
    }

    static func parse(_ text: String) -> ROINameAssignment? {
        let tokens = normalizedTokens(text)
        guard let sequence = ROISequenceType.detect(in: text),
              let orientation = ROIOrientation.detect(in: text) else { return nil }

        var lesionNumber: Int?
        for (index, token) in tokens.enumerated() {
            for prefix in ["lesion", "lasion"] {
                if token.hasPrefix(prefix), let value = Int(token.dropFirst(prefix.count)) {
                    lesionNumber = value
                } else if token == prefix, tokens.indices.contains(index + 1), let value = Int(tokens[index + 1]) {
                    lesionNumber = value
                }
            }
        }
        guard let lesionNumber, (1...4).contains(lesionNumber) else { return nil }
        let detectedAnatomy = Lesion.detectAnatomy(in: text)
        return ROINameAssignment(
            lesionNumber: lesionNumber,
            sequence: sequence,
            orientation: orientation,
            anatomy: detectedAnatomy.isPrecise ? detectedAnatomy : nil
        )
    }

    static func normalizedTokens(_ text: String) -> [String] {
        let folded = text
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "de_DE"))
            .lowercased()
        let normalized = folded.replacingOccurrences(of: #"[^a-z0-9]+"#, with: " ", options: .regularExpression)
        return normalized.split(separator: " ").map(String.init)
    }
}

enum ROIAnatomyApplicationResult: Equatable {
    case applied(String)
    case alreadyMatches(String)
    case conflict(existing: String, proposed: String)
}

struct ViewerROILink: Codable, Equatable {
    var roiID: String
    var roiName: String
    var viewerID: String
    var seriesInstanceUID: String?
    var sopInstanceUID: String?
    var slice: Int
    var phase: Int
    var seriesNumber: Int?
    var instanceNumber: Int?
    /// Optional for backward-compatible decoding of v0.61 links.
    var sequence: ROISequenceType? = nil
    /// Optional for backward-compatible decoding of v0.61 links.
    var orientation: ROIOrientation? = nil

    var id: String { "\(seriesKey)|\(roiID)" }
    var seriesKey: String { seriesInstanceUID ?? "viewer:\(viewerID)" }
    var compactLabel: String {
        let sequenceText = sequence?.rawValue ?? "Sequenz?"
        let orientationText = orientation?.rawValue ?? "Orientierung?"
        return "\(sequenceText) \(orientationText)"
    }
}

struct NormalizedPoint: Codable, Equatable, Hashable {
    var x: Double
    var y: Double
}

struct SectorReference: Codable, Equatable, Hashable, Identifiable {
    var level: GlandLevel
    var side: PatientSide
    var code: String
    var id: String { "\(level.rawValue)-\(side.rawValue)-\(code)" }

    var shortDescription: String {
        "\(code) \(level.locationWord) \(side.rawValue)"
    }
}

struct AnatomyAssignment: Equatable {
    var zone: ProstateZone?
    var sector: String?
    var level: GlandLevel?
    var side: PatientSide?
    var warning: String?

    var isPrecise: Bool {
        zone != nil && sector != nil && level != nil && side != nil && warning == nil
    }
}

struct LesionLevelExtent: Identifiable, Codable, Equatable {
    var level: GlandLevel
    var sectors: [SectorReference]
    var contour: [NormalizedPoint]

    var id: GlandLevel { level }
    var hasContour: Bool { contour.count >= 3 }
}

enum PriorLesionStatus: String, CaseIterable, Codable, Identifiable {
    case pending = "Aktuelle Bewertung ausstehend"
    case confirmed = "Entsprechung bestätigt"
    case notVisible = "Aktuell nicht mehr nachweisbar"
    case uncertain = "Nicht sicher zuordenbar"

    var id: String { rawValue }
}

struct PriorLesionReference: Identifiable, Codable, Equatable {
    var sourceStudyInstanceUID: String
    var sourceStudyDate: Date?
    var sourceLesionID: UUID
    var sourceLesionNumber: Int
    var location: String
    var zone: ProstateZone?
    var piradsCriteriaZone: ProstateZone?
    var sector: String
    var level: GlandLevel?
    var side: PatientSide?
    var affectedSectors: [SectorReference]
    var diameter: String
    var t2Score: Int?
    var dwiScore: Int?
    var dce: DCEStatus?
    var pirads: Int?
    var epe: Bool

    var id: UUID { sourceLesionID }

    var compactSummary: String {
        let site = location.isEmpty ? "Lokalisation –" : location
        let size = diameter.isEmpty ? "Größe –" : "\(diameter) mm"
        let score = pirads.map { "PI-RADS \($0)" } ?? "PI-RADS –"
        return "\(site) · \(size) · \(score)"
    }
}

struct PriorStudySnapshot: Identifiable, Codable, Equatable {
    var studyInstanceUID: String
    var studyDate: Date?
    var studyDescription: String?
    var lesions: [PriorLesionReference]

    var id: String { studyInstanceUID }
}

struct LesionKeyImage: Codable, Equatable {
    let studyUID: String
    let seriesUID: String
    let sopUID: String
    let slice: Int
    let phase: Int
    let seriesLabel: String
    let instanceNumber: Int?
}

struct Lesion: Identifiable, Codable, Equatable {
    var id = UUID()
    var location = ""
    var zone: ProstateZone?
    /// Zone whose PI-RADS criteria are applied. This is normally identical to
    /// `zone`, but can record a PZ/TZ origin for a lesion located in AS or CZ.
    var piradsCriteriaZone: ProstateZone?
    var sector = ""
    var level: GlandLevel?
    var side: PatientSide?
    var diameter = ""
    var t2Score: Int?
    var dwiScore: Int?
    var dce: DCEStatus?
    var seriesNumber = ""
    var imageNumber = ""
    var manualPIRADS = false
    var manualScore: Int?
    var epe = false
    var contour: [NormalizedPoint] = []
    var contourLevel: GlandLevel?
    var affectedSectors: [SectorReference] = []
    /// Dynamic v0.7 extent storage. Optional so all earlier projects decode
    /// without a custom decoder; migration runs when the project is loaded.
    var levelExtents: [LesionLevelExtent]?
    var localizationSource: LocalizationSource = .text
    var localizationWarning: String?
    var changeNotice: String?
    var linkedROIID: String?
    var linkedROIName: String?
    var linkedViewerID: String?
    var linkedSeriesInstanceUID: String?
    var linkedSOPInstanceUID: String?
    var linkedSlice: Int?
    var linkedPhase: Int?
    var keyImage: LesionKeyImage?
    /// Optional so projects saved by v0.6 decode without a custom migration decoder.
    var viewerROILinks: [ROISequenceType: ViewerROILink]?
    /// Dynamic v0.62 storage. Optional so v0.61 projects decode without a custom decoder.
    var dynamicViewerROILinks: [ViewerROILink]?
    /// Optional v0.80 provenance; current scores and measurements remain separate.
    var priorReference: PriorLesionReference?
    var priorStatus: PriorLesionStatus?

    var hasMeaningfulData: Bool {
        !location.isEmpty || zone != nil || !sector.isEmpty || !diameter.isEmpty ||
            t2Score != nil || dwiScore != nil || dce != nil || !seriesNumber.isEmpty ||
            !imageNumber.isEmpty || manualPIRADS || manualScore != nil || epe ||
            hasContour || hasViewerROI || keyImage != nil || priorReference != nil
    }

    var allLevelExtents: [LesionLevelExtent] {
        if let levelExtents { return Self.sortedExtents(levelExtents) }

        var legacyByLevel: [GlandLevel: LesionLevelExtent] = [:]
        for reference in affectedSectors {
            var extent = legacyByLevel[reference.level] ?? LesionLevelExtent(level: reference.level, sectors: [], contour: [])
            if !extent.sectors.contains(reference) { extent.sectors.append(reference) }
            legacyByLevel[reference.level] = extent
        }
        if let contourLevel, contour.count >= 3 {
            var extent = legacyByLevel[contourLevel] ?? LesionLevelExtent(level: contourLevel, sectors: [], contour: [])
            extent.contour = contour
            legacyByLevel[contourLevel] = extent
        } else if let level, let side, !sector.isEmpty, legacyByLevel[level] == nil {
            let reference = SectorReference(level: level, side: side, code: sector)
            legacyByLevel[level] = LesionLevelExtent(level: level, sectors: [reference], contour: [])
        }
        return Self.sortedExtents(Array(legacyByLevel.values))
    }

    var allAffectedSectors: [SectorReference] {
        Self.deduplicatedSectors(allLevelExtents.flatMap(\.sectors))
    }

    var hasContour: Bool { allLevelExtents.contains(where: \.hasContour) }
    var extentLevelCount: Int { allLevelExtents.filter { !$0.sectors.isEmpty || $0.hasContour }.count }
    var extentSectorCount: Int { allAffectedSectors.count }

    var extentSummary: String {
        let descriptions = allAffectedSectors.map(\.shortDescription)
        return descriptions.isEmpty ? "–" : descriptions.joined(separator: " · ")
    }

    func extent(for level: GlandLevel) -> LesionLevelExtent? {
        allLevelExtents.first(where: { $0.level == level })
    }

    func contour(at level: GlandLevel) -> [NormalizedPoint] {
        extent(for: level)?.contour ?? []
    }

    var hasViewerROI: Bool { viewerROILinkCount > 0 || linkedROIID != nil }
    var viewerROILinkCount: Int { allViewerROILinks.count }

    var allViewerROILinks: [ViewerROILink] {
        if let dynamicViewerROILinks { return dynamicViewerROILinks }
        return (viewerROILinks ?? [:]).map { sequence, storedLink in
            var link = storedLink
            if link.sequence == nil { link.sequence = sequence }
            return link
        }
        .sorted { $0.compactLabel.localizedStandardCompare($1.compactLabel) == .orderedAscending }
    }

    func viewerROILink(for sequence: ROISequenceType) -> ViewerROILink? {
        allViewerROILinks.first(where: { $0.sequence == sequence })
    }

    func viewerROILink(inSeries seriesKey: String) -> ViewerROILink? {
        allViewerROILinks.first(where: { $0.seriesKey == seriesKey })
    }

    mutating func setViewerROILink(_ link: ViewerROILink, for sequence: ROISequenceType) {
        var updated = link
        updated.sequence = sequence
        upsertViewerROILink(updated)
        if linkedROIID == link.roiID { clearLegacyViewerROILink() }
    }

    mutating func removeViewerROILink(for sequence: ROISequenceType) {
        migrateViewerROILinks()
        if dynamicViewerROILinks == nil { dynamicViewerROILinks = [] }
        dynamicViewerROILinks?.removeAll(where: { $0.sequence == sequence })
    }

    @discardableResult
    mutating func upsertViewerROILink(_ link: ViewerROILink) -> ViewerROILink? {
        migrateViewerROILinks()
        if dynamicViewerROILinks == nil { dynamicViewerROILinks = [] }
        let replaced = dynamicViewerROILinks?.first(where: { $0.seriesKey == link.seriesKey })
        dynamicViewerROILinks?.removeAll(where: { $0.seriesKey == link.seriesKey || $0.id == link.id })
        dynamicViewerROILinks?.append(link)
        dynamicViewerROILinks?.sort {
            $0.compactLabel.localizedStandardCompare($1.compactLabel) == .orderedAscending
        }
        if linkedROIID == link.roiID { clearLegacyViewerROILink() }
        return replaced
    }

    mutating func removeViewerROILink(id: String) {
        migrateViewerROILinks()
        if dynamicViewerROILinks == nil { dynamicViewerROILinks = [] }
        dynamicViewerROILinks?.removeAll(where: { $0.id == id })
    }

    mutating func migrateViewerROILinks() {
        guard dynamicViewerROILinks == nil, viewerROILinks != nil else { return }
        dynamicViewerROILinks = allViewerROILinks
        viewerROILinks = nil
    }

    mutating func clearLegacyViewerROILink() {
        linkedROIID = nil
        linkedROIName = nil
        linkedViewerID = nil
        linkedSeriesInstanceUID = nil
        linkedSOPInstanceUID = nil
        linkedSlice = nil
        linkedPhase = nil
    }

    var effectivePIRADSCriteriaZone: ProstateZone? {
        if piradsCriteriaZone == .pz || piradsCriteriaZone == .tz { return piradsCriteriaZone }
        if zone == .pz || zone == .tz { return zone }
        return nil
    }

    var calculatedPIRADS: Int? {
        guard let criteriaZone = effectivePIRADSCriteriaZone else { return nil }
        switch criteriaZone {
        case .pz:
            guard let dwiScore else { return nil }
            if dwiScore == 3 {
                guard let dce, dce != .unavailable else { return nil }
                return dce == .positive ? 4 : 3
            }
            return dwiScore
        case .tz:
            guard let t2Score else { return nil }
            if t2Score == 2 {
                guard let dwiScore else { return nil }
                return dwiScore >= 4 ? 3 : 2
            }
            if t2Score == 3 {
                guard let dwiScore else { return nil }
                return dwiScore == 5 ? 4 : 3
            }
            return t2Score
        case .asZone, .cz:
            return nil
        }
    }

    var pirads: Int? { manualPIRADS ? manualScore : calculatedPIRADS }

    var manualDiscrepancy: Bool {
        guard manualPIRADS, let manualScore, let calculatedPIRADS else { return false }
        return manualScore != calculatedPIRADS
    }

    var discrepancyMessage: String? {
        guard manualDiscrepancy, let calculatedPIRADS else { return nil }
        return "Wert sollte nach den eingegebenen Sequenzscores PI-RADS \(calculatedPIRADS) entsprechen. Bitte Sequenzscores, Größe und Morphologie prüfen."
    }

    var warnings: [String] {
        var result: [String] = []
        if let localizationWarning { result.append(localizationWarning) }
        if zone == nil { result.append("Zone nicht angegeben oder im Lokalisationsfeld nicht eindeutig erkennbar.") }
        if (zone == .asZone || zone == .cz) && effectivePIRADSCriteriaZone == nil {
            result.append("AS/CZ: Keine automatische PI-RADS-Kategorie. Ursprungszone (PZ/TZ) anhand der Bildmorphologie festlegen und bei Bedarf die Kategorie manuell vergeben.")
        }
        if t2Score == nil { result.append("T2-Score nicht angegeben.") }
        if dwiScore == nil { result.append("DWI-Score nicht angegeben.") }
        if effectivePIRADSCriteriaZone == .pz && dwiScore == 3 && (dce == nil || dce == .unavailable) {
            result.append("DCE für die Bewertung einer PZ-Läsion mit DWI-Score 3 nicht ausreichend angegeben.")
        }
        if manualPIRADS && manualScore == nil { result.append("Manueller PI-RADS-Wert nicht angegeben.") }
        if manualPIRADS && calculatedPIRADS == nil {
            result.append("Manueller PI-RADS-Wert nicht vollständig plausibilisierbar; zunächst fehlende Sequenzscores/Zone prüfen.")
        }
        if epe && effectivePIRADSCriteriaZone == .pz && (dwiScore ?? 0) < 5 { result.append("Definite EPE angegeben: DWI-Score und Morphologie auf Score 5 prüfen.") }
        if epe && effectivePIRADSCriteriaZone == .tz && (t2Score ?? 0) < 5 { result.append("Definite EPE angegeben: T2-Score und Morphologie auf Score 5 prüfen.") }
        if let mm = parseNumber(diameter), mm >= 15 {
            if effectivePIRADSCriteriaZone == .pz && dwiScore == 4 { result.append("≥15 mm bei DWI-Score 4: Score-5-Kriterien prüfen.") }
            if effectivePIRADSCriteriaZone == .tz && t2Score == 4 { result.append("≥15 mm bei T2-Score 4: Score-5-Kriterien prüfen.") }
        }
        return result
    }

    mutating func updateLocation(_ newValue: String) {
        if newValue != location && hasContour {
            clearContour(notice: "Die bisherige Freihandkontur wurde entfernt, weil der Lokalisationstext geändert wurde.")
        }
        location = newValue
        let assignment = Self.detectAnatomy(in: newValue)
        zone = assignment.zone
        piradsCriteriaZone = Self.criteriaZone(from: assignment.zone)
        sector = assignment.sector ?? ""
        level = assignment.level
        side = assignment.side
        localizationWarning = assignment.warning
        localizationSource = .text
        resetExtentsFromPrimary()
    }

    mutating func setZone(_ newZone: ProstateZone?) {
        clearContourIfNeeded()
        zone = newZone
        piradsCriteriaZone = Self.criteriaZone(from: newZone)
        if let newZone, !sector.isEmpty, Self.zone(for: sector) != newZone { sector = "" }
        if newZone == nil { sector = "" }
        localizationSource = .structured
        rebuildLocationFromStructuredFields()
        resetExtentsFromPrimary()
    }

    mutating func setSector(_ newSector: String) {
        clearContourIfNeeded()
        sector = newSector
        zone = Self.zone(for: newSector)
        piradsCriteriaZone = Self.criteriaZone(from: zone)
        localizationSource = .structured
        rebuildLocationFromStructuredFields()
        resetExtentsFromPrimary()
    }

    mutating func setLevel(_ newLevel: GlandLevel?) {
        clearContourIfNeeded()
        level = newLevel
        localizationSource = .structured
        rebuildLocationFromStructuredFields()
        resetExtentsFromPrimary()
    }

    mutating func setSide(_ newSide: PatientSide?) {
        clearContourIfNeeded()
        side = newSide
        localizationSource = .structured
        rebuildLocationFromStructuredFields()
        resetExtentsFromPrimary()
    }

    mutating func applyROINameAnatomy(_ anatomy: AnatomyAssignment) -> ROIAnatomyApplicationResult {
        guard let zone = anatomy.zone,
              let sector = anatomy.sector,
              let level = anatomy.level,
              let side = anatomy.side else {
            let proposed = "unvollständige anatomische ROI-Benennung"
            return .conflict(existing: location.isEmpty ? "–" : location, proposed: proposed)
        }

        let proposed = Self.canonicalLocation(sector: sector, level: level, side: side)
        let hasExistingLocalization = !location.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            self.zone != nil || !self.sector.isEmpty || self.level != nil || self.side != nil ||
            !allAffectedSectors.isEmpty || hasContour

        if !hasExistingLocalization {
            let reference = SectorReference(level: level, side: side, code: sector)
            self.zone = zone
            piradsCriteriaZone = Self.criteriaZone(from: zone)
            self.sector = sector
            self.level = level
            self.side = side
            location = proposed
            affectedSectors = [reference]
            levelExtents = [LesionLevelExtent(level: level, sectors: [reference], contour: [])]
            localizationSource = .structured
            localizationWarning = nil
            changeNotice = "Anatomische Lokalisation wurde aus dem ROI-Namen übernommen."
            return .applied(proposed)
        }

        if self.zone == zone, self.sector == sector, self.level == level, self.side == side {
            return .alreadyMatches(proposed)
        }
        return .conflict(existing: location.isEmpty ? "strukturierte Lokalisation vorhanden" : location, proposed: proposed)
    }

    mutating func selectSector(_ reference: SectorReference) {
        clearContourIfNeeded()
        level = reference.level
        side = reference.side
        sector = reference.code
        zone = Self.zone(for: reference.code)
        piradsCriteriaZone = Self.criteriaZone(from: zone)
        affectedSectors = [reference]
        levelExtents = [LesionLevelExtent(level: reference.level, sectors: [reference], contour: [])]
        localizationSource = .sectorMap
        localizationWarning = nil
        location = Self.canonicalLocation(sector: reference.code, level: reference.level, side: reference.side)
    }

    /// Adds or removes a sector without discarding other sectors or levels of
    /// the same lesion. The most recently added sector becomes the leading
    /// localization used by the compact legacy fields and report summary.
    mutating func toggleSector(_ reference: SectorReference) {
        migrateLevelExtents()
        var extents = levelExtents ?? []
        let extentIndex = extents.firstIndex(where: { $0.level == reference.level })
        let wasSelected: Bool

        if let extentIndex {
            wasSelected = extents[extentIndex].sectors.contains(reference)
            if wasSelected {
                extents[extentIndex].sectors.removeAll(where: { $0 == reference })
                if extents[extentIndex].sectors.isEmpty && !extents[extentIndex].hasContour {
                    extents.remove(at: extentIndex)
                }
            } else {
                extents[extentIndex].sectors.append(reference)
            }
        } else {
            wasSelected = false
            extents.append(LesionLevelExtent(level: reference.level, sectors: [reference], contour: []))
        }

        levelExtents = Self.sortedExtents(extents)
        affectedSectors = allAffectedSectors
        localizationSource = .sectorMap

        if !wasSelected {
            applyPrimary(reference)
        } else if level == reference.level && side == reference.side && sector == reference.code {
            if let replacement = allAffectedSectors.first {
                applyPrimary(replacement)
            } else {
                zone = nil
                sector = ""
                level = nil
                side = nil
                location = ""
                localizationWarning = "Keine Sektorausdehnung ausgewählt."
            }
        }

        if allAffectedSectors.count > 1 {
            localizationWarning = "Läsion umfasst mehrere Sektoren beziehungsweise Höhen; der zuletzt hinzugefügte Sektor wird als führend verwendet."
        } else if !allAffectedSectors.isEmpty {
            localizationWarning = nil
        }
    }

    mutating func setContour(_ points: [NormalizedPoint], level: GlandLevel, hits: [SectorReference]) {
        guard points.count >= 3, let dominant = hits.first else {
            localizationWarning = "Kontur konnte keinem Sektor sicher zugeordnet werden. Bitte innerhalb der Sektorkarte neu zeichnen."
            return
        }
        migrateLevelExtents()
        var extents = levelExtents ?? []
        let updated = LesionLevelExtent(level: level, sectors: Self.deduplicatedSectors(hits), contour: points)
        if let index = extents.firstIndex(where: { $0.level == level }) {
            extents[index] = updated
        } else {
            extents.append(updated)
        }
        levelExtents = Self.sortedExtents(extents)
        contour = points
        contourLevel = level
        affectedSectors = allAffectedSectors
        applyPrimary(dominant)
        localizationSource = .freehand
        let spansSeveral = allAffectedSectors.count > 1 || extentLevelCount > 1
        localizationWarning = spansSeveral ? "Läsion übergreift mehrere Sektoren beziehungsweise Höhen; der Sektor mit dem größten Konturanteil der zuletzt bearbeiteten Ebene wird als führend verwendet." : nil
        changeNotice = extentLevelCount > 1 ? "Kontur auf \(extentLevelCount) Höhen dokumentiert." : nil
    }

    mutating func clearContour(notice: String? = nil) {
        migrateLevelExtents()
        if levelExtents == nil { levelExtents = [] }
        if localizationSource == .freehand {
            levelExtents = levelExtents?.compactMap { extent in
                guard extent.hasContour else { return extent }
                return nil
            }
        } else if let indices = levelExtents?.indices {
            for index in indices { levelExtents?[index].contour = [] }
        }
        contour = []
        contourLevel = nil
        refreshLocalizationAfterContourRemoval()
        if let notice { changeNotice = notice }
    }

    mutating func clearContour(at targetLevel: GlandLevel, notice: String? = nil) {
        migrateLevelExtents()
        if let index = levelExtents?.firstIndex(where: { $0.level == targetLevel }) {
            if localizationSource == .freehand, levelExtents?[index].hasContour == true {
                levelExtents?.remove(at: index)
            } else {
                levelExtents?[index].contour = []
            }
        }
        if contourLevel == targetLevel {
            if let replacement = levelExtents?.first(where: \.hasContour) {
                contour = replacement.contour
                contourLevel = replacement.level
            } else {
                contour = []
                contourLevel = nil
            }
        }
        refreshLocalizationAfterContourRemoval()
        if let notice { changeNotice = notice }
    }

    private mutating func refreshLocalizationAfterContourRemoval() {
        affectedSectors = allAffectedSectors
        if let primary = allAffectedSectors.first {
            applyPrimary(primary)
            localizationWarning = allAffectedSectors.count > 1
                ? "Läsion umfasst weiterhin mehrere manuell ausgewählte Sektoren beziehungsweise Höhen."
                : nil
            return
        }
        guard localizationSource == .freehand else { return }
        zone = nil
        piradsCriteriaZone = nil
        sector = ""
        level = nil
        side = nil
        location = ""
        localizationWarning = nil
        localizationSource = .sectorMap
    }

    private mutating func clearContourIfNeeded() {
        if hasContour {
            clearContour(notice: "Die bisherige Freihandkontur wurde entfernt, weil die strukturierte Lokalisation geändert wurde.")
        }
    }

    mutating func migrateLevelExtents() {
        guard levelExtents == nil else { return }
        levelExtents = allLevelExtents
        affectedSectors = allAffectedSectors
    }

    mutating func setPIRADSCriteriaZone(_ newZone: ProstateZone?) {
        piradsCriteriaZone = Self.criteriaZone(from: newZone)
    }

    private static func criteriaZone(from zone: ProstateZone?) -> ProstateZone? {
        zone == .pz || zone == .tz ? zone : nil
    }

    private mutating func applyPrimary(_ reference: SectorReference) {
        level = reference.level
        side = reference.side
        sector = reference.code
        zone = Self.zone(for: reference.code)
        if piradsCriteriaZone == nil || zone == .pz || zone == .tz {
            piradsCriteriaZone = Self.criteriaZone(from: zone)
        }
        location = Self.canonicalLocation(sector: reference.code, level: reference.level, side: reference.side)
    }

    private mutating func resetExtentsFromPrimary() {
        guard let level, let side, !sector.isEmpty else {
            levelExtents = []
            affectedSectors = []
            contour = []
            contourLevel = nil
            return
        }
        let reference = SectorReference(level: level, side: side, code: sector)
        levelExtents = [LesionLevelExtent(level: level, sectors: [reference], contour: [])]
        affectedSectors = [reference]
        contour = []
        contourLevel = nil
    }

    private static func sortedExtents(_ extents: [LesionLevelExtent]) -> [LesionLevelExtent] {
        let order = Dictionary(uniqueKeysWithValues: GlandLevel.allCases.enumerated().map { ($1, $0) })
        return extents.sorted { (order[$0.level] ?? 0) < (order[$1.level] ?? 0) }
    }

    private static func deduplicatedSectors(_ sectors: [SectorReference]) -> [SectorReference] {
        var seen: Set<String> = []
        return sectors.filter { seen.insert($0.id).inserted }
            .sorted { lhs, rhs in
                let levels = Dictionary(uniqueKeysWithValues: GlandLevel.allCases.enumerated().map { ($1, $0) })
                let leftLevel = levels[lhs.level] ?? 0
                let rightLevel = levels[rhs.level] ?? 0
                if leftLevel != rightLevel { return leftLevel < rightLevel }
                if lhs.side != rhs.side { return lhs.side.rawValue < rhs.side.rawValue }
                return lhs.code.localizedStandardCompare(rhs.code) == .orderedAscending
            }
    }

    private mutating func rebuildLocationFromStructuredFields() {
        var parts: [String] = []
        if !sector.isEmpty { parts.append(sector) }
        else if let zone { parts.append(zone.abbreviation) }
        if let level { parts.append(level.locationWord) }
        if let side { parts.append(side.rawValue) }
        location = parts.joined(separator: " ")

        var missing: [String] = []
        if zone == nil { missing.append("Zone") }
        if sector.isEmpty { missing.append("Sektor") }
        if level == nil { missing.append("Ebene") }
        if side == nil { missing.append("Patientenseite") }
        localizationWarning = missing.isEmpty ? nil : "Lokalisation noch nicht eindeutig: \(missing.joined(separator: ", ")) fehlt/fehlen. Es wird keine präzise Kartenmarkierung erzeugt."
    }

    static func canonicalLocation(sector: String, level: GlandLevel, side: PatientSide) -> String {
        "\(sector) \(level.locationWord) \(side.rawValue)"
    }

    static func zone(for sector: String) -> ProstateZone? {
        if sector.hasPrefix("PZ") { return .pz }
        if sector.hasPrefix("TZ") { return .tz }
        if sector == "AS" { return .asZone }
        if sector == "CZ" { return .cz }
        return nil
    }

    static func detectAnatomy(in location: String) -> AnatomyAssignment {
        let trimmed = location.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return AnatomyAssignment() }
        let lower = trimmed
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "de_DE"))
            .lowercased()

        func matches(_ expression: String) -> Bool {
            lower.range(of: expression, options: .regularExpression) != nil
        }

        let codePatterns: [(String, ProstateZone, String)] = [
            (#"\bpzpl\b"#, .pz, "PZpl"),
            (#"\bpzlp\b"#, .pz, "PZpl"),
            (#"\bpzpm\b"#, .pz, "PZpm"),
            (#"\bpzmp\b"#, .pz, "PZpm"),
            (#"\bpza\b"#, .pz, "PZa"),
            (#"\btza\b"#, .tz, "TZa"),
            (#"\btzp\b"#, .tz, "TZp"),
            (#"\b(?:afs|afms|as)\b"#, .asZone, "AS"),
            (#"\bcz\b"#, .cz, "CZ")
        ]
        let codeMatches = codePatterns.filter { matches($0.0) }
        let uniqueCodes = Array(Set(codeMatches.map(\.2)))

        let explicitTZ = matches(#"\b(?:tz|transition(?:al)?\s*zone|transitionszone|ubergangszone)\b"#)
        let explicitPZ = matches(#"\b(?:pz|peripheral\s*zone|periphere\s*zone|peripher(?:e|en|er)?\s*zone)\b"#)
        let explicitAS = matches(#"\b(?:anterior(?:es|er)?\s+(?:fibro(?:muskular(?:es|er)?|muscular)\s+)?stroma|fibromuskulares\s+stroma)\b"#)
        let explicitCZ = matches(#"\b(?:central\s*zone|zentrale\s*zone|zentralzone)\b"#)

        let zoneCandidates = Set(codeMatches.map(\.1) + [
            explicitPZ ? ProstateZone.pz : nil,
            explicitTZ ? ProstateZone.tz : nil,
            explicitAS ? ProstateZone.asZone : nil,
            explicitCZ ? ProstateZone.cz : nil
        ].compactMap { $0 })

        guard zoneCandidates.count <= 1, uniqueCodes.count <= 1 else {
            return AnatomyAssignment(warning: "Widersprüchliche Zonen oder Sektoren im Lokalisationstext. Zone, Sektor und Kartenmarkierung wurden zurückgesetzt.")
        }

        let anterior = matches(#"\b(?:anterior|ventral|vorne)\b"#)
        let posterior = matches(#"\b(?:posterior|dorsal|hinten)\b"#)
        let lateral = matches(#"\b(?:lateral|laterale|posterolateral|posterolaterale|postero-lateral)\b"#)
        let medial = matches(#"\b(?:medial|mediale|posteromedial|posteromediale|postero-medial)\b"#)

        var zone = zoneCandidates.first
        var sector = uniqueCodes.first
        if sector == nil, let zone {
            switch zone {
            case .tz: sector = anterior ? "TZa" : (posterior ? "TZp" : nil)
            case .pz: sector = anterior ? "PZa" : (lateral ? "PZpl" : (medial ? "PZpm" : nil))
            case .asZone: sector = "AS"
            case .cz: sector = "CZ"
            }
        }
        if zone == nil, let sector { zone = Self.zone(for: sector) }

        let right = matches(#"\b(?:rechts|right|re\.?|r)\b"#)
        let left = matches(#"\b(?:links|left|li\.?|l)\b"#)
        let side: PatientSide? = right == left ? nil : (right ? .right : .left)

        let base = matches(#"\b(?:basis|basal|base)\b"#)
        let mid = matches(#"\b(?:mitte|mittig|mid|midgland|mittlere\s+druse)\b"#)
        let apex = matches(#"\b(?:apex|apikal|apical)\b"#)
        let levels = [base, mid, apex].filter { $0 }.count
        let level: GlandLevel? = levels == 1 ? (base ? .base : (mid ? .mid : .apex)) : nil

        if right && left {
            return AnatomyAssignment(zone: zone, sector: sector, warning: "Widersprüchliche Seitenangaben. Keine eindeutige Kartenmarkierung.")
        }
        if levels > 1 {
            return AnatomyAssignment(zone: zone, sector: sector, side: side, warning: "Widersprüchliche Ebenenangaben. Keine eindeutige Kartenmarkierung.")
        }

        var missing: [String] = []
        if zone == nil { missing.append("Zone") }
        if sector == nil { missing.append("Sektor") }
        if level == nil { missing.append("Ebene (Basis/Mitte/Apex)") }
        if side == nil { missing.append("Patientenseite") }
        let warning = missing.isEmpty ? nil : "Lokalisation nicht vollständig eindeutig: \(missing.joined(separator: ", ")) fehlt/fehlen. Es wird keine präzise Kontur erfunden."
        return AnatomyAssignment(zone: zone, sector: sector, level: level, side: side, warning: warning)
    }
}

struct ReporterProject: Codable, Equatable {
    static let defaultsKey = "ProstateMRIReporter.v0.5.project"

    var psa = ""
    var manualVolumeText = ""
    var apDiameter = ""
    var transverseDiameter = ""
    var craniocaudalDiameter = ""
    var manualVolume = false
    var lesions: [Lesion] = [Lesion()]
    var selectedLesionID: UUID?
    var selectedLevel: GlandLevel = .mid
    /// Optional for backward-compatible decoding of projects before v0.80.
    var priorStudy: PriorStudySnapshot?
    var priorComparisonEnabled: Bool?
    var declinedPriorStudyInstanceUID: String?

    init() {
        selectedLesionID = lesions.first?.id
    }

    var hasMeaningfulData: Bool {
        if priorStudy != nil { return true }
        if !psa.isEmpty || !manualVolumeText.isEmpty || !apDiameter.isEmpty ||
            !transverseDiameter.isEmpty || !craniocaudalDiameter.isEmpty || manualVolume {
            return true
        }
        if lesions.count > 1 { return true }
        guard let lesion = lesions.first else { return false }
        return lesion.hasMeaningfulData
    }

    static func load(defaults: UserDefaults = .standard) -> ReporterProject {
        guard let data = defaults.data(forKey: defaultsKey),
              var project = try? JSONDecoder().decode(ReporterProject.self, from: data) else {
            return ReporterProject()
        }
        project.normalizeAfterLoad()
        return project
    }

    func save(defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }

    mutating func applyContour(
        to lesionID: UUID,
        points: [NormalizedPoint],
        level: GlandLevel,
        hits: [SectorReference]
    ) {
        guard let index = lesions.firstIndex(where: { $0.id == lesionID }) else { return }
        lesions[index].setContour(points, level: level, hits: hits)
        selectedLesionID = lesionID
        selectedLevel = level
    }

    @discardableResult
    mutating func addLesion(
        withContour points: [NormalizedPoint],
        level: GlandLevel,
        hits: [SectorReference]
    ) -> UUID? {
        guard lesions.count < 4 else { return nil }
        var lesion = Lesion()
        lesion.setContour(points, level: level, hits: hits)
        lesions.append(lesion)
        selectedLesionID = lesion.id
        selectedLevel = level
        return lesion.id
    }

    mutating func normalizeAfterLoad() {
        if lesions.isEmpty { lesions = [Lesion()] }
        for index in lesions.indices {
            lesions[index].migrateViewerROILinks()
            lesions[index].migrateLevelExtents()
        }
        if selectedLesionID == nil || !lesions.contains(where: { $0.id == selectedLesionID }) {
            selectedLesionID = lesions.first?.id
        }
    }

    @discardableResult
    mutating func applyPriorStudy(
        _ snapshot: PriorStudySnapshot,
        selectedLesionIDs: Set<UUID>,
        importLesions: Bool,
        enableComparison: Bool
    ) -> Int {
        priorStudy = snapshot
        priorComparisonEnabled = enableComparison
        declinedPriorStudyInstanceUID = nil
        guard importLesions else { return 0 }

        if lesions.count == 1, lesions[0].hasMeaningfulData == false {
            lesions.removeAll()
        }

        let availableSlots = max(0, 4 - lesions.count)
        let alreadyImportedSourceIDs = Set(lesions.compactMap { lesion -> UUID? in
            guard lesion.priorReference?.sourceStudyInstanceUID == snapshot.studyInstanceUID else { return nil }
            return lesion.priorReference?.sourceLesionID
        })
        let selectedReferences = snapshot.lesions
            .filter { selectedLesionIDs.contains($0.sourceLesionID) }
            .filter { !alreadyImportedSourceIDs.contains($0.sourceLesionID) }
            .prefix(availableSlots)

        var importedIDs: [UUID] = []
        for reference in selectedReferences {
            var imported = Lesion()
            imported.location = reference.location
            imported.zone = reference.zone
            imported.piradsCriteriaZone = reference.piradsCriteriaZone
            imported.sector = reference.sector
            imported.level = reference.level
            imported.side = reference.side
            imported.affectedSectors = reference.affectedSectors
            imported.levelExtents = Self.sectorOnlyExtents(reference.affectedSectors)
            imported.localizationSource = .structured
            imported.localizationWarning = reference.affectedSectors.isEmpty
                ? "Aus Voruntersuchung übernommen; aktuelle Lokalisation bestätigen."
                : nil
            imported.priorReference = reference
            imported.priorStatus = .pending
            imported.changeNotice = "Aus Voruntersuchung übernommen. Größe, T2, DWI, DCE und PI-RADS müssen aktuell neu bewertet werden."
            lesions.append(imported)
            importedIDs.append(imported.id)
        }

        if lesions.isEmpty { lesions = [Lesion()] }
        if let firstImportedID = importedIDs.first {
            selectedLesionID = firstImportedID
            if let level = lesions.first(where: { $0.id == firstImportedID })?.level {
                selectedLevel = level
            }
        }
        return importedIDs.count
    }

    mutating func declinePriorStudy(_ studyInstanceUID: String) {
        declinedPriorStudyInstanceUID = studyInstanceUID
        priorComparisonEnabled = false
    }

    static func makePriorSnapshot(
        sourceStudyInstanceUID: String,
        sourceStudyDate: Date?,
        sourceStudyDescription: String?,
        sourceProject: ReporterProject
    ) -> PriorStudySnapshot {
        let references = sourceProject.lesions.enumerated().compactMap { index, lesion -> PriorLesionReference? in
            guard lesion.hasMeaningfulData else { return nil }
            return PriorLesionReference(
                sourceStudyInstanceUID: sourceStudyInstanceUID,
                sourceStudyDate: sourceStudyDate,
                sourceLesionID: lesion.id,
                sourceLesionNumber: index + 1,
                location: lesion.location,
                zone: lesion.zone,
                piradsCriteriaZone: lesion.piradsCriteriaZone,
                sector: lesion.sector,
                level: lesion.level,
                side: lesion.side,
                affectedSectors: lesion.allAffectedSectors,
                diameter: lesion.diameter,
                t2Score: lesion.t2Score,
                dwiScore: lesion.dwiScore,
                dce: lesion.dce,
                pirads: lesion.pirads,
                epe: lesion.epe
            )
        }
        return PriorStudySnapshot(
            studyInstanceUID: sourceStudyInstanceUID,
            studyDate: sourceStudyDate,
            studyDescription: sourceStudyDescription,
            lesions: references
        )
    }

    private static func sectorOnlyExtents(_ sectors: [SectorReference]) -> [LesionLevelExtent] {
        GlandLevel.allCases.compactMap { level in
            let levelSectors = sectors.filter { $0.level == level }
            return levelSectors.isEmpty ? nil : LesionLevelExtent(level: level, sectors: levelSectors, contour: [])
        }
    }

    func conflictingLesionIndex(for link: ViewerROILink, excluding excludedIndex: Int) -> Int? {
        lesions.enumerated().first { index, lesion in
            index != excludedIndex && lesion.allViewerROILinks.contains(where: { $0.id == link.id })
        }?.offset
    }
}

private struct CaseProjectArchive: Codable {
    var projects: [String: ReporterProject] = [:]
}

enum CaseProjectStore {
    static let archiveKey = "ProstateMRIReporter.v0.6.caseArchive"
    static let migrationFlagKey = "ProstateMRIReporter.v0.6.didMigrateLegacyProject"

    static func load(studyInstanceUID: String?, defaults: UserDefaults = .standard) -> ReporterProject {
        guard let studyInstanceUID, !studyInstanceUID.isEmpty else {
            return ReporterProject.load(defaults: defaults)
        }

        var archive = loadArchive(defaults: defaults)
        if let existing = archive.projects[studyInstanceUID] { return normalized(existing) }

        if !defaults.bool(forKey: migrationFlagKey) {
            defaults.set(true, forKey: migrationFlagKey)
            let legacy = ReporterProject.load(defaults: defaults)
            if legacy.hasMeaningfulData {
                archive.projects[studyInstanceUID] = legacy
                saveArchive(archive, defaults: defaults)
                return normalized(legacy)
            }
        }
        return ReporterProject()
    }

    static func save(
        _ project: ReporterProject,
        studyInstanceUID: String?,
        defaults: UserDefaults = .standard
    ) {
        guard let studyInstanceUID, !studyInstanceUID.isEmpty else {
            project.save(defaults: defaults)
            return
        }
        var archive = loadArchive(defaults: defaults)
        archive.projects[studyInstanceUID] = normalized(project)
        saveArchive(archive, defaults: defaults)
    }

    static func caseCount(defaults: UserDefaults = .standard) -> Int {
        loadArchive(defaults: defaults).projects.count
    }

    static func savedProject(
        studyInstanceUID: String,
        defaults: UserDefaults = .standard
    ) -> ReporterProject? {
        guard let project = loadArchive(defaults: defaults).projects[studyInstanceUID],
              project.hasMeaningfulData else { return nil }
        return normalized(project)
    }

    static func savedStudyInstanceUIDs(defaults: UserDefaults = .standard) -> Set<String> {
        Set(loadArchive(defaults: defaults).projects.compactMap { uid, project in
            project.hasMeaningfulData ? uid : nil
        })
    }

    private static func loadArchive(defaults: UserDefaults) -> CaseProjectArchive {
        guard let data = defaults.data(forKey: archiveKey),
              let archive = try? JSONDecoder().decode(CaseProjectArchive.self, from: data) else {
            return CaseProjectArchive()
        }
        return archive
    }

    private static func saveArchive(_ archive: CaseProjectArchive, defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(archive) else { return }
        defaults.set(data, forKey: archiveKey)
    }

    private static func normalized(_ input: ReporterProject) -> ReporterProject {
        var project = input
        project.normalizeAfterLoad()
        return project
    }
}

func parseNumber(_ text: String) -> Double? {
    let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
    guard let value = Double(normalized), value.isFinite else { return nil }
    return value
}
