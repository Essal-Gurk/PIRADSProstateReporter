import AppKit
import SwiftUI

enum ScoreGuideKind: String, Identifiable {
    case t2 = "T2"
    case dwi = "DWI"
    case dce = "DCE"

    var id: String { rawValue }
}

struct ScoreGuideRequest: Identifiable {
    let lesionID: UUID
    let lesionNumber: Int
    let kind: ScoreGuideKind

    var id: String { "\(lesionID.uuidString)-\(kind.rawValue)" }
}

private struct ScoreGuideEntry: Identifiable {
    let id: String
    let badge: String
    let german: String
    let english: String
    let imageName: String
    let score: Int?
    let dce: DCEStatus?
}

struct ScoreGuideView: View {
    @AppStorage(ReporterLanguage.preferenceKey) private var uiLanguage = ReporterLanguage.de

    private func tr(_ key: String, _ arguments: String...) -> String {
        uiLanguage.text(key, arguments)
    }
    @Environment(\.dismiss) private var dismiss
    @Binding var lesion: Lesion
    let lesionNumber: Int
    let kind: ScoreGuideKind

    private var criteriaZone: ProstateZone? { lesion.effectivePIRADSCriteriaZone }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let criteriaZone {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(entries(for: criteriaZone)) { entry in
                            ScoreGuideCard(
                                entry: entry,
                                isSelected: isSelected(entry),
                                select: { apply(entry) }
                            )
                        }
                        if kind == .dce {
                            Button(tr("DCE nicht beurteilbar")) {
                                lesion.dce = .unavailable
                                dismiss()
                            }
                            .buttonStyle(.bordered)
                            .padding(.top, 4)
                        }
                    }
                    .padding(16)
                }
            } else {
                ContentUnavailableView(
                    tr("Ursprungszone auswählen"),
                    systemImage: "square.grid.2x2",
                    description: Text(tr("Für die korrekten PI-RADS-Kriterien muss zuerst PZ oder TZ gewählt werden."))
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            footer
        }
        .frame(minWidth: 760, idealWidth: 940, minHeight: 620, idealHeight: 760)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(tr("{0}-Bewertung · Läsion {1}", kind.rawValue, String(lesionNumber)))
                        .font(.title2.bold())
                    Text(tr("Kriterium und Beispielbild bilden jeweils eine gemeinsame, anklickbare Auswahl."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(tr("Schließen"), systemImage: "xmark") { dismiss() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help(tr("Bewertungsdialog schließen"))
            }

            HStack(spacing: 12) {
                Text(tr("Angewandte PI-RADS-Kriterien:"))
                    .font(.headline)
                Picker(tr("Angewandte PI-RADS-Kriterien"), selection: criteriaZoneBinding) {
                    Text(tr("Periphere Zone (PZ)")).tag(Optional(ProstateZone.pz))
                    Text(tr("Transitionszone (TZ)")).tag(Optional(ProstateZone.tz))
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(maxWidth: 420)
                Spacer()
            }

            if lesion.zone == nil {
                Label(
                    tr("Kriterienzone und anatomische Zone werden getrennt erfasst."),
                    systemImage: "exclamationmark.triangle"
                )
                .font(.caption)
                .foregroundStyle(.orange)
            } else if lesion.zone != criteriaZone {
                Label(
                    tr("Kriterienzone und anatomische Zone werden getrennt erfasst."),
                    systemImage: "info.circle"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(16)
    }

    private var footer: some View {
        HStack {
            Label(tr("Referenzbeispiele unterstützen die Einstufung; maßgeblich bleibt die aktuelle Untersuchung."), systemImage: "stethoscope")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button(tr("Wert löschen")) {
                switch kind {
                case .t2: lesion.t2Score = nil
                case .dwi: lesion.dwiScore = nil
                case .dce: lesion.dce = nil
                }
                dismiss()
            }
            .buttonStyle(.bordered)
        }
        .padding(12)
    }

    private var criteriaZoneBinding: Binding<ProstateZone?> {
        Binding(
            get: { lesion.effectivePIRADSCriteriaZone },
            set: { newZone in
                lesion.setPIRADSCriteriaZone(newZone)
            }
        )
    }

    private func isSelected(_ entry: ScoreGuideEntry) -> Bool {
        switch kind {
        case .t2: return lesion.t2Score == entry.score
        case .dwi: return lesion.dwiScore == entry.score
        case .dce: return lesion.dce == entry.dce
        }
    }

    private func apply(_ entry: ScoreGuideEntry) {
        switch kind {
        case .t2: lesion.t2Score = entry.score
        case .dwi: lesion.dwiScore = entry.score
        case .dce: lesion.dce = entry.dce
        }
        dismiss()
    }

    private func entries(for zone: ProstateZone) -> [ScoreGuideEntry] {
        switch (kind, zone) {
        case (.t2, .tz): return Self.t2TZ
        case (.t2, .pz): return Self.t2PZ
        case (.dwi, .tz): return Self.dwiTZ
        case (.dwi, .pz): return Self.dwiPZ
        case (.dce, .tz): return Self.dceTZ
        case (.dce, .pz): return Self.dcePZ
        case (_, .asZone), (_, .cz): return []
        }
    }
}

private struct ScoreGuideCard: View {
    let entry: ScoreGuideEntry
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        let image = loadImage()
        Button(action: select) {
            HStack(alignment: .center, spacing: 18) {
                badge
                text
                Spacer(minLength: 12)
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 230, height: 150)
                        .background(Color.black.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .accessibilityLabel("MRT-Referenzbild zum Kriterium")
                }
            }
            .padding(14)
            .frame(minHeight: image == nil ? 60 : 178)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(cardTint.opacity(isSelected ? 0.16 : 0.05), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(isSelected ? cardTint : Color.secondary.opacity(0.25), lineWidth: isSelected ? 2 : 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(entry.badge): \(entry.german)")
        .accessibilityHint("Auswählen und in die Läsionstabelle übernehmen")
    }

    private func loadImage() -> NSImage? {
        let bundle = Bundle(for: ProstateMRIReporter.self)
        guard let url = bundle.url(forResource: entry.imageName, withExtension: "png", subdirectory: "ScoreGuides")
        else { return nil }
        return NSImage(contentsOf: url)
    }

    private var badge: some View {
        Text(entry.badge)
            .font(.title2.bold())
            .foregroundStyle(cardTint)
            .frame(width: 40, height: 40)
            .background(cardTint.opacity(0.15), in: Circle())
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(entry.german)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
            Text(entry.english)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var cardTint: Color {
        if let score = entry.score { return .pirads(score) }
        return entry.dce == .positive ? .red : .secondary
    }
}

private extension ScoreGuideView {
    static let t2TZ = [
        entry("t2-tz-1", "1", "Normal erscheinende TZ (selten): homogenes intermediäres Signal oder rundes, vollständig gekapseltes Knötchen (typisches Knötchen).", "Normal appearing TZ (rare) – homogeneous intermediate signal intensity, OR a round, completely encapsulated nodule (typical nodule).", "t2_tz_1", 1),
        entry("t2-tz-2", "2", "Überwiegend gekapseltes Knötchen oder homogen umschriebenes Knötchen ohne Kapsel (atypisches Knötchen) oder homogen leicht hypointenses Areal zwischen Knötchen.", "A mostly encapsulated nodule OR a homogeneous circumscribed nodule without encapsulation (atypical nodule) OR a homogeneous mildly hypointense area between nodules.", "t2_tz_2", 2),
        entry("t2-tz-3", "3", "Heterogene Signalintensität mit unscharfen Rändern; umfasst Befunde, die die Kriterien für 2, 4 oder 5 nicht erfüllen.", "Heterogeneous signal intensity with obscured margins. Includes others that do not qualify as 2, 4, or 5.", "t2_tz_3", 3),
        entry("t2-tz-4", "4", "Linsenförmig oder nicht umschrieben, homogen mäßig hypointens und < 1,5 cm im größten Durchmesser.", "Lenticular or non-circumscribed, homogeneous, moderately hypointense, and <1.5 cm in greatest dimension.", "t2_tz_4", 4),
        entry("t2-tz-5", "5", "Wie Score 4, jedoch ≥ 1,5 cm im größten Durchmesser oder definitive extraprostatische Ausdehnung/invasives Verhalten.", "Same as 4 but ≥1.5 cm in greatest dimension or definite extraprostatic extension/invasive behavior.", "t2_tz_5", 5)
    ]

    static let t2PZ = [
        entry("t2-pz-1", "1", "Gleichmäßig hyperintense Signalintensität (normal).", "Uniform hyperintense signal intensity (normal).", "t2_pz_1", 1),
        entry("t2-pz-2", "2", "Linear, keilförmig oder diffus leicht hypointens, meist mit unscharfer Begrenzung.", "Linear, wedge-shaped, or diffuse mild hypointensity, usually indistinct margin.", "t2_pz_2", 2),
        entry("t2-pz-3", "3", "Heterogene Signalintensität oder nicht umschriebene, rundliche, mäßige Hypointensität.", "Heterogeneous signal intensity or non-circumscribed, rounded, moderate hypointensity.", "t2_pz_3", 3),
        entry("t2-pz-4", "4", "Umschriebener, homogen mäßig hypointenser Fokus beziehungsweise Raumforderung, auf die Prostata begrenzt und < 1,5 cm im größten Durchmesser.", "Circumscribed, homogeneous moderate hypointense focus/mass confined to prostate and <1.5 cm in greatest dimension.", "t2_pz_4", 4),
        entry("t2-pz-5", "5", "Wie Score 4, jedoch ≥ 1,5 cm im größten Durchmesser oder definitive extraprostatische Ausdehnung/invasives Verhalten.", "Same as 4 but ≥1.5 cm in greatest dimension or definite extraprostatic extension/invasive behavior.", "t2_pz_5", 5)
    ]

    static let dwiTZ = [
        entry("dwi-tz-1", "1", "Keine Auffälligkeit in ADC und DWI mit hohem b-Wert.", "No abnormality (i.e. normal) on ADC and high b-value DWI.", "dwi_tz_1", 1),
        entry("dwi-tz-2", "2", "Linear/keilförmig hypointens in ADC und/oder linear/keilförmig hyperintens in der DWI mit hohem b-Wert; nicht fokale Signalalteration.", "Linear/wedge-shaped hypointense on ADC and/or linear/wedge-shaped hyperintense on high b-value DWI; non-focal hypointense on ADC and/or hyperintense on high b-value DWI.", "dwi_tz_2", 2),
        entry("dwi-tz-3", "3", "Fokal und vom Hintergrund abgrenzbar hypointens in ADC und/oder fokal hyperintens in der DWI mit hohem b-Wert; deutlich auffällig in einer, aber nicht in beiden Sequenzen.", "Focal (discrete and different from the background) hypointense on ADC and/or focal hyperintense on high b-value DWI; may be markedly hypointense on ADC OR markedly hyperintense on high b-value DWI, but not both.", "dwi_tz_3", 3),
        entry("dwi-tz-4", "4", "Fokal deutlich hypointens in ADC UND deutlich hyperintens in der DWI mit hohem b-Wert; < 1,5 cm im größten Durchmesser.", "Focal markedly hypointense on ADC AND markedly hyperintense on high b-value DWI; <1.5 cm in greatest dimension.", "dwi_tz_4", 4),
        entry("dwi-tz-5", "5", "Wie Score 4, jedoch ≥ 1,5 cm im größten Durchmesser oder definitive extraprostatische Ausdehnung/invasives Verhalten.", "Same as 4 but ≥1.5 cm in greatest dimension or definite extraprostatic extension/invasive behavior.", "dwi_tz_5", 5)
    ]

    static let dwiPZ = [
        entry("dwi-pz-1", "1", "Keine Auffälligkeit in ADC und DWI mit hohem b-Wert.", "No abnormality (i.e. normal) on ADC and high b-value DWI.", "dwi_pz_1", 1),
        entry("dwi-pz-2", "2", "Linear/keilförmig hypointens in ADC und/oder linear/keilförmig hyperintens in der DWI mit hohem b-Wert.", "Linear/wedge-shaped hypointense on ADC and/or linear/wedge-shaped hyperintense on high b-value DWI.", "dwi_pz_2", 2),
        entry("dwi-pz-3", "3", "Fokal und vom Hintergrund abgrenzbar hypointens in ADC und/oder fokal hyperintens in der DWI mit hohem b-Wert; deutlich auffällig in einer, aber nicht in beiden Sequenzen.", "Focal (discrete and different from the background) hypointense on ADC and/or focal hyperintense on high b-value DWI; may be markedly hypointense on ADC OR markedly hyperintense on high b-value DWI, but not both.", "dwi_pz_3", 3),
        entry("dwi-pz-4", "4", "Fokal deutlich hypointens in ADC UND deutlich hyperintens in der DWI mit hohem b-Wert; < 1,5 cm im größten Durchmesser.", "Focal markedly hypointense on ADC AND markedly hyperintense on high b-value DWI; <1.5 cm in greatest dimension.", "dwi_pz_4", 4),
        entry("dwi-pz-5", "5", "Wie Score 4, jedoch ≥ 1,5 cm im größten Durchmesser oder definitive extraprostatische Ausdehnung/invasives Verhalten.", "Same as 4 but ≥1.5 cm in greatest dimension or definite extraprostatic extension/invasive behavior.", "dwi_pz_5", 5)
    ]

    static let dceTZ = dceEntries(prefix: "dce_tz")
    static let dcePZ = dceEntries(prefix: "dce_pz")

    static func entry(_ id: String, _ badge: String, _ german: String, _ english: String, _ imageName: String, _ score: Int) -> ScoreGuideEntry {
        ScoreGuideEntry(id: id, badge: badge, german: german, english: english, imageName: imageName, score: score, dce: nil)
    }

    static func dceEntries(prefix: String) -> [ScoreGuideEntry] {
        [
            ScoreGuideEntry(
                id: "\(prefix)-negative",
                badge: "−",
                german: "Keine frühe oder zeitgleiche Anreicherung; oder diffuse multifokale Anreicherung ohne Entsprechung zu einem fokalen Befund in T2W und/oder DWI; oder fokale Anreicherung entsprechend einer Läsion mit BPH-Merkmalen in T2W (einschließlich extrudierter BPH in der PZ).",
                english: "No early or contemporaneous enhancement; or diffuse multifocal enhancement NOT corresponding to a focal finding on T2W and/or DWI; or focal enhancement corresponding to a lesion demonstrating features of BPH on T2WI (including features of extruded BPH in the PZ).",
                imageName: "\(prefix)_negative",
                score: nil,
                dce: .negative
            ),
            ScoreGuideEntry(
                id: "\(prefix)-positive",
                badge: "+",
                german: "Fokale Anreicherung; früher oder zeitgleich zur Anreicherung des angrenzenden normalen Prostatagewebes; und korrespondierend zu einem suspekten Befund in T2W und/oder DWI.",
                english: "Focal, and; earlier than or contemporaneously with enhancement of adjacent normal prostatic tissues, and; corresponds to suspicious finding on T2W and/or DWI.",
                imageName: "\(prefix)_positive",
                score: nil,
                dce: .positive
            )
        ]
    }
}
