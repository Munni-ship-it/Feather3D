import Foundation
import UIKit
import simd

/// 光栅平面坐标下的一笔
struct RasterStroke {
    var path: [SIMD2<Float>]      // 像素坐标
    var color: SIMD3<Float>
    var widthPixels: Float
    var brush: BrushType
    var alpha: Float = 1.0
}

/// 把一笔画进颜色缓冲，供拆解时评估合成结果。
/// 与渲染层使用同一套覆盖率模型，保证「预设合成 = 最终画面」。
enum StrokeRasterizer {

    static func paint(_ stroke: RasterStroke,
                      into buffer: inout [SIMD3<Float>],
                      width: Int,
                      height: Int) {
        guard !stroke.path.isEmpty, width > 0, height > 0 else { return }

        let half = max(stroke.widthPixels * 0.5, 0.5)

        // 包围盒
        var minX = Float.greatestFiniteMagnitude, minY = Float.greatestFiniteMagnitude
        var maxX = -Float.greatestFiniteMagnitude, maxY = -Float.greatestFiniteMagnitude
        for p in stroke.path {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        let x0 = max(0, Int(minX - half - 1))
        let x1 = min(width - 1, Int(maxX + half + 1))
        let y0 = max(0, Int(minY - half - 1))
        let y1 = min(height - 1, Int(maxY + half + 1))
        guard x0 <= x1, y0 <= y1 else { return }

        // 只有单点时按圆形笔点处理
        if stroke.path.count == 1 {
            let c = stroke.path[0]
            for y in y0...y1 {
                for x in x0...x1 {
                    let d = simd_length(SIMD2<Float>(Float(x) + 0.5, Float(y) + 0.5) - c)
                    let cov = coverage(distance: d, half: half, brush: stroke.brush, x: x, y: y)
                    blend(&buffer[y * width + x], stroke.color, cov * stroke.alpha)
                }
            }
            return
        }

        for y in y0...y1 {
            for x in x0...x1 {
                let p = SIMD2<Float>(Float(x) + 0.5, Float(y) + 0.5)
                let d = distanceToPolyline(point: p, path: stroke.path)
                let cov = coverage(distance: d, half: half, brush: stroke.brush, x: x, y: y)
                if cov > 0.001 {
                    blend(&buffer[y * width + x], stroke.color, cov * stroke.alpha)
                }
            }
        }
    }

    private static func blend(_ dst: inout SIMD3<Float>,
                             _ color: SIMD3<Float>,
                             _ amount: Float) {
        let a = min(max(amount, 0), 1)
        dst = dst * (1 - a) + color * a
    }

    private static func distanceToPolyline(point: SIMD2<Float>,
                                          path: [SIMD2<Float>]) -> Float {
        var best = Float.greatestFiniteMagnitude
        for i in 0..<(path.count - 1) {
            best = min(best, distanceToSegment(point: point, a: path[i], b: path[i + 1]))
        }
        return best
    }

    private static func distanceToSegment(point: SIMD2<Float>,
                                         a: SIMD2<Float>,
                                         b: SIMD2<Float>) -> Float {
        let ab = b - a
        let lengthSq = simd_length_squared(ab)
        guard lengthSq > 1e-6 else { return simd_length(point - a) }
        var t = simd_dot(point - a, ab) / lengthSq
        t = min(max(t, 0), 1)
        return simd_length(point - (a + ab * t))
    }

    /// 笔刷横向覆盖率模型
    private static func coverage(distance: Float,
                                 half: Float,
                                 brush: BrushType,
                                 x: Int,
                                 y: Int) -> Float {
        let t = distance / half
        guard t < 1.35 else { return 0 }

        var base: Float
        switch brush {
        case .hardMarker:
            base = t <= 0.94 ? 1 : smoothstep(1.0, 0.94, t)
        case .softWatercolor:
            base = 1 - smoothstep(0, 1.15, t)
        case .chalk:
            let noise = hashNoise(x: x, y: y)
            let edge = 0.72 + 0.45 * noise
            base = t <= edge ? (0.82 + 0.18 * noise) : smoothstep(1.25, edge, t) * 0.7
        case .pencil:
            let noise = hashNoise(x: x, y: y)
            base = t <= 0.78 ? (0.70 + 0.30 * noise) : 0
        }
        return min(max(base, 0), 1)
    }

    private static func smoothstep(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
        guard e0 != e1 else { return x < e0 ? 0 : 1 }
        let t = min(max((x - e0) / (e1 - e0), 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// 确定性哈希噪声，保证同一张图每次拆解结果一致（可复现）
    private static func hashNoise(x: Int, y: Int) -> Float {
        var h = UInt32(truncatingIfNeeded: x &* 73856093 ^ y &* 19349663)
        h ^= h >> 13
        h = h &* 1274126177
        h ^= h >> 16
        return Float(h & 0xFFFF) / 65535
    }
}
