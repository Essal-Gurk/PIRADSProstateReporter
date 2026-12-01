import Foundation

enum ReportDOCX {
    static let word = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
    static let fields = ["patient.name", "patient.birth_date", "patient.id", "patient.sex",
        "study.date", "study.description", "study.accession_number", "study.id",
        "referring_physician.name", "performing_physician.name", "institution.name",
        "report.text", "report.lesion_table"]
    static let builtIns = ["Praxisbrief", "Kompakt", "Läsionsübersicht"]
    static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("ProstateMRIReporter/Templates", isDirectory: true)

    struct Output {
        let data: Data
        let unknown: [String]
        let missing: [String]
    }

    enum Failure: Error { case invalidTemplate, tooLarge }

    static func userTemplates() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles])) ?? []).filter {
                $0.pathExtension.lowercased() == "docx" && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    static func fill(template: URL?, builtIn: String, values: [String: String], translate: (String) -> String = { $0 }) throws -> Output {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent("reporter-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: staging) }
        let archive = staging.appendingPathComponent("report.docx")
        var components: [String: Data]
        if let template {
            let properties = try template.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard properties.isRegularFile == true, let size = properties.fileSize, size <= 32 * 1024 * 1024
            else { throw Failure.tooLarge }
            try fm.copyItem(at: template, to: archive)
            let listing = try command("/usr/bin/unzip", ["-Z1", archive.path], in: staging)
            guard let paths = String(data: listing, encoding: .utf8) else { throw Failure.invalidTemplate }
            let entries = paths.split(separator: "\n").map(String.init)
            guard Set(entries).count == entries.count, entries.count <= 1000,
                  entries.contains("word/document.xml"), entries.contains("[Content_Types].xml"),
                  !entries.contains(where: {
                      $0.hasPrefix("/") || $0.contains("\\") || $0.split(separator: "/").contains("..") ||
                          $0.lowercased().contains("vbaproject")
                  }) else { throw Failure.invalidTemplate }
            let targets = entries.filter {
                $0 == "word/document.xml" || $0.range(of: #"^word/(header|footer)[0-9]+\.xml$"#, options: .regularExpression) != nil
            }
            components = [:]
            for entry in targets {
                components[entry] = try command("/usr/bin/unzip", ["-p", archive.path, entry], in: staging)
            }
        } else {
            components = builtInParts(builtIn, translate: translate)
        }
        var unknown = Set<String>(), missing = Set<String>()
        for (entry, content) in components {
            let data: Data
            if entry.hasPrefix("word/") && !entry.contains("/_rels/") {
                data = try replace(content, values: values, unknown: &unknown, missing: &missing)
            } else { data = content }
            let file = staging.appendingPathComponent(entry)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
        }
        _ = try command("/usr/bin/zip", ["-q", archive.path] + components.keys.sorted(), in: staging)
        return Output(data: try Data(contentsOf: archive), unknown: unknown.sorted(), missing: missing.sorted())
    }

    private static func command(_ executable: String, _ arguments: [String], in directory: URL) throws -> Data {
        let task = Process(), pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: executable)
        task.arguments = arguments
        task.currentDirectoryURL = directory
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        // Avoid user-supplied command defaults from the application's environment.
        task.environment = ["PATH": "/usr/bin:/bin", "LC_ALL": "en_US.UTF-8"]
        try task.run()
        var output = Data()
        while let chunk = try pipe.fileHandleForReading.read(upToCount: 65536), !chunk.isEmpty {
            output.append(chunk)
            if output.count > 8 * 1024 * 1024 {
                task.terminate()
                pipe.fileHandleForReading.closeFile()
                task.waitUntilExit()
                throw Failure.tooLarge
            }
        }
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw Failure.invalidTemplate }
        return output
    }

    private static func replace(_ data: Data, values: [String: String], unknown: inout Set<String>, missing: inout Set<String>) throws -> Data {
        let xml = try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever, .nodePreserveAll])
        guard xml.dtd == nil else { throw Failure.invalidTemplate }
        let paragraphs = try xml.nodes(forXPath: "//*[local-name()='p']").filter { $0.uri == word }
        let placeholders = try NSRegularExpression(pattern: #"\{\{\s*([a-zA-Z0-9_.-]+)\s*\}\}"#)
        for paragraph in paragraphs {
            // Only direct Word runs. Never join tokens across fields, nested paragraphs,
            // images or line breaks.
            var groups: [[XMLElement]] = [], group: [XMLElement] = []
            func separate() { if !group.isEmpty { groups.append(group); group = [] } }
            for child in paragraph.children ?? [] {
                guard child.localName == "r", child.uri == word else { separate(); continue }
                for node in child.children ?? [] {
                    if let element = node as? XMLElement, element.localName == "t", element.uri == word {
                        group.append(element)
                    } else if node.localName != "rPr" { separate() }
                }
            }
            separate()
            for nodes in groups {
                let original = nodes.map { $0.stringValue ?? "" }
                let joined = original.joined() as NSString
                let matches = placeholders.matches(in: joined as String, range: NSRange(location: 0, length: joined.length))
                guard !matches.isEmpty else { continue }
                let offsets = original.reduce(into: [0]) { $0.append($0.last! + ($1 as NSString).length) }
                let texts = original.map { NSMutableString(string: $0) }
                for match in matches.reversed() {
                    let key = joined.substring(with: match.range(at: 1))
                    guard fields.contains(key) else { unknown.insert(key); continue }
                    let value = values[key]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if value.isEmpty { missing.insert(key) }
                    let safe = String(String.UnicodeScalarView((value.isEmpty ? "—" : value).unicodeScalars.filter {
                        $0.value >= 32 || $0.value == 9 || $0.value == 10 || $0.value == 13
                    }))
                    var inserted = false
                    for i in nodes.indices {
                        let overlap = NSIntersectionRange(match.range, NSRange(location: offsets[i], length: offsets[i + 1] - offsets[i]))
                        guard overlap.length > 0 else { continue }
                        texts[i].replaceCharacters(in: NSRange(location: overlap.location - offsets[i], length: overlap.length), with: inserted ? "" : safe)
                        inserted = true
                    }
                }
                for i in nodes.indices where texts[i] as String != original[i] {
                    let node = nodes[i]
                    let parts = (texts[i] as String).replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines)
                    node.stringValue = parts[0]
                    if node.attribute(forName: "xml:space") == nil {
                        node.addAttribute(XMLNode.attribute(withName: "xml:space", stringValue: "preserve") as! XMLNode)
                    }
                    guard parts.count > 1, let parent = node.parent as? XMLElement else { continue }
                    var offset = node.index + 1
                    for line in parts.dropFirst() {
                        parent.insertChild(XMLElement(name: "w:br", uri: word), at: offset)
                        let text = XMLElement(name: "w:t", uri: word)
                        text.addAttribute(XMLNode.attribute(withName: "xml:space", stringValue: "preserve") as! XMLNode)
                        text.stringValue = line
                        parent.insertChild(text, at: offset + 1)
                        offset += 2
                    }
                }
            }
        }
        return xml.xmlData
    }

    private static func builtInParts(_ layout: String, translate: (String) -> String) -> [String: Data] {
        func paragraph(_ text: String, heading: Bool = false) -> String {
            let element = XMLElement(name: "w:t", stringValue: text)
            return "<w:p><w:pPr><w:spacing w:after=\"\(heading ? 230 : 100)\"/></w:pPr><w:r><w:rPr>\(heading ? "<w:b/><w:sz w:val=\"36\"/>" : "<w:sz w:val=\"22\"/>")</w:rPr>\(element.xmlString)</w:r></w:p>"
        }
        var body = paragraph(translate("Prostata-MRT"), heading: true)
        switch layout {
        case "Praxisbrief":
            body += paragraph("{{institution.name}}") + paragraph(translate("Überweiser") + "  {{referring_physician.name}}")
            body += paragraph("{{patient.name}}  ·  {{patient.birth_date}}") + paragraph(translate("Untersuchung") + "  {{study.date}}")
        case "Läsionsübersicht":
            body += paragraph("{{patient.name}}  ·  {{patient.birth_date}}  ·  {{study.date}}")
            body += paragraph(translate("Läsionsübersicht"), heading: true)
            body += paragraph("{{report.lesion_table}}")
        default:
            body += paragraph("{{patient.name}}  ·  {{patient.birth_date}}  ·  {{study.date}}")
        }
        body += paragraph("{{report.text}}")
        return [
            "[Content_Types].xml": Data(#"<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>"#.utf8),
            "_rels/.rels": Data(#"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>"#.utf8),
            "word/document.xml": Data("<w:document xmlns:w=\"\(word)\"><w:body>\(body)<w:sectPr><w:pgSz w:w=\"11906\" w:h=\"16838\"/><w:pgMar w:top=\"1200\" w:right=\"1200\" w:bottom=\"1200\" w:left=\"1200\"/></w:sectPr></w:body></w:document>".utf8)
        ]
    }
}
