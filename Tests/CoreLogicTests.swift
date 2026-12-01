import AppKit
import Foundation

@main
enum CoreLogicTests {
    static func main() throws {
        try testLocalizationParsing()
        try testAmbiguityClearsStaleAssignment()
        try testStructuredSynchronization()
        try testContourMappingAndRadiologicalConvention()
        try testSharedSectorDrawing()
        try testVisibleMidTZaMappingAndContourProcessing()
        try testFreehandDeletionClearsDerivedSectors()
        try testContourReplacementAndNewLesionRouting()
        try testMultiSectorAndMultiLevelExtent()
        try testPersistenceRoundTrip()
        try testStudyScopedPersistence()
        try testLegacyMigrationRunsOnce()
        try testDynamicROILinksAndUniqueness()
        try testROINameParsing()
        try testPIRADSCriteriaZone()
        try testPriorStudyImportAndComparison()
        print("All Prostate MRI Reporter v0.85.2 core tests passed.")
    }

    private static func testLocalizationParsing() throws {
        let pz = Lesion.detectAnatomy(in: "PZpl mittig links")
        try expect(pz.zone == .pz && pz.sector == "PZpl" && pz.level == .mid && pz.side == .left && pz.isPrecise,
                   "PZpl mittig links must resolve precisely")

        let tz = Lesion.detectAnatomy(in: "Transitional Zone anterior")
        try expect(tz.zone == .tz && tz.sector == "TZa" && tz.level == nil && tz.side == nil && tz.warning != nil,
                   "Incomplete TZ text must update zone/sector without inventing level or side")

        let asZone = Lesion.detectAnatomy(in: "AS basal rechts")
        try expect(asZone.zone == .asZone && asZone.sector == "AS" && asZone.level == .base && asZone.side == .right,
                   "AS must remain an independent zone")
    }

    private static func testAmbiguityClearsStaleAssignment() throws {
        var lesion = Lesion()
        lesion.updateLocation("PZpl mittig links")
        lesion.updateLocation("PZpl und TZa mittig links")
        try expect(lesion.zone == nil && lesion.sector.isEmpty && lesion.localizationWarning != nil,
                   "Contradictory localization must clear stale zone and sector")
    }

    private static func testStructuredSynchronization() throws {
        var lesion = Lesion()
        lesion.setSector("TZp")
        lesion.setLevel(.apex)
        lesion.setSide(.right)
        try expect(lesion.zone == .tz && lesion.location == "TZp apikal rechts" && lesion.localizationWarning == nil,
                   "Structured fields must rebuild a consistent free-text localization")
        lesion.setZone(.pz)
        try expect(lesion.sector.isEmpty && lesion.location == "PZ apikal rechts" && lesion.localizationWarning != nil,
                   "Changing to an incompatible zone must clear the stale sector")
    }

    private static func testContourMappingAndRadiologicalConvention() throws {
        let mid = SectorGeometry.regions(for: .mid)
        let screenLeftPZpl = try unwrap(mid.first(where: { $0.reference.side == .right && $0.reference.code == "PZpl" }))
        let screenRightPZpl = try unwrap(mid.first(where: { $0.reference.side == .left && $0.reference.code == "PZpl" }))
        try expect(screenLeftPZpl.centroid.x < 0.5 && screenRightPZpl.centroid.x > 0.5,
                   "Radiological convention must put patient right on screen left")

        let points = [
            NormalizedPoint(x: 0.13, y: 0.54),
            NormalizedPoint(x: 0.16, y: 0.59),
            NormalizedPoint(x: 0.18, y: 0.64),
            NormalizedPoint(x: 0.15, y: 0.68)
        ]
        let hits = SectorGeometry.rankedHits(points: points, level: .mid)
        try expect(hits.first?.code == "PZpl" && hits.first?.side == .right,
                   "Freehand samples on screen left must map to patient-right PZpl")

        let baseCodes = Set(SectorGeometry.regions(for: .base).map { $0.reference.code })
        let apexCodes = Set(SectorGeometry.regions(for: .apex).map { $0.reference.code })
        try expect(baseCodes.contains("CZ") && !apexCodes.contains("CZ"),
                   "Base, mid and apex must not be duplicate sector maps")
        let regionCount = GlandLevel.allCases.reduce(0) { $0 + SectorGeometry.regions(for: $1).count }
        try expect(regionCount == 38, "The three maps must contain the 38 PI-RADS prostate sectors")
    }

    private static func testSharedSectorDrawing() throws {
        for level in GlandLevel.allCases {
            let regions = SectorGeometry.regions(for: level)
            for region in regions {
                try expect(regions.filter { $0.contains(region.centroid) }.map(\.id) == [region.id],
                           "Label must be inside its own sector only: \(region.id)")
            }
            for row in 0..<100 {
                for column in 0..<120 {
                    let point = NormalizedPoint(x: (Double(column) + 0.37) / 120, y: (Double(row) + 0.53) / 100)
                    let containing = regions.filter { $0.contains(point) }.map(\.id)
                    try expect(containing.count <= 1, "Overlapping sectors: \(containing) at \(point)")
                }
            }
        }

        let cases: [(GlandLevel, String, Double, Double)] = [
            (.base, "PZa", 337, 206), (.base, "AS", 420, 149), (.mid, "TZa", 403, 381)
        ]
        for (level, code, x, y) in cases {
            let frame = SectorGeometry.frame(for: level)
            let points = [(-3.0,-2.0), (3.0,-2.0), (3.0,2.0), (-3.0,2.0)].map { dx, dy in
                NormalizedPoint(x: (x + dx - frame.minX) / frame.width, y: (y + dy - frame.minY) / frame.height)
            }
            let expected = SectorReference(level: level, side: .right, code: code)
            try expect(SectorGeometry.rankedHits(points: points, level: level) == [expected],
                       "Small contour in \(expected.id) must classify only to that sector")
        }

        try checkSectorArtwork(SectorGeometry.schematicSVG)
        let fixture = """
        <svg xmlns="http://www.w3.org/2000/svg" width="544" height="774" viewBox="24 6 544 774">
            <g id="sector-labels"><text data-segment="AS">AS</text></g>
        </svg>
        """
        try checkSectorArtwork(try unwrap(SectorGeometry.compositeSVG(fixture)))
        let localArtwork = "Resources/PI-RADS-sector-reference.svg"
        if FileManager.default.fileExists(atPath: localArtwork) {
            let reference = try String(contentsOfFile: localArtwork, encoding: .utf8)
            try checkSectorArtwork(try unwrap(SectorGeometry.compositeSVG(reference)))
        }
        if let previewPath = ProcessInfo.processInfo.environment["REPORTER_MAP_TEST_PREVIEW"] {
            try Data(SectorGeometry.schematicSVG.utf8).write(to: URL(fileURLWithPath: previewPath), options: .atomic)
        }
    }

    private static func checkSectorArtwork(_ drawing: String) throws {
        let data = Data(drawing.utf8)
        let document = try XMLDocument(data: data)
        let polygons = try document.nodes(forXPath: "//*[local-name()='polygon']")
        try expect(polygons.count == 38 && !drawing.contains("data-segment="), "Visible map must use only the 38 shared sector paths")
        let image = try unwrap(NSImage(data: data))
        try expect(image.size == CGSize(width: 544, height: 774), "AppKit must render the composite at the reference size")
    }

    private static func testVisibleMidTZaMappingAndContourProcessing() throws {
        let raw = [
            NormalizedPoint(x: 0.61, y: 0.40),
            NormalizedPoint(x: 0.625, y: 0.365),
            NormalizedPoint(x: 0.66, y: 0.35),
            NormalizedPoint(x: 0.695, y: 0.365),
            NormalizedPoint(x: 0.71, y: 0.40),
            NormalizedPoint(x: 0.695, y: 0.435),
            NormalizedPoint(x: 0.66, y: 0.45),
            NormalizedPoint(x: 0.625, y: 0.435)
        ]
        let smoothed = SectorGeometry.processedContour(raw)
        let hits = SectorGeometry.rankedHits(points: smoothed, level: .mid)
        try expect(smoothed.count > raw.count, "A hand-drawn contour must be smoothed after completion")
        try expect(hits.count == 1 && hits[0].code == "TZa" && hits[0].side == .left,
                   "A contour centered in the visible mid-left TZa must map only to that SVG sector")

        let moved = SectorGeometry.translated(smoothed, dx: 0.08, dy: 0.04)
        try expect(moved.count == smoothed.count && moved[0].x > smoothed[0].x && moved[0].y > smoothed[0].y,
                   "Moving a contour must preserve its points while translating it")
    }

    private static func testFreehandDeletionClearsDerivedSectors() throws {
        var lesion = Lesion()
        let reference = SectorReference(level: .mid, side: .left, code: "TZa")
        let contour = [
            NormalizedPoint(x: 0.61, y: 0.38),
            NormalizedPoint(x: 0.70, y: 0.38),
            NormalizedPoint(x: 0.66, y: 0.46)
        ]
        lesion.setContour(contour, level: .mid, hits: [reference])
        lesion.clearContour(at: .mid)
        try expect(!lesion.hasContour && lesion.allAffectedSectors.isEmpty && lesion.location.isEmpty,
                   "Deleting a freehand contour must remove its derived sector highlight without an echo")
    }

    private static func testPersistenceRoundTrip() throws {
        let suiteName = "ProstateMRIReporterTests-\(UUID().uuidString)"
        let defaults = try unwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var project = ReporterProject()
        project.psa = "6,2"
        project.lesions[0].selectSector(SectorReference(level: .base, side: .left, code: "PZpm"))
        project.lesions[0].contour = [NormalizedPoint(x: 0.7, y: 0.7), NormalizedPoint(x: 0.8, y: 0.7), NormalizedPoint(x: 0.75, y: 0.8)]
        project.save(defaults: defaults)

        let restored = ReporterProject.load(defaults: defaults)
        try expect(restored == project, "Local project state must round-trip without losing contours")
    }

    private static func testStudyScopedPersistence() throws {
        let suiteName = "ProstateMRIReporterCaseTests-\(UUID().uuidString)"
        let defaults = try unwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var first = ReporterProject()
        first.psa = "5.1"
        first.lesions[0].linkedROIID = "roi-1"
        first.lesions[0].linkedROIName = "Läsion 1"
        first.lesions[0].linkedSeriesInstanceUID = "series-a"
        first.lesions[0].linkedSlice = 17
        CaseProjectStore.save(first, studyInstanceUID: "study-a", defaults: defaults)

        var second = ReporterProject()
        second.psa = "9.4"
        CaseProjectStore.save(second, studyInstanceUID: "study-b", defaults: defaults)

        let restoredFirst = CaseProjectStore.load(studyInstanceUID: "study-a", defaults: defaults)
        let restoredSecond = CaseProjectStore.load(studyInstanceUID: "study-b", defaults: defaults)
        try expect(restoredFirst.psa == "5.1" && restoredFirst.lesions[0].linkedROIID == "roi-1" && restoredFirst.lesions[0].linkedSlice == 17,
                   "Study-scoped storage must preserve ROI links")
        try expect(restoredSecond.psa == "9.4" && !restoredSecond.lesions[0].hasViewerROI,
                   "Different studies must remain isolated")
        try expect(CaseProjectStore.caseCount(defaults: defaults) == 2,
                   "Case archive must report the number of study-scoped projects")
    }

    private static func testLegacyMigrationRunsOnce() throws {
        let suiteName = "ProstateMRIReporterMigrationTests-\(UUID().uuidString)"
        let defaults = try unwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var legacy = ReporterProject()
        legacy.psa = "7.0"
        legacy.save(defaults: defaults)

        let migrated = CaseProjectStore.load(studyInstanceUID: "first-study", defaults: defaults)
        let untouched = CaseProjectStore.load(studyInstanceUID: "second-study", defaults: defaults)
        try expect(migrated.psa == "7.0", "The first opened study must receive meaningful legacy v0.5 data")
        try expect(untouched.psa.isEmpty, "Legacy data must not be copied into more than one study")
    }

    private static func testDynamicROILinksAndUniqueness() throws {
        let suiteName = "ProstateMRIReporterDynamicROITests-\(UUID().uuidString)"
        let defaults = try unwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var project = ReporterProject()
        for (index, sequence) in ROISequenceType.allCases.enumerated() {
            let link = ViewerROILink(
                roiID: "roi-\(sequence.rawValue)",
                roiName: "Läsion 1 · \(sequence.rawValue)",
                viewerID: "viewer-1",
                seriesInstanceUID: "series-\(index)",
                sopInstanceUID: "sop-\(index)",
                slice: index + 4,
                phase: 0,
                seriesNumber: index + 10,
                instanceNumber: index + 20,
                sequence: sequence,
                orientation: .transverse
            )
            project.lesions[0].upsertViewerROILink(link)
        }

        var t2Sagittal = ViewerROILink(
            roiID: "roi-t2-sag",
            roiName: "lesion1_t2_sag",
            viewerID: "viewer-1",
            seriesInstanceUID: "series-t2-sag",
            sopInstanceUID: "sop-t2-sag",
            slice: 11,
            phase: 0,
            seriesNumber: 30,
            instanceNumber: 40,
            sequence: .t2,
            orientation: .sagittal
        )
        project.lesions[0].upsertViewerROILink(t2Sagittal)
        try expect(project.lesions[0].viewerROILinkCount == ROISequenceType.allCases.count + 1,
                   "A lesion must support several orientations and more than four ROI links")

        let replacement = ViewerROILink(
            roiID: "roi-t2-sag-replacement",
            roiName: "lesion1_t2_sag",
            viewerID: "viewer-1",
            seriesInstanceUID: "series-t2-sag",
            sopInstanceUID: "sop-t2-sag-2",
            slice: 12,
            phase: 0,
            seriesNumber: 30,
            instanceNumber: 41,
            sequence: .t2,
            orientation: .sagittal
        )
        let replaced = project.lesions[0].upsertViewerROILink(replacement)
        try expect(replaced?.roiID == t2Sagittal.roiID && project.lesions[0].viewerROILinkCount == ROISequenceType.allCases.count + 1,
                   "A lesion may occur only once per series and a replacement must not create a duplicate")

        project.lesions.append(Lesion())
        project.lesions[1].upsertViewerROILink(replacement)
        try expect(project.conflictingLesionIndex(for: replacement, excluding: 0) == 1,
                   "The same ROI must be detected when assigned to another lesion")

        CaseProjectStore.save(project, studyInstanceUID: "dynamic-roi-study", defaults: defaults)
        let restored = CaseProjectStore.load(studyInstanceUID: "dynamic-roi-study", defaults: defaults)
        try expect(restored.lesions[0].viewerROILinkCount == ROISequenceType.allCases.count + 1 && restored.lesions[0].viewerROILink(inSeries: "series-t2-sag")?.slice == 12,
                   "Dynamic sequence- and orientation-specific ROI links must survive persistence")

        var mutable = restored
        mutable.lesions[0].removeViewerROILink(id: replacement.id)
        try expect(mutable.lesions[0].viewerROILinkCount == ROISequenceType.allCases.count && mutable.lesions[0].viewerROILink(inSeries: "series-t2-sag") == nil,
                   "A single series ROI link must be removable without affecting the others")

        t2Sagittal.sequence = nil
        t2Sagittal.orientation = nil
        var legacyProject = ReporterProject()
        legacyProject.lesions[0].viewerROILinks = [.t2: t2Sagittal]
        legacyProject.save(defaults: defaults)
        let migrated = ReporterProject.load(defaults: defaults)
        try expect(migrated.lesions[0].viewerROILinkCount == 1 && migrated.lesions[0].allViewerROILinks[0].sequence == .t2,
                   "v0.61 sequence slots must migrate into the dynamic v0.62 link model")
    }

    private static func testROINameParsing() throws {
        let t2 = try unwrap(ROINameAssignment.parse("lesion1_t2_sag"))
        try expect(t2.lesionNumber == 1 && t2.sequence == .t2 && t2.orientation == .sagittal,
                   "Canonical T2 sagittal names must be recognized")

        let b1600 = try unwrap(ROINameAssignment.parse("Läsion 3 – b1600 – transversal"))
        try expect(b1600.lesionNumber == 3 && b1600.sequence == .b1600 && b1600.orientation == .transverse,
                   "German spelling and long orientation names must be recognized")

        let adc = try unwrap(ROINameAssignment.parse("LESION2_ADC_AXIAL"))
        try expect(adc.canonicalName == "lesion2_adc_tra",
                   "Detected names must normalize to the canonical naming scheme")

        try expect(ROINameAssignment.parse("lesion1_t2") == nil,
                   "An incomplete ROI name must not invent an orientation")

        let anatomical = try unwrap(ROINameAssignment.parse("lesion 1 T2 ax tza mittig links"))
        try expect(anatomical.lesionNumber == 1 && anatomical.sequence == .t2 && anatomical.orientation == .transverse,
                   "Space-separated ROI names and ax orientation must be recognized")
        try expect(anatomical.anatomy?.zone == .tz && anatomical.anatomy?.sector == "TZa" && anatomical.anatomy?.level == .mid && anatomical.anatomy?.side == .left,
                   "A complete anatomical ROI suffix must resolve zone, sector, level and patient side")

        var emptyLesion = Lesion()
        let result = emptyLesion.applyROINameAnatomy(try unwrap(anatomical.anatomy))
        try expect(result == .applied("TZa mittig links") && emptyLesion.location == "TZa mittig links" && emptyLesion.extentSectorCount == 1,
                   "A complete ROI anatomy must populate an empty lesion without inventing a contour")
        try expect(!emptyLesion.hasContour && emptyLesion.zone == .tz,
                   "ROI-name anatomy may create a sector assignment but never a precise contour")

        var existingLesion = Lesion()
        existingLesion.updateLocation("PZpl basal rechts")
        let conflict = existingLesion.applyROINameAnatomy(try unwrap(anatomical.anatomy))
        try expect(conflict == .conflict(existing: "PZpl basal rechts", proposed: "TZa mittig links") && existingLesion.location == "PZpl basal rechts",
                   "A conflicting ROI name must not overwrite an existing manual localization")
    }

    private static func testPIRADSCriteriaZone() throws {
        var lesion = Lesion()
        lesion.setZone(.asZone)
        lesion.setPIRADSCriteriaZone(.pz)
        lesion.dwiScore = 3
        lesion.dce = .positive
        try expect(lesion.zone == .asZone && lesion.effectivePIRADSCriteriaZone == .pz && lesion.calculatedPIRADS == 4,
                   "An AS/CZ lesion must retain its anatomy while applying an explicitly selected PZ/TZ origin criterion")

        lesion.setZone(.tz)
        lesion.t2Score = 2
        lesion.dwiScore = 4
        try expect(lesion.effectivePIRADSCriteriaZone == .tz && lesion.calculatedPIRADS == 3,
                   "An anatomical PZ/TZ assignment must take precedence and drive PI-RADS calculation")

        lesion.setPIRADSCriteriaZone(.pz)
        lesion.dwiScore = 3
        lesion.dce = .positive
        try expect(lesion.zone == .tz && lesion.effectivePIRADSCriteriaZone == .pz && lesion.calculatedPIRADS == 4,
                   "The score guide may apply an explicit origin criterion without silently rewriting anatomical localization")

        lesion.setZone(.cz)
        try expect(lesion.effectivePIRADSCriteriaZone == nil && lesion.calculatedPIRADS == nil,
                   "Changing anatomy to AS/CZ must clear a stale origin criterion until the user chooses it explicitly")

        lesion.setPIRADSCriteriaZone(.asZone)
        try expect(lesion.effectivePIRADSCriteriaZone == nil,
                   "Only PZ or TZ may be stored as a PI-RADS criteria zone")
    }

    private static func testPriorStudyImportAndComparison() throws {
        let suiteName = "ProstateMRIReporterPriorTests-\(UUID().uuidString)"
        let defaults = try unwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var source = ReporterProject()
        source.lesions[0].updateLocation("PZpl mittig links")
        source.lesions[0].diameter = "9"
        source.lesions[0].dwiScore = 3
        source.lesions[0].dce = .positive
        source.lesions[0].setContour(
            [NormalizedPoint(x: 0.7, y: 0.5), NormalizedPoint(x: 0.8, y: 0.5), NormalizedPoint(x: 0.75, y: 0.6)],
            level: .mid,
            hits: [SectorReference(level: .mid, side: .left, code: "PZpl")]
        )
        var second = Lesion()
        second.updateLocation("TZa apikal rechts")
        second.diameter = "13"
        second.t2Score = 4
        source.lesions.append(second)

        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let snapshot = ReporterProject.makePriorSnapshot(
            sourceStudyInstanceUID: "prior-study",
            sourceStudyDate: date,
            sourceStudyDescription: "Prostata-MRT Verlauf",
            sourceProject: source
        )
        try expect(snapshot.lesions.count == 2 && snapshot.lesions[0].diameter == "9",
                   "A prior snapshot must preserve historical values separately")

        var current = ReporterProject()
        let imported = current.applyPriorStudy(
            snapshot,
            selectedLesionIDs: Set(snapshot.lesions.map(\.sourceLesionID)),
            importLesions: true,
            enableComparison: true
        )
        try expect(imported == 2 && current.lesions.count == 2 && current.priorComparisonEnabled == true,
                   "Selected prior lesions must replace an empty placeholder and enable comparison")
        try expect(current.lesions[0].location == "PZpl mittig links" && current.lesions[0].diameter.isEmpty,
                   "Anatomy may be imported but the current diameter must be empty")
        try expect(current.lesions[0].dwiScore == nil && current.lesions[0].dce == nil && !current.lesions[0].hasContour && !current.lesions[0].hasViewerROI,
                   "Current scores, contour and viewer ROI must never be copied from a prior study")
        try expect(current.lesions[0].priorReference?.diameter == "9" && current.lesions[0].priorStatus == .pending,
                   "Historical values and pending reassessment status must remain available")
        let duplicateImport = current.applyPriorStudy(
            snapshot,
            selectedLesionIDs: Set(snapshot.lesions.map(\.sourceLesionID)),
            importLesions: true,
            enableComparison: true
        )
        try expect(duplicateImport == 0 && current.lesions.count == 2,
                   "Reopening the prior-study dialog must not duplicate already imported lesions")

        CaseProjectStore.save(current, studyInstanceUID: "current-study", defaults: defaults)
        let restored = CaseProjectStore.load(studyInstanceUID: "current-study", defaults: defaults)
        try expect(restored.priorStudy?.studyInstanceUID == "prior-study" && restored.lesions[0].priorReference?.sourceStudyInstanceUID == "prior-study",
                   "Prior-study linkage must survive study-scoped persistence")
        try expect(CaseProjectStore.savedProject(studyInstanceUID: "current-study", defaults: defaults) != nil,
                   "Stored reporter projects must be discoverable without creating a new case")

        var compareOnly = ReporterProject()
        let compareOnlyCount = compareOnly.applyPriorStudy(
            snapshot,
            selectedLesionIDs: [],
            importLesions: false,
            enableComparison: true
        )
        try expect(compareOnlyCount == 0 && compareOnly.lesions.count == 1 && compareOnly.priorStudy?.lesions.count == 2,
                   "Comparison-only mode must retain the prior snapshot without importing table rows")
    }

    private static func testContourReplacementAndNewLesionRouting() throws {
        let firstPoints = [
            NormalizedPoint(x: 0.13, y: 0.54),
            NormalizedPoint(x: 0.16, y: 0.59),
            NormalizedPoint(x: 0.18, y: 0.64)
        ]
        let secondPoints = [
            NormalizedPoint(x: 0.68, y: 0.42),
            NormalizedPoint(x: 0.73, y: 0.44),
            NormalizedPoint(x: 0.72, y: 0.48)
        ]
        let firstHits = SectorGeometry.rankedHits(points: firstPoints, level: .mid)
        let secondHits = SectorGeometry.rankedHits(points: secondPoints, level: .base)

        var project = ReporterProject()
        let firstID = try unwrap(project.selectedLesionID)
        project.lesions[0].dwiScore = 4
        project.applyContour(to: firstID, points: firstPoints, level: .mid, hits: firstHits)
        project.applyContour(to: firstID, points: secondPoints, level: .base, hits: secondHits)
        try expect(project.lesions.count == 1 && project.lesions[0].dwiScore == 4 && project.lesions[0].contour == secondPoints,
                   "Replacing lesion 1 must preserve non-localization table values")

        let newID = project.addLesion(withContour: firstPoints, level: .mid, hits: firstHits)
        try expect(newID != nil && project.lesions.count == 2 && project.selectedLesionID == newID,
                   "Routing a drawing to a new lesion must append and select a new table row")

        _ = project.addLesion(withContour: firstPoints, level: .mid, hits: firstHits)
        _ = project.addLesion(withContour: firstPoints, level: .mid, hits: firstHits)
        let rejectedFifth = project.addLesion(withContour: firstPoints, level: .mid, hits: firstHits)
        try expect(project.lesions.count == 4 && rejectedFifth == nil,
                   "Automatic contour routing must enforce the four-lesion limit")
    }

    private static func testMultiSectorAndMultiLevelExtent() throws {
        var lesion = Lesion()
        let midTZa = SectorReference(level: .mid, side: .right, code: "TZa")
        let midTZp = SectorReference(level: .mid, side: .right, code: "TZp")
        let apexTZa = SectorReference(level: .apex, side: .right, code: "TZa")
        lesion.toggleSector(midTZa)
        lesion.toggleSector(midTZp)
        lesion.toggleSector(apexTZa)
        try expect(lesion.extentSectorCount == 3 && lesion.extentLevelCount == 2,
                   "One lesion must retain several sectors across several gland levels")

        let midContour = [
            NormalizedPoint(x: 0.31, y: 0.34), NormalizedPoint(x: 0.42, y: 0.34),
            NormalizedPoint(x: 0.40, y: 0.46)
        ]
        let apexContour = [
            NormalizedPoint(x: 0.31, y: 0.35), NormalizedPoint(x: 0.43, y: 0.35),
            NormalizedPoint(x: 0.40, y: 0.49)
        ]
        lesion.setContour(midContour, level: .mid, hits: [midTZa, midTZp])
        lesion.setContour(apexContour, level: .apex, hits: [apexTZa])
        try expect(lesion.contour(at: .mid) == midContour && lesion.contour(at: .apex) == apexContour,
                   "Drawing on a second level must preserve the first level contour")

        let replacementApex = apexContour.reversed()
        lesion.setContour(Array(replacementApex), level: .apex, hits: [apexTZa])
        try expect(lesion.contour(at: .mid) == midContour && lesion.contour(at: .apex) == Array(replacementApex),
                   "Redrawing must replace only the contour on the same level")
        lesion.clearContour(at: .apex)
        try expect(lesion.contour(at: .mid) == midContour && lesion.contour(at: .apex).isEmpty,
                   "Deleting one level contour must leave other levels untouched")

        lesion.toggleSector(midTZp)
        try expect(!lesion.allAffectedSectors.contains(midTZp) && lesion.allAffectedSectors.contains(midTZa),
                   "Clicking an already selected sector must remove only that sector")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw TestFailure(message: message) }
    }

    private static func unwrap<T>(_ value: T?) throws -> T {
        guard let value else { throw TestFailure(message: "Unexpected nil") }
        return value
    }
}

private struct TestFailure: Error, CustomStringConvertible {
    let message: String
    var description: String { message }
}
