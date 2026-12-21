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

struct SheetPullActions {
    var onDrag: (CGFloat) -> Void = { _ in }
    var onEnd: (CGFloat, CGFloat) -> Void = { _, _ in }
}

private struct SheetPullKey: EnvironmentKey {
    static let defaultValue = SheetPullActions()
}

extension EnvironmentValues {
    var sheetPull: SheetPullActions {
        get { self[SheetPullKey.self] }
        set { self[SheetPullKey.self] = newValue }
    }
}

/// Полноэкранная полупрозрачная шторка прямо в иерархии ContentView поверх размытого живого фона —
/// без системного непрозрачного фона UIKit `.sheet` и с нативным закрытием свайпом сверху вниз.
struct GlassModalContainer<Content: View>: View {
    @Environment(\.palette) private var p
    let topInset: CGFloat
    let bottomInset: CGFloat
    let onDismiss: () -> Void
    @ViewBuilder let content: () -> Content

    @State private var dragY: CGFloat = 0

    private func finishDrag(_ dy: CGFloat, _ vy: CGFloat) {
        if dy > 110 || vy > 700 {
            onDismiss()
        } else {
            withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                dragY = 0
            }
        }
    }

    var body: some View {
        let a = p.glassAlpha
        let blurFactor = min(1.0, max(0.0, p.glassBlur / 28.0))
        let matOpacity = a >= 0.96 ? 0.0 : min(0.32, (0.08 + 0.24 * a) * blurFactor)
        let cardAlpha = a * a * 0.25 + a * 0.75
        let scrimAlpha = p.isDark ? (0.18 + 0.24 * a) : (0.10 + 0.20 * a)
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 34,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 0,
            topTrailingRadius: 34,
            style: .continuous
        )

        GeometryReader { screen in
            let sheetHeight = max(320, screen.size.height - topInset - 8)
            ZStack(alignment: .bottom) {
                Color.black.opacity(scrimAlpha)
                    .frame(width: screen.size.width, height: screen.size.height)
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
                        DragGesture(minimumDistance: 6)
                            .onChanged { val in
                                dragY = max(0, val.translation.height)
                            }
                            .onEnded { val in
                                finishDrag(val.translation.height, val.predictedEndTranslation.height * 2.5)
                            }
                    )

                    content()
                        .environment(\.sheetPull, SheetPullActions(
                            onDrag: { dy in dragY = dy },
                            onEnd: { dy, vy in finishDrag(dy, vy) }
                        ))
                        .safeAreaPadding(.bottom, bottomInset)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
                .frame(width: screen.size.width, height: sheetHeight, alignment: .top)
                .background {
                    ZStack {
                        if matOpacity > 0.01 {
                            shape.fill(.ultraThinMaterial).opacity(matOpacity)
                        }
                        shape.fill(p.cardBase.opacity(cardAlpha))
                        LinearGradient(
                            colors: [Color.white.opacity(p.isDark ? 0.06 : 0.18), Color.clear],
                            startPoint: .top, endPoint: .center
                        )
                    }
                }
                .clipShape(shape)
                .shadow(color: p.shadow.opacity(0.25 + 0.55 * a), radius: 22, y: -4)
                .offset(y: dragY)
            }
            .frame(width: screen.size.width, height: screen.size.height)
        }
        .ignoresSafeArea()
    }
}
