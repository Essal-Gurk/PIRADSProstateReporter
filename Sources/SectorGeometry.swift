import CoreGraphics
import Foundation

struct SectorRegion: Identifiable, Equatable {
    var reference: SectorReference
    var polygon: [NormalizedPoint]
    var centroid: NormalizedPoint
    var id: String { reference.id }

    func contains(_ point: NormalizedPoint) -> Bool {
        SectorGeometry.polygonContains(point, polygon: polygon)
    }
}

private struct AxialDrawing {
    typealias Vertex = (x: Double, y: Double)
    let frame: CGRect
    let mask: CGRect
    let anterior: [Vertex]
    let lateralAnterior: [Vertex]
    let lateralPosterior: [Vertex]
    let posterior: [Vertex]
    let stromaEdge: [Vertex]
    let tzAnterior: [Vertex]
    let tzPosterior: [Vertex]
    let lateralDivision: [Vertex]
    let posteriorDivision: [Vertex]
    let centralDivision: [Vertex]?
    let labels: [String: Vertex]

    func regions(level: GlandLevel) -> [SectorRegion] {
        let stromaJunction = stromaEdge.last!
        let junctionIndex = tzAnterior.firstIndex { $0 == stromaJunction }!
        let innerTZ = tzAnterior[junctionIndex...]
        let outerTZ = tzAnterior[...junctionIndex]
        var sectors: [(String, [Vertex])] = [
            ("AS", anterior + stromaEdge + innerTZ),
            ("TZa", tzAnterior),
            ("TZp", lateralDivision.suffix(1) + tzAnterior.suffix(1) + tzPosterior.reversed()),
            ("PZa", lateralAnterior + lateralDivision + outerTZ + stromaEdge.reversed()),
            ("PZpl", lateralPosterior + posteriorDivision.reversed() + lateralDivision.reversed())
        ]
        if let centralDivision {
            let centralJunction = centralDivision.first!
            let split = tzPosterior.firstIndex { $0 == centralJunction }!
            sectors.append(("CZ", Array(tzPosterior[split...]) + centralDivision.reversed()))
            sectors.append(("PZpm", posteriorDivision + posterior + centralDivision.reversed() + tzPosterior[...split].reversed()))
        } else {
            sectors.append(("PZpm", posteriorDivision + posterior + tzPosterior.reversed()))
        }

        let midlineX = anterior[0].x
        return [PatientSide.right, .left].flatMap { side in
            func normalized(_ point: Vertex) -> NormalizedPoint {
                let x = side == .right ? point.x : 2 * midlineX - point.x
                return NormalizedPoint(x: (x - frame.minX) / frame.width, y: (point.y - frame.minY) / frame.height)
            }
            return sectors.map { code, path in
                SectorRegion(
                    reference: SectorReference(level: level, side: side, code: code),
                    polygon: path.map(normalized),
                    centroid: normalized(labels[code]!)
                )
            }
        }
    }
}

enum SectorGeometry {
    static func regions(for level: GlandLevel) -> [SectorRegion] {
        allRegions[level] ?? []
    }

    /// Determines sector overlap from the enclosed lesion area rather than from
    /// the sampled outline. A contour wholly inside one visible sector therefore
    /// remains a one-sector lesion even when many outline points are present.
    static func rankedHits(points: [NormalizedPoint], level: GlandLevel) -> [SectorReference] {
        guard points.count >= 3 else { return [] }
        let regions = regions(for: level)
        let minX = points.map(\.x).min() ?? 0
        let maxX = points.map(\.x).max() ?? 1
        let minY = points.map(\.y).min() ?? 0
        let maxY = points.map(\.y).max() ?? 1
        guard maxX > minX, maxY > minY else { return [] }

        let sampleCount = 56
        var counts: [String: Int] = [:]
        var references: [String: SectorReference] = [:]
        var classified = 0
        for row in 0..<sampleCount {
            for column in 0..<sampleCount {
                let point = NormalizedPoint(
                    x: minX + (Double(column) + 0.5) / Double(sampleCount) * (maxX - minX),
                    y: minY + (Double(row) + 0.5) / Double(sampleCount) * (maxY - minY)
                )
                guard polygonContains(point, polygon: points) else { continue }
                guard let region = regions.first(where: { $0.contains(point) }) else { continue }
                counts[region.id, default: 0] += 1
                references[region.id] = region.reference
                classified += 1
            }
        }

        let best = counts.values.max() ?? 0
        guard best > 0, classified > 0 else { return [] }
        let threshold = max(3, Int(ceil(Double(classified) * 0.08)), Int(ceil(Double(best) * 0.15)))
        return counts
            .filter { $0.value >= threshold }
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key < rhs.key
            }
            .compactMap { references[$0.key] }
    }

    static func processedContour(_ points: [NormalizedPoint]) -> [NormalizedPoint] {
        var filtered: [NormalizedPoint] = []
        for point in points where point.x.isFinite && point.y.isFinite {
            let clamped = NormalizedPoint(x: min(1, max(0, point.x)), y: min(1, max(0, point.y)))
            if let last = filtered.last, squaredDistance(last, clamped) < 0.000_016 { continue }
            filtered.append(clamped)
        }
        guard filtered.count >= 3 else { return filtered }
        if let first = filtered.first, let last = filtered.last,
           squaredDistance(first, last) < 0.000_064 {
            filtered.removeLast()
        }
        guard filtered.count >= 3 else { return filtered }

        var smoothed = filtered
        for _ in 0..<2 {
            var next: [NormalizedPoint] = []
            next.reserveCapacity(smoothed.count * 2)
            for index in smoothed.indices {
                let a = smoothed[index]
                let b = smoothed[(index + 1) % smoothed.count]
                next.append(NormalizedPoint(x: 0.75 * a.x + 0.25 * b.x, y: 0.75 * a.y + 0.25 * b.y))
                next.append(NormalizedPoint(x: 0.25 * a.x + 0.75 * b.x, y: 0.25 * a.y + 0.75 * b.y))
            }
            smoothed = next
        }
        if smoothed.count > 256 {
            let step = max(1, smoothed.count / 256)
            smoothed = smoothed.enumerated().compactMap { $0.offset.isMultiple(of: step) ? $0.element : nil }
        }
        return smoothed
    }

    static func translated(_ points: [NormalizedPoint], dx: Double, dy: Double) -> [NormalizedPoint] {
        guard !points.isEmpty else { return [] }
        let minX = points.map(\.x).min() ?? 0
        let maxX = points.map(\.x).max() ?? 1
        let minY = points.map(\.y).min() ?? 0
        let maxY = points.map(\.y).max() ?? 1
        let safeDX = min(1 - maxX, max(-minX, dx))
        let safeDY = min(1 - maxY, max(-minY, dy))
        return points.map { NormalizedPoint(x: $0.x + safeDX, y: $0.y + safeDY) }
    }

    static func polygonContains(_ point: NormalizedPoint, polygon: [NormalizedPoint]) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        var previous = polygon.count - 1
        for current in polygon.indices {
            let a = polygon[current]
            let b = polygon[previous]
            let crosses = (a.y > point.y) != (b.y > point.y)
            if crosses {
                let denominator = b.y - a.y
                let xIntersection = (b.x - a.x) * (point.y - a.y) / (denominator == 0 ? 0.000_001 : denominator) + a.x
                if point.x < xIntersection { inside.toggle() }
            }
            previous = current
        }
        return inside
    }

    // Outlines and junctions traced in the reference SVG's viewBox coordinates.
    // Neighbouring sectors reuse the same edges in reverse order.
    private static func drawing(for level: GlandLevel) -> AxialDrawing {
        switch level {
        case .base:
            AxialDrawing(
                frame: .init(x: 310, y: 105, width: 252, height: 218),
                mask: .init(x: 314, y: 141, width: 242, height: 154),
                anterior: [(436,142),(417,142),(397,144),(378,149),(362,156),(350,166),(340,181)],
                lateralAnterior: [(340,181),(333,193),(327,207),(324,222)],
                lateralPosterior: [(324,222),(323,236),(326,249),(334,261),(347,271),(363,278),(372,281)],
                posterior: [(372,281),(390,285),(409,287),(436,288)],
                stromaEdge: [(340,181),(346,181),(351,187),(355,198),(359,213)],
                tzAnterior: [(359,213),(358,201),(363,186),(372,175),(384,165),(400,158),(412,158),(422,164),(430,176),(434,190),(436,213)],
                tzPosterior: [(359,213),(366,224),(376,231),(389,234),(402,234),(420,233),(436,233)],
                lateralDivision: [(324,222),(336,219),(348,216),(359,213)],
                posteriorDivision: [(359,213),(363,227),(365,243),(369,262),(372,281)],
                centralDivision: [(402,234),(402,246),(407,257),(418,267),(436,271)],
                labels: ["AS": (426,159), "TZa": (397,188), "TZp": (397,224), "PZa": (343,204),
                         "PZpl": (346,245), "PZpm": (399,273), "CZ": (418,252)]
            )
        case .mid:
            AxialDrawing(
                frame: .init(x: 326, y: 302, width: 214, height: 218),
                mask: .init(x: 336, y: 335, width: 200, height: 154),
                anterior: [(436,339),(420,341),(405,345),(390,351),(381,357)],
                lateralAnterior: [(381,357),(370,365),(359,377),(350,391),(344,406),(342,416)],
                lateralPosterior: [(342,416),(343,433),(347,448),(355,462),(368,471),(380,477)],
                posterior: [(380,477),(395,481),(415,483),(436,483)],
                stromaEdge: [(381,357),(385,362),(386,367)],
                tzAnterior: [(369,404),(371,391),(378,377),(386,367),(397,360),(408,357),(417,358),(425,363),(431,373),(435,386),(436,404)],
                tzPosterior: [(369,404),(370,416),(375,427),(383,435),(393,440),(403,441),(414,437),(424,429),(431,418),(436,413)],
                lateralDivision: [(342,416),(351,412),(360,407),(369,404)],
                posteriorDivision: [(369,404),(369,416),(372,435),(375,449),(378,463),(380,477)],
                centralDivision: nil,
                labels: ["AS": (425,351), "TZa": (403,381), "TZp": (401,421), "PZa": (358,395),
                         "PZpl": (357,435), "PZpm": (407,463)]
            )
        case .apex:
            AxialDrawing(
                frame: .init(x: 349, y: 493, width: 171, height: 195),
                mask: .init(x: 350, y: 535, width: 172, height: 126),
                anterior: [(436,542),(423,543),(411,546),(400,551)],
                lateralAnterior: [(400,551),(385,558),(372,569),(363,583),(359,598)],
                lateralPosterior: [(359,598),(361,613),(367,628),(375,640),(387,648),(405,651)],
                posterior: [(405,651),(418,648),(429,646),(436,646)],
                stromaEdge: [(400,551),(405,555),(409,563)],
                tzAnterior: [(399,589),(400,580),(405,569),(409,563),(417,558),(425,557),(431,560),(435,567),(436,589)],
                tzPosterior: [(399,589),(401,599),(405,608),(412,615),(419,619),(427,619),(432,614),(436,608)],
                lateralDivision: [(359,598),(373,595),(388,592),(399,589)],
                posteriorDivision: [(399,589),(400,604),(402,621),(403,637),(405,651)],
                centralDivision: nil,
                labels: ["AS": (428,550), "TZa": (418,574), "TZp": (418,602), "PZa": (385,583),
                         "PZpl": (386,617), "PZpm": (421,635)]
            )
        }
    }

    // The same bounds are used for stored contour coordinates and overlay placement.
    static func frame(for level: GlandLevel) -> CGRect { drawing(for: level).frame }

    static let viewBox = CGRect(x: 24, y: 6, width: 544, height: 774)

    /// Draw the axial sectors in the original SVG's coordinate system. This replaces
    /// only the axial artwork. The overview, labels and other anatomical art remain SVG.
    static var axialSVG: String {
        GlandLevel.allCases.map { level in
            let drawing = drawing(for: level)
            let mask = drawing.mask
            let background = "<rect x=\"\(mask.minX)\" y=\"\(mask.minY)\" width=\"\(mask.width)\" height=\"\(mask.height)\" fill=\"white\"/>"
            let regions = regions(for: level)
            let frame = drawing.frame
            let paths = regions.map { region in
                let vertices = region.polygon.map { "\(frame.minX + $0.x * frame.width),\(frame.minY + $0.y * frame.height)" }.joined(separator: " ")
                let fill = switch region.reference.code {
                case "AS", "CZ": "#c6c6c6"
                case "TZa", "TZp": "#d8d8d8"
                default: "#ebebeb"
                }
                return "<polygon points=\"\(vertices)\" fill=\"\(fill)\" stroke=\"#555\" stroke-width=\"0.8\" stroke-linejoin=\"round\"/>"
            }.joined()
            let labels = regions.map { region in
                let p = region.centroid
                let fontSize = level == .apex ? 7.5 : 9.5
                return "<text x=\"\(frame.minX + p.x * frame.width)\" y=\"\(frame.minY + p.y * frame.height + 3)\" font-size=\"\(fontSize)\">\(region.reference.code)</text>"
            }.joined()
            return background + paths + "<g fill=\"#171717\" font-family=\"Helvetica,Arial,sans-serif\" text-anchor=\"middle\">\(labels)</g>"
        }.joined()
    }

    /// Asset-free axial map in the same coordinate system as the contour and click overlays.
    static var schematicSVG: String {
        let bounds = viewBox
        let levels = GlandLevel.allCases.map { level in
            let mask = drawing(for: level).mask
            return "<text x=\"\(mask.midX)\" y=\"\(mask.maxY + 25)\">\(level.locationWord)</text>"
        }.joined()
        return """
        <svg xmlns="http://www.w3.org/2000/svg" width="\(bounds.width)" height="\(bounds.height)"
             viewBox="\(bounds.minX) \(bounds.minY) \(bounds.width) \(bounds.height)">
            <rect x="\(bounds.minX)" y="\(bounds.minY)" width="\(bounds.width)" height="\(bounds.height)" fill="white"/>
            \(axialSVG)
            <g fill="#171717" font-family="Helvetica,Arial,sans-serif" text-anchor="middle" font-size="16">
                <text x="164" y="106">Radiologische Ansicht</text>
                <text x="361" y="106">R</text>
                <text x="512" y="106">L</text>
                \(levels)
            </g>
            <g fill="#555" font-family="Helvetica,Arial,sans-serif" text-anchor="middle" font-size="11">
                <text x="361" y="122">rechts</text>
                <text x="512" y="122">links</text>
            </g>
        </svg>
        """
    }

    static func compositeSVG(_ reference: String) -> String? {
        guard let labelGroup = reference.range(of: "<g id=\"sector-labels\"") else { return nil }
        var svg = reference
        svg.insert(contentsOf: axialSVG, at: labelGroup.lowerBound)
        return svg.replacingOccurrences(
            of: #"<text\b[^>]*\bdata-segment="[^"]+"[^>]*>[^<]*</text>"#,
            with: "", options: .regularExpression
        )
    }

    private static let allRegions: [GlandLevel: [SectorRegion]] = Dictionary(
        uniqueKeysWithValues: GlandLevel.allCases.map { level in
            (level, drawing(for: level).regions(level: level))
        }
    )
    private static func squaredDistance(_ a: NormalizedPoint, _ b: NormalizedPoint) -> Double {
        let dx = a.x - b.x
        let dy = a.y - b.y
        return dx * dx + dy * dy
    }
}
