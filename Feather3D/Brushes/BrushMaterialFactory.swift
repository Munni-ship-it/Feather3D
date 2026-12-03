import Foundation
import UIKit
import RealityKit

/// 笔刷材质与几何风格：四种笔刷的哑光/光泽差异 + 颗粒分股方式
struct StrokeStyle {
    var thickness: Float
    var strands: Int          // 笔迹拆成的股数，1 = 单股
    var strandJitter: Float   // 股宽抖动（0~0.4）
    var offsetJitter: Float   // 股间横向偏移（相对笔宽）
    var seed: UInt32
}

enum BrushMaterialFactory {

    /// 材质：只在 PBR 的三个稳定属性上做区分，不依赖透明/uv，避免额外 API 风险
    static func material(brush: BrushType, color: UIColor) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: tint(brush: brush, base: color))
        material.metallic = 0.0
        material.roughness = roughness(brush)
        // 网格绕序已修正为正面朝前，保持默认背面剔除；笔迹是一层薄板，少一层背面开销更小
        return material
    }

    private static func roughness(_ brush: BrushType) -> Float {
        switch brush {
        case .hardMarker: return 0.42      // 略带光泽，像马克笔
        case .softWatercolor: return 0.78  // 湿边哑光
        case .chalk: return 0.95           // 干粉最哑
        case .pencil: return 0.70
        }
    }

    /// 铅笔偏灰一点点、粉笔更亮一点，视觉上区分笔刷手感
    private static func tint(brush: BrushType, base: UIColor) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard base.getRed(&r, green: &g, blue: &b, alpha: &a) else { return base }

        switch brush {
        case .hardMarker:
            return base
        case .softWatercolor:
            return UIColor(red: r, green: g, blue: b, alpha: 1)
        case .chalk:
            return UIColor(red: min(r * 1.06 + 0.02, 1),
                           green: min(g * 1.06 + 0.02, 1),
                           blue: min(b * 1.06 + 0.02, 1), alpha: 1)
        case .pencil:
            return UIColor(red: r * 0.94, green: g * 0.94, blue: b * 0.94, alpha: 1)
        }
    }

    /// 几何风格：铅笔三股细条 + 粉笔两股带抖动，模拟颗粒
    static func style(brush: BrushType, thickness: Float, seed: UInt32) -> StrokeStyle {
        switch brush {
        case .hardMarker:
            return StrokeStyle(thickness: thickness, strands: 1,
                               strandJitter: 0, offsetJitter: 0, seed: seed)
        case .softWatercolor:
            return StrokeStyle(thickness: thickness * 1.06, strands: 1,
                               strandJitter: 0, offsetJitter: 0, seed: seed)
        case .chalk:
            return StrokeStyle(thickness: thickness, strands: 2,
                               strandJitter: 0.18, offsetJitter: 0.22, seed: seed)
        case .pencil:
            return StrokeStyle(thickness: thickness, strands: 3,
                               strandJitter: 0.32, offsetJitter: 0.30, seed: seed)
        }
    }
}

/// 确定性随机，保证同一预设每次渲染颗粒一致
enum StableRandom {
    static func value(_ seed: UInt32) -> Float {
        var x = seed
        x ^= x << 13
        x ^= x >> 17
        x ^= x << 5
        return Float(x & 0xFFFF) / 65535
    }

    static func signed(_ seed: UInt32) -> Float {
        value(seed) * 2 - 1
    }
}
