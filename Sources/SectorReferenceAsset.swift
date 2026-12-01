import AppKit

@MainActor
enum SectorReferenceAsset {
    private static var images: [ReporterLanguage: NSImage] = [:]

    static func image(for language: ReporterLanguage, markings: [Lesion]? = nil, referenceURL: URL? = nil) -> NSImage? {
        let isCacheable = markings == nil && referenceURL == nil
        if isCacheable, let image = images[language] { return image }
        let url = referenceURL ?? Bundle(for: ProstateMRIReporter.self)
            .url(forResource: "PI-RADS-sector-reference", withExtension: "svg")
        let reference = url.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        var svg = reference.flatMap(SectorGeometry.compositeSVG) ?? SectorGeometry.schematicSVG
        for label in ["rechts", "links", "basal", "mittig", "apikal", "Samenblasen", "Urethra", "Radiologische Ansicht"] {
            let translated = language.text(label)
                .replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
            svg = svg.replacingOccurrences(of: ">\(label)</text>", with: ">\(translated)</text>")
        }
        if let markings, let end = svg.range(of: "</svg>", options: .backwards) {
            svg.insert(contentsOf: exportMarkings(markings), at: end.lowerBound)
        }
        let image = NSImage(data: Data(svg.utf8))
        if isCacheable, let image { images[language] = image }
        return image
    }

    private static func exportMarkings(_ lesions: [Lesion]) -> String {
        var anchors: [CGPoint] = []
        var badges: [String] = []
        let polygons = lesions.enumerated().map { index, lesion in
            let color = switch lesion.pirads {
            case 1: "#1475e5"
            case 2: "#208130"
            case 3: "#937300"
            case 4: "#d36513"
            case 5: "#cc2530"
            default: "#575757"
            }
            return GlandLevel.allCases.map { level in
                let frame = SectorGeometry.frame(for: level)
                let contour = lesion.contour(at: level)
                let regions = SectorGeometry.regions(for: level).filter {
                    lesion.allAffectedSectors.contains($0.reference)
                }
                let shapes = contour.count >= 3 ? [contour] : regions.map(\.polygon)
                return shapes.enumerated().compactMap { shapeIndex, points -> String? in
                    guard let anchor = contour.count >= 3 ? points.first : regions[shapeIndex].centroid as NormalizedPoint?
                    else { return nil }
                    let vertices = points.map { "\(frame.minX + $0.x * frame.width),\(frame.minY + $0.y * frame.height)" }.joined(separator: " ")
                    let x = frame.minX + anchor.x * frame.width
                    let anchorY = frame.minY + anchor.y * frame.height
                    let preferredY = contour.count >= 3 ? anchorY : anchorY - 11
                    var badgeY = preferredY
                    while anchors.contains(where: { hypot($0.x - x, $0.y - badgeY) < 12 }) { badgeY -= 12 }
                    anchors.append(CGPoint(x: x, y: badgeY))
                    if badgeY != preferredY {
                        badges.append("<line x1=\"\(x)\" y1=\"\(anchorY)\" x2=\"\(x)\" y2=\"\(badgeY)\" stroke=\"\(color)\"/>")
                    }
                    badges.append("""
                    <circle cx="\(x)" cy="\(badgeY)" r="6" fill="\(color)" stroke="white" stroke-width="0.8"/>
                    <text x="\(x)" y="\(badgeY + 3)" text-anchor="middle" font-family="Helvetica,Arial,sans-serif" font-weight="bold" font-size="8" fill="white">\(index + 1)</text>
                    """
                    )
                    return "<polygon points=\"\(vertices)\" fill=\"\(color)\" fill-opacity=\"0.22\" stroke=\"\(color)\" stroke-width=\"2\"/>"
                }.joined()
            }.joined()
        }.joined()
        return polygons + badges.joined()
    }
}
