import Foundation
import RealityKit
import simd

struct BatchStroke {
    var path: [SIMD3<Float>]
    var width: Float
    var brush: BrushType
    var color: SIMD4<Float>
    var seed: UInt32

    init(path: [SIMD3<Float>],
         width: Float,
         brush: BrushType = .hardMarker,
         color: SIMD4<Float> = SIMD4<Float>(0, 0, 0, 1),
         seed: UInt32 = 0) {
        self.path = path
        self.width = width
        self.brush = brush
        self.color = color
        self.seed = seed
    }
}

/// 把笔迹路径生成有厚度的网格（前后两层 + 两侧厚壁）。
/// 按笔刷把单笔拆成多股细条，模拟铅笔/粉笔颗粒，同时保持批次合并。
enum StrokeMeshBuilder {

    static func build(samples: [StrokeSample],
                      baseWidth: Float,
                      thickness: Float) -> MeshDescriptor? {
        guard samples.count >= 2 else { return nil }

        let points = samples.map { $0.position }
        let halfWidths = samples.map { sample -> Float in
            let pressure = min(max(sample.pressure, 0.08), 1.0)
            return baseWidth * (0.45 + 0.55 * pressure) * 0.5
        }
        return appendRibbonBatch(points: points,
                                 halfWidths: halfWidths,
                                 thickness: thickness)
    }

    /// 批次：先按笔刷 + 颜色分桶，同桶内所有笔迹合成一个网格
    static func buildBatch(_ strokes: [BatchStroke], thickness: Float) -> MeshDescriptor? {
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []

        for stroke in strokes {
            guard stroke.path.count >= 2 else { continue }
            let style = BrushMaterialFactory.style(brush: stroke.brush,
                                                   thickness: max(stroke.width, 0.0015),
                                                   seed: stroke.seed)

            if style.strands <= 1 {
                let halfWidths = stroke.path.map { _ in style.thickness * 0.5 }
                appendRibbon(points: stroke.path,
                             halfWidths: halfWidths,
                             thickness: thickness,
                             positions: &positions,
                             normals: &normals,
                             indices: &indices)
            } else {
                for strand in 0..<style.strands {
                    let seed = stroke.seed &+ UInt32(strand &* 7919)
                    let jitter = 1 + StableRandom.signed(seed) * style.strandJitter
                    let offset = StableRandom.signed(seed &+ 104729) * stroke.width * style.offsetJitter
                    let halfWidths = stroke.path.map { _ in style.thickness * 0.5 * jitter / Float(style.strands) * 1.6 }
                    let shifted = offsetPath(stroke.path, offset: offset)
                    appendRibbon(points: shifted,
                                 halfWidths: halfWidths,
                                 thickness: thickness,
                                 positions: &positions,
                                 normals: &normals,
                                 indices: &indices)
                }
            }
        }

        guard !positions.isEmpty else { return nil }

        var descriptor = MeshDescriptor(name: "strokes")
        descriptor.positions = MeshBuffer(positions)
        descriptor.normals = MeshBuffer(normals)
        descriptor.primitives = .triangles(indices)
        return descriptor
    }

    // MARK: - 内部

    private static func offsetPath(_ path: [SIMD3<Float>], offset: Float) -> [SIMD3<Float>] {
        guard abs(offset) > 1e-6 else { return path }
        let axis = SIMD3<Float>(0, 1, 0)
        return path.map { $0 + axis * offset }
    }

    private static func appendRibbonBatch(points: [SIMD3<Float>],
                                          halfWidths: [Float],
                                          thickness: Float) -> MeshDescriptor? {
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        appendRibbon(points: points,
                     halfWidths: halfWidths,
                     thickness: thickness,
                     positions: &positions,
                     normals: &normals,
                     indices: &indices)
        guard !positions.isEmpty else { return nil }
        var descriptor = MeshDescriptor(name: "stroke")
        descriptor.positions = MeshBuffer(positions)
        descriptor.normals = MeshBuffer(normals)
        descriptor.primitives = .triangles(indices)
        return descriptor
    }

    private static func appendRibbon(points: [SIMD3<Float>],
                                     halfWidths: [Float],
                                     thickness: Float,
                                     positions: inout [SIMD3<Float>],
                                     normals: inout [SIMD3<Float>],
                                     indices: inout [UInt32]) {
        let count = points.count
        guard count >= 2 else { return }

        let base = UInt32(positions.count / 4)
        let up = SIMD3<Float>(0, 0, 1)
        let halfT = thickness * 0.5

        for i in 0..<count {
            let prev = points[max(i - 1, 0)]
            let next = points[min(i + 1, count - 1)]

            var tangent = next - prev
            if simd_length(tangent) < 1e-6 {
                tangent = SIMD3<Float>(0, 1, 0)
            } else {
                tangent = simd_normalize(tangent)
            }

            var side = simd_cross(tangent, up)
            if simd_length(side) < 1e-6 {
                side = SIMD3<Float>(1, 0, 0)
            } else {
                side = simd_normalize(side)
            }

            let half = max(halfWidths[min(i, halfWidths.count - 1)], 0.0004)
            let p = points[i]
            let left = p - side * half
            let right = p + side * half

            positions.append(left + up * halfT);  normals.append(up)
            positions.append(right + up * halfT); normals.append(up)
            positions.append(left - up * halfT);  normals.append(-up)
            positions.append(right - up * halfT); normals.append(-up)
        }

        for i in 0..<(count - 1) {
            let a = base + UInt32(i * 4)
            let b = a + 1
            let c = a + 2
            let d = a + 3
            let e = base + UInt32((i + 1) * 4)
            let f = e + 1
            let g = e + 2
            let h = e + 3

            // 绕序统一为「从该面正面看是逆时针」，因此不需要关闭背面剔除
            indices += [a, b, f, a, f, e]      // 顶面
            indices += [c, g, d, d, g, h]      // 底面
            indices += [a, e, c, c, e, g]      // 左侧厚壁
            indices += [b, d, f, b, h, f]      // 右侧厚壁
        }
    }
}
