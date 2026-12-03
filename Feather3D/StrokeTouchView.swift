import UIKit

protocol StrokeTouchDelegate: AnyObject {
    func touchBegan(at point: CGPoint, pressure: Float, tilt: Float, in view: UIView)
    func touchMoved(at point: CGPoint, pressure: Float, tilt: Float, in view: UIView)
    func touchEnded(at point: CGPoint, pressure: Float, tilt: Float, in view: UIView)
    func touchCancelled()
    func orbitChanged(delta: CGSize)
    func zoomChanged(scale: CGFloat)
}

/// 透明的触摸捕获层：单指/Apple Pencil 绘画，双指旋转，双指捏合缩放。
/// 压感与倾斜来自 Apple Pencil 的 UITouch（PencilKit 内部用的也是同一组数据）。
final class StrokeTouchView: UIView, UIGestureRecognizerDelegate {

    weak var delegate: StrokeTouchDelegate?

    private var isOrbiting = false
    private var lastPanTranslation: CGPoint = .zero
    private var lastPinchScale: CGFloat = 1

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isMultipleTouchEnabled = true

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        pan.cancelsTouchesInView = false
        pan.delegate = self
        addGestureRecognizer(pan)

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        pinch.cancelsTouchesInView = false
        pinch.delegate = self
        addGestureRecognizer(pinch)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - 触摸

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if activeTouchCount(event) > 1 {
            isOrbiting = true
            delegate?.touchCancelled()
            return
        }
        guard let touch = touches.first else { return }
        delegate?.touchBegan(at: touch.location(in: self),
                             pressure: normalizedPressure(touch),
                             tilt: normalizedTilt(touch),
                             in: self)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard !isOrbiting, activeTouchCount(event) <= 1, let touch = touches.first else { return }
        delegate?.touchMoved(at: touch.location(in: self),
                             pressure: normalizedPressure(touch),
                             tilt: normalizedTilt(touch),
                             in: self)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        defer { resetIfNoActiveTouches(event) }
        guard !isOrbiting, let touch = touches.first else {
            delegate?.touchCancelled()
            return
        }
        delegate?.touchEnded(at: touch.location(in: self),
                             pressure: normalizedPressure(touch),
                             tilt: normalizedTilt(touch),
                             in: self)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        resetIfNoActiveTouches(event)
        delegate?.touchCancelled()
    }

    // MARK: - 手势

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            isOrbiting = true
            lastPanTranslation = .zero
            delegate?.touchCancelled()
        case .changed:
            let translation = gesture.translation(in: self)
            let delta = CGSize(width: translation.x - lastPanTranslation.x,
                               height: translation.y - lastPanTranslation.y)
            lastPanTranslation = translation
            delegate?.orbitChanged(delta: delta)
        default:
            lastPanTranslation = .zero
            isOrbiting = false
        }
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began:
            isOrbiting = true
            lastPinchScale = 1
            delegate?.touchCancelled()
        case .changed:
            let delta = gesture.scale / lastPinchScale
            lastPinchScale = gesture.scale
            delegate?.zoomChanged(scale: delta)
        default:
            lastPinchScale = 1
            isOrbiting = false
        }
    }

    // MARK: - 工具

    private func activeTouchCount(_ event: UIEvent?) -> Int {
        guard let all = event?.allTouches else { return 1 }
        return all.filter { $0.phase == .began || $0.phase == .moved || $0.phase == .stationary }.count
    }

    private func resetIfNoActiveTouches(_ event: UIEvent?) {
        guard let all = event?.allTouches else {
            isOrbiting = false
            return
        }
        let active = all.filter { $0.phase == .began || $0.phase == .moved || $0.phase == .stationary }
        if active.isEmpty { isOrbiting = false }
    }

    private func normalizedPressure(_ touch: UITouch) -> Float {
        guard touch.type == .pencil else { return 0.5 }
        let maxForce = max(touch.maximumPossibleForce, 1)
        return Float(min(max(touch.force / maxForce, 0.05), 1.0))
    }

    /// 0 = 平贴，1 = 垂直
    private func normalizedTilt(_ touch: UITouch) -> Float {
        guard touch.type == .pencil else { return 1 }
        let angle = touch.altitudeAngle
        return Float(min(max(angle / (.pi / 2), 0), 1))
    }
}
