import SwiftUI
import UIKit

/// Teilen-Bild für den Trainer (E38): nur Bewegungsverteilung aus `TrainerShareCard` – keine Gesundheitswerte, keine
/// Koordinaten, keine Bewertung, keine Laufspur. Hochformat ~1200 px breit, Schrift ab 11 pt – lesbar nach Messenger-Kompression.
enum TrainerShareImage {
    @MainActor
    static func render(card: TrainerShareCard, heatmap: Heatmap, pitch: Pitch, center: PitchPosition?) -> UIImage? {
        let renderer = ImageRenderer(content: TrainerShareView(card: card, heatmap: heatmap, pitch: pitch, center: center))
        renderer.scale = 3
        return renderer.uiImage
    }
}

struct TrainerShareView: View {
    let card: TrainerShareCard
    let heatmap: Heatmap
    let pitch: Pitch
    let center: PitchPosition?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Label("PlayerPulse", systemImage: "waveform.path.ecg")
                    .font(.caption.bold())
                    .foregroundStyle(Palette.brand)
                Spacer()
                Text(card.date).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(card.title).font(.system(size: 16, weight: .bold))
                Text(([card.pitchName] + [card.position.map { "Position: \($0)" }].compactMap { $0 }).joined(separator: " · "))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 4) {
                    Text(card.top).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    HeatmapCanvas(heatmap: heatmap, pitch: pitch, trail: nil, marks: center.map { [.init(position: $0, label: nil)] } ?? [])
                        .frame(width: 205)
                    Text(card.bottom).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    HStack(spacing: 4) {
                        Text(String(localized: "wenig"))
                        LinearGradient(colors: [0.05, 0.3, 0.55, 0.8, 1].map(HeatmapCanvas.color), startPoint: .leading, endPoint: .trailing)
                            .frame(height: 5)
                            .clipShape(.capsule)
                        Text(String(localized: "viel"))
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 205)
                    if center != nil {
                        Text("◎ Schwerpunkt (Mittelwert)").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    rows(String(localized: "Drittel"), card.thirds)
                    if !card.lanes.isEmpty { rows(String(localized: "Korridore"), card.lanes) }
                    Text(card.orientation).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            Text("\(TrainerShareCard.disclaimer) \(card.quality).")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(width: 420)
        .background(Color(red: 0.06, green: 0.07, blue: 0.08))
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    private func rows(_ title: String, _ rows: [TrainerShareCard.Row]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased()).font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
            ForEach(rows, id: \.label) { row in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(row.label).font(.system(size: 12))
                        Spacer(minLength: 4)
                        Text("≈ \(row.percent) %").font(.system(size: 12).monospacedDigit())
                    }
                    ShareBar(share: Double(row.percent) / 100)
                        .frame(height: 5)
                }
            }
        }
    }
}

/// Vorschau des Bilds mit dem iOS-Teilen-Menü (WhatsApp, AirDrop, Mail …).
struct SharePreviewSheet: View {
    let image: UIImage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(.rect(cornerRadius: 12))
                    .padding()
                Text(TrainerShareCard.contents)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
            }
            .navigationTitle("Für Trainer teilen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: Image(uiImage: image), preview: SharePreview(String(localized: "PlayerPulse Heatmap"), image: Image(uiImage: image)))
                }
            }
        }
    }
}
