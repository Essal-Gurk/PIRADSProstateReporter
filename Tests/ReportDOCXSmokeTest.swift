import Foundation

@main
enum ReportDOCXSmokeTest {
    static func main() throws {
        let destination = URL(fileURLWithPath: ".build", isDirectory: true)
        let values = [
            "patient.name": "Beispiel & <Test>",
            "patient.birth_date": "01.01.1970",
            "study.date": "30.11.2026",
            "institution.name": "Musterpraxis",
            "report.text": "Erste Zeile\nZweite Zeile",
            "report.lesion_table": "Läsion 1 · TZa mittig links · 11 mm · PI-RADS 4"
        ]
        for (index, layout) in ReportDOCX.builtIns.enumerated() {
            let result = try ReportDOCX.fill(template: nil, builtIn: layout, values: values)
            precondition(result.unknown.isEmpty)
            precondition(result.missing == (index == 0 ? ["referring_physician.name"] : []), "\(layout): \(result.missing)")
            let url = destination.appendingPathComponent("docx-smoke-\(index + 1).docx")
            try result.data.write(to: url)
            let xml = try read(url, "word/document.xml")
            precondition(xml.contains("Beispiel &amp; &lt;Test&gt;"))
            precondition(xml.contains("w:br") && xml.contains("Zweite Zeile") && !xml.contains("{{"))
        }

        let source = destination.appendingPathComponent("docx-fixture", isDirectory: true)
        let word = source.appendingPathComponent("word", isDirectory: true)
        try FileManager.default.createDirectory(at: word, withIntermediateDirectories: true)
        let document = """
        <w:document xmlns:w="\(ReportDOCX.word)"><w:body>
        <w:p><w:r><w:rPr><w:b/></w:rPr><w:t>Start {{pa</w:t></w:r>
        <w:r><w:t>tient.name}} {{study.date}}</w:t></w:r></w:p>
        <w:tbl><w:tr><w:tc><w:p><w:r><w:t>{{report.text}}</w:t></w:r></w:p></w:tc></w:tr></w:tbl>
        <w:p><w:r><w:t>{{unknown.field}}</w:t></w:r></w:p></w:body></w:document>
        """
        try Data(document.utf8).write(to: word.appendingPathComponent("document.xml"))
        let header = """
        <w:hdr xmlns:w="\(ReportDOCX.word)"><w:p><w:r><w:t>{{patient.name}}</w:t></w:r></w:p></w:hdr>
        """
        try Data(header.utf8).write(to: word.appendingPathComponent("header1.xml"))
        try Data("<Types/>".utf8).write(to: source.appendingPathComponent("[Content_Types].xml"))
        let archive = destination.appendingPathComponent("docx-fixture.docx")
        try? FileManager.default.removeItem(at: archive)
        _ = try command("/usr/bin/zip", ["-q", archive.path, "[Content_Types].xml", "word/document.xml", "word/header1.xml"], in: source)
        let result = try ReportDOCX.fill(template: archive, builtIn: "", values: values)
        precondition(result.unknown == ["unknown.field"] && result.missing.isEmpty)
        let output = destination.appendingPathComponent("docx-fixture-filled.docx")
        try result.data.write(to: output)
        let filled = try read(output, "word/document.xml")
        precondition(filled.contains("Start Beispiel &amp; &lt;Test&gt;"))
        precondition(filled.contains("w:b") && filled.contains("w:tbl") && filled.contains("30.11.2026"))
        precondition(filled.contains("Erste Zeile") && filled.contains("Zweite Zeile"))
        let filledHeader = try read(output, "word/header1.xml")
        precondition(filledHeader.contains("Beispiel &amp; &lt;Test&gt;"))
        let original = try read(archive, "word/document.xml")
        precondition(original.contains("{{pa"))
        print("DOCX layouts, split runs, header, missing fields, unknown fields and source preservation passed.")
    }

    static func read(_ archive: URL, _ part: String) throws -> String {
        String(decoding: try command("/usr/bin/unzip", ["-p", archive.path, part]), as: UTF8.self)
    }

    static func command(_ executable: String, _ arguments: [String], in directory: URL? = nil) throws -> Data {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = pipe
        process.currentDirectoryURL = directory
        try process.run()
        let result = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        precondition(process.terminationStatus == 0)
        return result
    }
}
