import Foundation
import simd

/// 笔刷类型：阶段 1 只用于记录，材质在阶段 4 细化
enum BrushType: String, Codable, CaseIterable, Identifiable {
    case hardMarker
    case softWatercolor
    case chalk
    case pencil

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .hardMarker: return "硬头马克"
        case .softWatercolor: return "柔边水彩"
        case .chalk: return "粉笔"
        case .pencil: return "铅笔"
        }
    }
}

/// 预设中的一笔（阶段 2 由图片拆解生成）
struct PresetStep: Codable, Identifiable {
    let id: UUID
    let targetPosition: SIMD3<Float>
    let brushType: BrushType
    let color: SIMD4<Float>
    let idealStrokePath: [SIMD3<Float>]
    let layerOrder: Int
    /// 笔宽（世界单位）。重建需要这一项，按约定在基础结构上追加，缺省 0.02
    let width: Float

    init(id: UUID = UUID(),
         targetPosition: SIMD3<Float>,
         brushType: BrushType,
         color: SIMD4<Float>,
         idealStrokePath: [SIMD3<Float>],
         layerOrder: Int,
         width: Float = 0.02) {
        self.id = id
        self.targetPosition = targetPosition
        self.brushType = brushType
        self.color = color
        self.idealStrokePath = idealStrokePath
        self.layerOrder = layerOrder
        self.width = width
    }

    // MARK: - Codable（SIMD 手动编码，体积更小且不依赖 stdlib 的 conformance）

    private enum CodingKeys: String, CodingKey {
        case id, p, brush, c, path, layer, w
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        brushType = try container.decode(BrushType.self, forKey: .brush)
        layerOrder = try container.decode(Int.self, forKey: .layer)
        width = try container.decodeIfPresent(Float.self, forKey: .w) ?? 0.02

        let p = try container.decode([Float].self, forKey: .p)
        targetPosition = SIMD3<Float>(p.count == 3 ? p[0] : 0,
                                      p.count == 3 ? p[1] : 0,
                                      p.count == 3 ? p[2] : 0)

        let c = try container.decode([Float].self, forKey: .c)
        color = SIMD4<Float>(c.count == 4 ? c[0] : 0,
                             c.count == 4 ? c[1] : 0,
                             c.count == 4 ? c[2] : 0,
                             c.count == 4 ? c[3] : 1)

        let flat = try container.decode([Float].self, forKey: .path)
        var path: [SIMD3<Float>] = []
        path.reserveCapacity(flat.count / 3)
        var index = 0
        while index + 2 < flat.count {
            path.append(SIMD3<Float>(flat[index], flat[index + 1], flat[index + 2]))
            index += 3
        }
        idealStrokePath = path
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(brushType, forKey: .brush)
        try container.encode(layerOrder, forKey: .layer)
        try container.encode(width, forKey: .w)
        try container.encode([targetPosition.x, targetPosition.y, targetPosition.z], forKey: .p)
        try container.encode([color.x, color.y, color.z, color.w], forKey: .c)

        var flat: [Float] = []
        flat.reserveCapacity(idealStrokePath.count * 3)
        for point in idealStrokePath {
            flat.append(point.x)
            flat.append(point.y)
            flat.append(point.z)
        }
        try container.encode(flat, forKey: .path)
    }
}

/// 一套完整预设
struct StrokePreset: Codable, Identifiable {
    let id: UUID
    let name: String
    let brushKit: [BrushType]
    let steps: [PresetStep]
}

/// 采样的一个笔迹点：位置已在引导面上（z = 0），pressure / tilt 来自 Apple Pencil
struct StrokeSample {
    var position: SIMD3<Float>
    var pressure: Float
    var tilt: Float
}
