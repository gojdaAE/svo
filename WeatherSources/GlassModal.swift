import SwiftUI

enum AppModal: Identifiable {
    case chart(forecast: Forecast, air: [Int: Double], city: City, metric: Metric, day: Int)
    case archiveDay(city: City, target: ArchiveDayTarget)
    case settings
    case cities

    var id: String {
        switch self {
        case .chart(_, _, let c, let m, let d): return "chart-\(c.id)-\(m.rawValue)-\(d)"
        case .archiveDay(let c, let t): return "arch-\(c.id)-\(t.id)"
        case .settings: return "settings"
        case .cities: return "cities"
        }
    }
}

@MainActor
final class ModalRouter: ObservableObject {
    @Published var active: AppModal?

    func present(_ modal: AppModal) {
        withAnimation(.spring(response: 0.36, dampingFraction: 0.88)) {
            active = modal
        }
    }

    func dismiss() {
        withAnimation(.spring(response: 0.30, dampingFraction: 0.90)) {
            active = nil
        }
    }
}

/// Полупрозрачная модальная карточка прямо в иерархии ContentView поверх живого фона неба и карточек —
/// без системного непрозрачного фона UIKit `.sheet`.
struct GlassModalContainer<Content: View>: View {
    @Environment(\.palette) private var p
    let topInset: CGFloat
    let bottomInset: CGFloat
    let onDismiss: () -> Void
    @ViewBuilder let content: () -> Content

    @State private var dragY: CGFloat = 0

    var body: some View {
        let a = p.glassAlpha
        let blurFactor = min(1.0, max(0.0, p.glassBlur / 28.0))
        let matOpacity = a >= 0.96 ? 0.0 : min(0.32, (0.08 + 0.24 * a) * blurFactor)
        let cardAlpha = a * a * 0.25 + a * 0.75
        let scrimAlpha = p.isDark ? (0.18 + 0.24 * a) : (0.10 + 0.20 * a)

        ZStack(alignment: .bottom) {
            Color.black.opacity(scrimAlpha)
                .ignoresSafeArea()
                .onTapGesture { onDismiss() }

            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    Capsule()
                        .fill(p.ink.opacity(0.32))
                        .frame(width: 40, height: 5)
                        .padding(.top, 10)
                        .padding(.bottom, 6)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 8)
                        .onChanged { val in
                            dragY = max(0, val.translation.height)
                        }
                        .onEnded { val in
                            if val.translation.height > 90 || val.predictedEndTranslation.height > 220 {
                                onDismiss()
                            } else {
                                withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                                    dragY = 0
                                }
                            }
                        }
                )

                content()
                    .padding(.bottom, bottomInset)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                ZStack {
                    if matOpacity > 0.01 {
                        RoundedRectangle(cornerRadius: 34, style: .continuous)
                            .fill(.ultraThinMaterial)
                            .opacity(matOpacity)
                    }
                    RoundedRectangle(cornerRadius: 34, style: .continuous)
                        .fill(p.cardBase.opacity(cardAlpha))
                    // Мягкий верхний стеклянный блик для объёма и читаемости при высокой прозрачности.
                    LinearGradient(
                        colors: [Color.white.opacity(p.isDark ? 0.07 : 0.22), Color.clear],
                        startPoint: .top, endPoint: .center
                    )
                }
                .ignoresSafeArea(edges: .bottom)
            }
            .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 34, style: .continuous)
                    .strokeBorder(p.edge, lineWidth: 1)
            )
            .shadow(color: p.shadow.opacity(0.3 + 0.7 * a), radius: 24, y: -4)
            .padding(.top, topInset + 10)
            .padding(.horizontal, 6)
            .ignoresSafeArea(edges: .bottom)
            .offset(y: dragY)
        }
    }
}
