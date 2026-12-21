import SwiftUI
import UIKit

// Жесты на UIKit. SwiftUI-шный DragGesture внутри ScrollView (особенно на iOS 18) «съедает» касание,
// и экран перестаёт прокручиваться за пальцем. UIKit-распознаватели работают вместе с прокруткой.

/// Общий флаг: идёт «прощупывание» графика — листание дней в этот момент выключено.
final class TouchFlags {
    var scrubbing = false
}

/// Прозрачный слой над графиком: касание выбирает час, удержание 0,2 с и ведение — «прощупывание».
/// Обычное движение пальцем проходит в прокрутку.
struct ChartTouchLayer: UIViewRepresentable {
    let flags: TouchFlags
    var onTap: (CGPoint) -> Void
    var onScrub: (CGPoint?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:)))
        let press = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.press(_:)))
        press.minimumPressDuration = 0.2
        press.allowableMovement = 12
        view.addGestureRecognizer(tap)
        view.addGestureRecognizer(press)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject {
        var parent: ChartTouchLayer
        init(_ parent: ChartTouchLayer) { self.parent = parent }

        @objc func tap(_ g: UITapGestureRecognizer) {
            parent.onTap(g.location(in: g.view))
        }

        @objc func press(_ g: UILongPressGestureRecognizer) {
            switch g.state {
            case .began, .changed:
                parent.flags.scrubbing = true
                parent.onScrub(g.location(in: g.view))
            default:
                parent.flags.scrubbing = false
                parent.onScrub(nil)
            }
        }
    }
}

/// Невидимый «крючок»: вешает горизонтальный свайп на ближайший UIScrollView (весь экран графика).
/// Свайп распознаётся одновременно с прокруткой, поэтому вертикаль всегда едет за пальцем.
/// Касания внутри вложенных горизонтальных лент (дни, показатели) игнорируются.
struct DaySwipeHook: UIViewRepresentable {
    let flags: TouchFlags
    /// left = true — палец ушёл влево; startX — где начат свайп (в координатах окна).
    var onSwipe: (_ left: Bool, _ startX: CGFloat) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> HookView {
        let view = HookView()
        view.isUserInteractionEnabled = false
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ view: HookView, context: Context) {
        context.coordinator.parent = self
    }

    final class HookView: UIView {
        weak var coordinator: Coordinator?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            coordinator?.attach(from: self)
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: DaySwipeHook
        private weak var host: UIScrollView?
        private var pan: UIPanGestureRecognizer?
        private var startX: CGFloat = 0

        init(_ parent: DaySwipeHook) { self.parent = parent }

        deinit {
            if let pan { pan.view?.removeGestureRecognizer(pan) }
        }

        func attach(from view: UIView) {
            guard host == nil else { return }
            var current = view.superview
            while let v = current, !(v is UIScrollView) { current = v.superview }
            guard let scroll = current as? UIScrollView else { return }
            host = scroll
            let pan = UIPanGestureRecognizer(target: self, action: #selector(handle(_:)))
            pan.delegate = self
            pan.cancelsTouchesInView = false
            pan.delaysTouchesBegan = false
            scroll.addGestureRecognizer(pan)
            self.pan = pan
        }

        @objc func handle(_ g: UIPanGestureRecognizer) {
            switch g.state {
            case .began:
                startX = g.location(in: nil).x - g.translation(in: nil).x
            case .ended:
                guard !parent.flags.scrubbing else { return }
                let t = g.translation(in: nil), v = g.velocity(in: nil)
                guard abs(t.x) > abs(t.y) * 1.5, abs(t.x) > 50 || (abs(t.x) > 20 && abs(v.x) > 600) else { return }
                parent.onSwipe(t.x < 0, startX)
            default:
                break
            }
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer, !parent.flags.scrubbing else { return false }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y)
        }

        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var v = touch.view
            while let current = v, current !== host {
                if current is UIScrollView { return false }
                v = current.superview
            }
            return true
        }
    }
}

/// Подключает к UIScrollView шторки закрытие свайпом сверху вниз (как у системного `.sheet`),
/// когда прокрутка находится в самом верху.
struct SheetPullDownHook: UIViewRepresentable {
    var flags: TouchFlags? = nil
    var onDrag: (CGFloat) -> Void
    var onEnd: (_ translation: CGFloat, _ velocity: CGFloat) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> HookView {
        let view = HookView()
        view.isUserInteractionEnabled = false
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ view: HookView, context: Context) {
        context.coordinator.parent = self
    }

    final class HookView: UIView {
        weak var coordinator: Coordinator?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            coordinator?.attach(from: self)
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: SheetPullDownHook
        private weak var host: UIScrollView?
        private var pan: UIPanGestureRecognizer?
        private var pulling = false

        init(_ parent: SheetPullDownHook) { self.parent = parent }

        deinit {
            if let pan { pan.view?.removeGestureRecognizer(pan) }
        }

        func attach(from view: UIView) {
            guard host == nil else { return }
            var current = view.superview
            while let v = current, !(v is UIScrollView) { current = v.superview }
            guard let scroll = current as? UIScrollView else { return }
            host = scroll
            let pan = UIPanGestureRecognizer(target: self, action: #selector(handle(_:)))
            pan.delegate = self
            pan.cancelsTouchesInView = false
            pan.delaysTouchesBegan = false
            scroll.addGestureRecognizer(pan)
            self.pan = pan
        }

        @objc func handle(_ g: UIPanGestureRecognizer) {
            guard let scroll = host else { return }
            let topOffset = -scroll.adjustedContentInset.top
            switch g.state {
            case .began:
                pulling = scroll.contentOffset.y <= topOffset + 4
            case .changed:
                guard pulling else { return }
                let dy = max(0, g.translation(in: scroll.window).y)
                if dy > 0 {
                    scroll.contentOffset.y = topOffset
                }
                parent.onDrag(dy)
            case .ended, .cancelled, .failed:
                guard pulling else { return }
                pulling = false
                let dy = max(0, g.translation(in: scroll.window).y)
                let vy = g.velocity(in: scroll.window).y
                parent.onEnd(dy, vy)
            default:
                break
            }
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer,
                  let scroll = host,
                  parent.flags?.scrubbing != true else { return false }
            let v = pan.velocity(in: scroll)
            let topOffset = -scroll.adjustedContentInset.top
            return v.y > 0 && v.y > abs(v.x) * 1.15 && scroll.contentOffset.y <= topOffset + 4
        }

        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var v = touch.view
            while let current = v {
                if current is UISlider { return false }
                if current === host { break }
                v = current.superview
            }
            return true
        }
    }
}
