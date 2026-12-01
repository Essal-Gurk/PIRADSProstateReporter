import AppKit
import CoreText

struct ReportPDFOptions {
    var map = true
    var lesions = true
    var annex = true
}

struct ReportROIImage {
    let pixels: CGImage
    let outline: [CGPoint]
    let closed: Bool
    let displayAspect: CGFloat
}

enum ReportPDFError: Error { case renderingFailed }

@MainActor
enum ReportPDF {
    static func render(
        body: String, lesions: [Lesion], options: ReportPDFOptions, language: ReporterLanguage,
        map: NSImage?, roiImage: (ViewerROILink) -> ReportROIImage?,
        keyImage: (LesionKeyImage) -> ReportROIImage? = { _ in nil }
    ) throws -> Data {
        let output = NSMutableData()
        var page = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let consumer = CGDataConsumer(data: output),
              let context = CGContext(consumer: consumer, mediaBox: &page, nil)
        else { throw ReportPDFError.renderingFailed }
        let left: CGFloat = 42
        let width: CGFloat = 511
        let bottom: CGFloat = 47
        var y: CGFloat = 0
        var pageNumber = 0

        func attributes(size: CGFloat, bold: Bool = false) -> [NSAttributedString.Key: Any] {
            [.font: bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size),
             .foregroundColor: NSColor.black]
        }

        func startPage() {
            if pageNumber > 0 { context.endPDFPage() }
            context.beginPDFPage(nil)
            pageNumber += 1
            let footer = CTLineCreateWithAttributedString(NSAttributedString(string: "\(pageNumber)", attributes: attributes(size: 9)))
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: page.midX, y: 25)
            CTLineDraw(footer, context)
            y = page.height - 44
        }

        func reserve(_ height: CGFloat) {
            if y - height < bottom { startPage() }
        }

        func text(_ string: String, size: CGFloat = 10.5, bold: Bool = false, spacing: CGFloat = 9) throws {
            let content = NSAttributedString(string: string, attributes: attributes(size: size, bold: bold))
            let setter = CTFramesetterCreateWithAttributedString(content)
            var start = 0
            while start < content.length {
                reserve(size * 2)
                let area = CGRect(x: left, y: bottom, width: width, height: y - bottom)
                let frame = CTFramesetterCreateFrame(setter, CFRange(location: start, length: 0),
                    CGPath(rect: area, transform: nil), nil)
                let visible = CTFrameGetVisibleStringRange(frame)
                guard visible.length > 0 else { throw ReportPDFError.renderingFailed }
                context.textMatrix = .identity
                CTFrameDraw(frame, context)
                start += visible.length
                if start < content.length { startPage() }
                else {
                    let lines = CTFrameGetLines(frame) as NSArray
                    var origin = CGPoint.zero
                    CTFrameGetLineOrigins(frame, CFRange(location: lines.count - 1, length: 1), &origin)
                    y = bottom + origin.y - spacing
                }
            }
        }

        startPage()
        try text(body)

        if options.map {
            if let map, map.size.width > 0, map.size.height > 0 {
                let height: CGFloat = 630
                let imageWidth = height * map.size.width / map.size.height
                reserve(height + 45)
                try text(language.text("PI-RADS-v2.1-Sektorkarte"), size: 15, bold: true, spacing: 15)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
                map.draw(in: CGRect(x: (page.width - imageWidth) / 2, y: y - height,
                                    width: imageWidth, height: height))
                NSGraphicsContext.restoreGraphicsState()
                y -= height + 18
            } else {
                try text(language.text("Referenzzeichnung fehlt"))
            }
        }

        if options.lesions {
            reserve(85)
            try text(language.text("Läsionstabelle"), size: 15, bold: true, spacing: 14)
            for (index, lesion) in lesions.enumerated() {
                let location = language.location(lesion)
                let size = lesion.diameter.isEmpty ? "–" : "\(lesion.diameter) mm"
                let mode = lesion.manualPIRADS ? " (\(language.text("Manuell")))" : ""
                let dce = switch lesion.dce {
                case .positive: "+"
                case .negative: "−"
                case .unavailable: language.text("nicht beurteilbar")
                case nil: "–"
                }
                reserve(68)
                try text("\(language.text("Läsion")) \(index + 1) · \(location)", bold: true)
                try text("\(language.text("Ausdehnung")) \(language.extent(lesion))\n\(size) · T2 \(lesion.t2Score.map(String.init) ?? "–") · DWI \(lesion.dwiScore.map(String.init) ?? "–") · DCE \(dce) · PI-RADS \(lesion.pirads.map(String.init) ?? "–")\(mode)", spacing: 17)
            }
        }

        if options.annex {
            reserve(75)
            try text(language.text("Bildanhang"), size: 15, bold: true, spacing: 14)
            var hasLinks = false
            for (index, lesion) in lesions.enumerated() {
                let sequences = ROISequenceType.allCases
                let links = lesion.allViewerROILinks.sorted { first, second in
                    let a = first.sequence.flatMap { sequences.firstIndex(of: $0) } ?? sequences.count
                    let b = second.sequence.flatMap { sequences.firstIndex(of: $0) } ?? sequences.count
                    if a != b { return a < b }
                    return first.compactLabel.localizedStandardCompare(second.compactLabel) == .orderedAscending
                }
                guard !links.isEmpty || lesion.linkedROIID != nil || lesion.keyImage != nil else { continue }
                hasLinks = true
                reserve(75)
                let heading = "\(language.text("Läsion")) \(index + 1)"
                try text(heading, bold: true)
                var attachments: [(label: String, image: ReportROIImage?)] = []
                if let key = lesion.keyImage {
                    attachments.append(("\(language.text("Keyimage")) · \(key.seriesLabel) · \(language.text("Bild")) \(key.instanceNumber.map(String.init) ?? "–")", keyImage(key)))
                }
                let hasUsableKeyImage = attachments.first?.image != nil
                if !hasUsableKeyImage {
                    attachments += links.map { link in
                        let label = "\(link.sequence?.rawValue ?? "–") · \(link.orientation.map { language.text($0.displayName) } ?? "–") · \(language.text("Serie")) \(link.seriesNumber.map(String.init) ?? "–") · \(language.text("Bild")) \(link.instanceNumber.map(String.init) ?? "–") · \(link.roiName)"
                        return (label, roiImage(link))
                    }
                }
                for (attachmentIndex, attachment) in attachments.enumerated() {
                    let (label, image) = attachment
                    let aspect = image?.displayAspect ?? 1
                    let height: CGFloat = image == nil ? 0 : min(hasUsableKeyImage ? 330 : 220, width / aspect)
                    let previousPage = pageNumber
                    reserve(height + 72)
                    if pageNumber != previousPage { try text(heading, bold: true) }
                    try text(label)
                    if let image {
                        if y - height < bottom { startPage(); try text(heading, bold: true); try text(label) }
                        let rect = CGRect(x: left, y: y - height, width: height * aspect, height: height)
                        context.interpolationQuality = .high
                        context.draw(image.pixels, in: rect)
                        let points = image.outline.map { CGPoint(x: rect.minX + $0.x * rect.width, y: rect.maxY - $0.y * rect.height) }
                        if let first = points.first {
                            let path = CGMutablePath()
                            if points.count == 1 {
                                path.addEllipse(in: CGRect(x: first.x - 3, y: first.y - 3, width: 6, height: 6))
                            } else {
                                path.addLines(between: points)
                                if image.closed { path.closeSubpath() }
                            }
                            context.addPath(path)
                            context.setStrokeColor(NSColor.systemOrange.cgColor)
                            context.setLineWidth(1.6)
                            context.strokePath()
                        }
                        y -= height + 18
                    } else {
                        try text(language.text(attachmentIndex == 0 && lesion.keyImage != nil
                            ? "Keyimage nicht verfügbar" : "ROI-Bild nicht verfügbar"))
                    }
                }
                if !hasUsableKeyImage && lesion.linkedROIID != nil {
                    try text("\(lesion.linkedROIName ?? "ROI") · \(language.text("Serie")) \(lesion.seriesNumber.isEmpty ? "–" : lesion.seriesNumber) · \(language.text("Bild")) \(lesion.imageNumber.isEmpty ? "–" : lesion.imageNumber)\n\(language.text("ROI-Bild nicht verfügbar"))")
                }
            }
            if !hasLinks { try text(language.text("Noch keine sequenzspezifische ROI verknüpft.")) }
        }
        context.endPDFPage()
        context.closePDF()
        return output as Data
    }
}
