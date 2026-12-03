import Foundation
import PencilKit
import UIKit

/// 用 PencilKit 的墨水渲染做压感/倾斜的笔迹预览层。
/// 它不参与 3D 渲染，只负责让落笔瞬间的手感接近真实纸笔；
/// 3D 空间笔迹仍由 StrokeMeshBuilder 生成。
final class BrushInkPreview {

    let canvasView = PKCanvasView()

    init() {
        canvasView.backgroundColor = .clear
        canvasView.isOpaque = false
        canvasView.isUserInteractionEnabled = false   // 触摸交给上层捕获层
        canvasView.drawingPolicy = .anyInput
        canvasView.tool = Self.tool(for: .hardMarker, color: .black)
    }

    func setBrush(_ brush: BrushType, color: UIColor) {
        canvasView.tool = Self.tool(for: brush, color: color)
    }

    func clear() {
        canvasView.drawing = PKDrawing()
    }

    private static func tool(for brush: BrushType, color: UIColor) -> PKTool {
        switch brush {
        case .hardMarker:
            return PKInkingTool(.marker, color: color, width: 6)
        case .softWatercolor:
            return PKInkingTool(.pen, color: color.withAlphaComponent(0.7), width: 14)
        case .chalk:
            return PKInkingTool(.crayon, color: color, width: 10)
        case .pencil:
            return PKInkingTool(.pencil, color: color, width: 4)
        }
    }
}
