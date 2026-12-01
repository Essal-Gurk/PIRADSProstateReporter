import SwiftUI

extension Color {
    static func pirads(_ score: Int?) -> Color {
        switch score {
        case 1: return .blue
        case 2: return .green
        case 3: return .yellow
        case 4: return .orange
        case 5: return .red
        default: return .secondary
        }
    }
}

struct PIRADSBadge: View {
    let score: Int?
    let isManual: Bool

    var body: some View {
        Text(score.map(String.init) ?? "–")
            .font(.headline)
            .monospacedDigit()
            .foregroundStyle(score == 3 ? Color.black : Color.white)
            .frame(width: 56, height: 24)
            .background(Color.pirads(score), in: Capsule())
            .overlay(alignment: .trailing) {
                if isManual {
                    Image(systemName: "pencil.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(score == 3 ? Color.black : Color.white)
                        .padding(.trailing, 4)
                }
            }
            .accessibilityLabel("PI-RADS \(score.map(String.init) ?? "nicht bestimmt")\(isManual ? ", manuell" : ", berechnet")")
    }
}
