import SwiftUI
import RealityKit

/// 画布层：RealityKit 视图 + 透明触摸层叠加
struct CanvasView: UIViewRepresentable {

    @ObservedObject var controller: SketchController

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .white

        let arView = controller.canvas.arView
        arView.frame = container.bounds
        arView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(arView)

        // PencilKit 墨水层：只做落笔手感，不接收触摸
        let inkView = controller.ink.canvasView
        inkView.frame = container.bounds
        inkView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        inkView.backgroundColor = .clear
        container.addSubview(inkView)

        let touchView = StrokeTouchView(frame: container.bounds)
        touchView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        touchView.delegate = controller
        container.addSubview(touchView)

        controller.attach(canvasView: container)
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        controller.ink.setBrush(controller.currentBrush, color: controller.currentColor.uiColor)
    }}
