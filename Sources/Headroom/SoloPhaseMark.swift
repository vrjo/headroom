import SwiftUI

/// Kompakte Phasenmarkierung: ein kleiner, quadratischer, abgerundeter Buchstabe
/// mit optionalem Modelllabel daneben.
struct SoloPhaseMark: View {
    let letter: String
    let details: String
    var modelLabel: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            Text(letter)
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundColor(Nebula.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: 14, height: 14)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Nebula.hair)
                )

            if let modelLabel, !modelLabel.isEmpty {
                Text(modelLabel)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundColor(Nebula.body)
                    .lineLimit(1)
            }
        }
        .fixedSize()
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(details)
        .help(details)
    }
}

extension SoloTaskBadge {
    var phaseLetter: String { phasePresentation.letter }

    var shortModelLabel: String {
        HistoryText.trackLabel(role: "Modell", model: modelInfo.model, effort: modelInfo.effort)
    }

    var phaseDetails: String {
        let model = ModelName.text(modelInfo)
            ?? ["Unbekanntes Modell", modelInfo.effort].compactMap { $0 }.joined(separator: " · ")
        return [model, phasePresentation.title, topic].compactMap { $0 }.joined(separator: " · ")
    }

    private var phasePresentation: (letter: String, title: String) {
        switch phase {
        case .plan: return ("P", "Planung")
        case .build: return ("U", "Umsetzung")
        case .review: return ("R", "Review")
        case .image: return ("B", "Bildprüfung")
        case .test: return ("T", "Test")
        }
    }
}

extension SoloPhaseMark {
    init(badge: SoloTaskBadge, showsModel: Bool = false) {
        self.init(letter: badge.phaseLetter, details: badge.phaseDetails,
                  modelLabel: showsModel ? badge.shortModelLabel : nil)
    }
}

struct SoloPhaseMarks: View {
    let badges: [SoloTaskBadge]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            marks(showsModels: true)
            marks(showsModels: false)
            if badges.count > 1 {
                SoloPhaseMark(letter: "…", details: badges.map(\.phaseDetails).joined(separator: "\n"))
            }
        }
    }

    private func marks(showsModels: Bool) -> some View {
        HStack(spacing: 4) {
            ForEach(badges) { badge in
                SoloPhaseMark(badge: badge, showsModel: showsModels)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}
