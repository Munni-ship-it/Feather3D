import Foundation
import CoreGraphics
import simd

/// 像素坐标 ↔ 引导面世界坐标 的映射。
/// 采用 contain 适配：整张图等比缩放进引导面，居中，四周留白。
struct CanvasMapping {

    let imageWidth: Int
    let imageHeight: Int
    let scale: Float          // 世界单位 / 像素
    let originX: Float        // 图像左上角对应的世界 x
    let originY: Float        // 图像左上角对应的世界 y

    init(imageWidth: Int,
         imageHeight: Int,
         planeHalfWidth: Float,
         planeHalfHeight: Float,
         margin: Float = 0.92) {
        let w = Float(max(imageWidth, 1))
        let h = Float(max(imageHeight, 1))
        let s = min(planeHalfWidth * 2 / w, planeHalfHeight * 2 / h) * margin
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.scale = s
        self.originX = -w * s / 2
        self.originY = h * s / 2          // 图像顶部
    }

    /// 像素（行 0 为图像顶部）→ 引导面世界点（z = 0）
    func world(px: Float, py: Float) -> SIMD3<Float> {
        SIMD3<Float>(originX + px * scale, originY - py * scale, 0)
    }

    func world(_ point: SIMD2<Float>) -> SIMD3<Float> {
        world(px: point.x, py: point.y)
    }

    func worldWidth(pixels: Float) -> Float {
        max(pixels * scale, 0.0015)
    }
}
