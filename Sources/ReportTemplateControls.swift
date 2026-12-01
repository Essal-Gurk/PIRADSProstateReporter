import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ReportTemplateControls: View {
    @AppStorage(ReporterLanguage.preferenceKey) private var language = ReporterLanguage.de
    @AppStorage("ProstateMRIReporter.template") private var selection = "Kompakt"
    @State private var templates: [URL] = []
    @State private var selectedField = "patient.name"
    @State private var status = ""
    let onExport: (URL?, String, Bool) -> Void
    let onTextExport: () -> Void

    static var docx: UTType { UTType(filenameExtension: "docx") ?? .item }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Picker("DOCX", selection: $selection) {
                    ForEach(ReportDOCX.builtIns, id: \.self) { Text(language.text($0)).tag($0) }
                    ForEach(templates, id: \.self) { Text($0.deletingPathExtension().lastPathComponent).tag($0.lastPathComponent) }
                }.fixedSize()
                Button(language.text("Vorlage importieren …"), action: importTemplate)
                Button(language.text("Vorlagenordner öffnen")) {
                    do {
                        try FileManager.default.createDirectory(at: ReportDOCX.folder, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(ReportDOCX.folder)
                    } catch { status = language.text("Vorlagenordner nicht verfügbar.") }
                }
                Button { refreshTemplates() } label: { Image(systemName: "arrow.clockwise") }
                    .help(language.text("Vorlagen neu laden"))
                Button(language.text("Datenfelder prüfen")) { export(checkOnly: true) }
                Button(language.text("DOCX speichern …")) { export(checkOnly: false) }
                    .help(language.text("Speichert den Befund im gewählten Word-Layout."))
                Button(language.text("Klartext speichern …"), action: onTextExport)
                    .help(language.text("Speichert den Befund als UTF-8-Klartextdatei."))
            }
            HStack(spacing: 10) {
                Picker(language.text("Datenfeld"), selection: $selectedField) {
                    ForEach(ReportDOCX.fields, id: \.self) { Text(verbatim: $0).tag($0) }
                }.fixedSize()
                Button(language.text("Datenfeld kopieren")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString("{{\(selectedField)}}", forType: .string)
                }
            }
            if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary) }
        }
        .onAppear { refreshTemplates() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refreshTemplates() }
    }

    private func export(checkOnly: Bool) {
        if ReportDOCX.builtIns.contains(selection) { onExport(nil, selection, checkOnly) }
        else if let url = templates.first(where: { $0.lastPathComponent == selection }) { onExport(url, "", checkOnly) }
        else { refreshTemplates() }
    }

    private func refreshTemplates() {
        templates = ReportDOCX.userTemplates()
        if !ReportDOCX.builtIns.contains(selection), !templates.contains(where: { $0.lastPathComponent == selection }) {
            selection = "Kompakt"
        }
    }

    private func importTemplate() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [Self.docx]
        panel.allowsMultipleSelection = false
        panel.begin { response in
            guard response == .OK, let source = panel.url else { return }
            do {
                _ = try ReportDOCX.fill(template: source, builtIn: "", values: [:])
                let fm = FileManager.default
                try fm.createDirectory(at: ReportDOCX.folder, withIntermediateDirectories: true)
                var target = ReportDOCX.folder.appendingPathComponent(source.lastPathComponent)
                if source.standardizedFileURL != target.standardizedFileURL {
                    if fm.fileExists(atPath: target.path) {
                        target = ReportDOCX.folder.appendingPathComponent(
                            "\(source.deletingPathExtension().lastPathComponent)-\(UUID().uuidString.prefix(6)).docx")
                    }
                    try fm.copyItem(at: source, to: target)
                }
                refreshTemplates()
                selection = target.lastPathComponent
                status = ""
            } catch { status = language.text("DOCX-Vorlage konnte nicht gelesen werden.") }
        }
    }
}
