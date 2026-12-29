import SwiftUI

/// Presentata una sola volta al primo avvio (vedi `hasCompletedOnboarding` in `RangefinderApp`):
/// spiega le due cose meno scontate dell'app, LUT e accessorio Bluetooth, senza bloccare chi
/// vuole solo scattare — un tap su "Inizia" basta a chiuderla per sempre.
struct OnboardingView: View {
    let onFinish: () -> Void

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                content.frame(minHeight: geo.size.height)
            }
        }
        .background(Color.black.ignoresSafeArea())
    }

    private var content: some View {
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: 8) {
                Image(systemName: "viewfinder")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(.yellow)
                Text("Benvenuto in Bellowscope")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
            }
            .padding(.bottom, 44)

            VStack(alignment: .leading, spacing: 28) {
                OnboardingRow(
                    systemImage: "camera.filters",
                    title: String(localized: "Le tue LUT, vere"),
                    detail: String(localized: "Importa file .cube — lo stesso formato di DaVinci Resolve — dal pannello Impostazioni per vedere il tuo look applicato dal vivo nel mirino e incorporato nelle foto salvate.")
                )
                OnboardingRow(
                    systemImage: "dial.min",
                    title: String(localized: "Accessorio Bluetooth (opzionale)"),
                    detail: String(localized: "Collega un accessorio di scatto/zoom compatibile: ruota per zoomare, premi per scattare, senza toccare lo schermo.")
                )
            }
            .padding(.horizontal, 32)

            Spacer()
            Spacer()

            Button(action: onFinish) {
                Text("Inizia")
                    .font(.headline)
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(.yellow, in: RoundedRectangle(cornerRadius: 14))
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 40)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct OnboardingRow: View {
    let systemImage: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: systemImage)
                .font(.title2)
                .foregroundStyle(.yellow)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .accessibilityElement(children: .combine)
    }
}
