import Foundation
import RealityKit
import UIKit
import simd

/// 引导模式的合批渲染：
/// - 以 48 笔为一个 chunk，chunk 内按「笔刷 + 颜色桶」各建一个 Entity
/// - 新笔只重建当前 chunk 里对应的那个桶，成本 O(48)，且立刻可见
/// - 撤销 = 回退一笔后重建所在桶；chunk 未被封存时无需重建整条历史
final class GuidedStrokeBatcher {

    private struct BucketKey: Hashable {
        let brush: Int
        let r: Int
        let g: Int
        let b: Int
    }

    private final class Chunk {
        var steps: [PresetStep] = []
        var entities: [BucketKey: ModelEntity] = [:]
        var sealed = false
    }

    private let root: Entity
    private let chunkLimit: Int
    private let thickness: Float

    private var chunks: [Chunk] = []
    private var current = Chunk()
    private(set) var committedCount = 0

    init(root: Entity, chunkLimit: Int = 48, thickness: Float = 0.0032) {
        self.root = root
        self.chunkLimit = max(chunkLimit, 4)
        self.thickness = thickness
    }

    // MARK: - 追加

    func append(_ step: PresetStep) {
        current.steps.append(step)
        rebuildBucket(for: step, in: current)
        committedCount += 1

        if current.steps.count >= chunkLimit {
            current.sealed = true
            chunks.append(current)
            current = Chunk()
        }
    }

    /// 批量装载（导入预设时用），不做逐笔重建
    func load(_ steps: [PresetStep]) {
        removeAll()
        var index = 0
        while index < steps.count {
            let end = min(index + chunkLimit, steps.count)
            let slice = Array(steps[index..<end])
            let chunk = Chunk()
            chunk.steps = slice
            chunk.sealed = true

            for (key, group) in Dictionary(grouping: slice, by: { bucketKey(for: $0) }) {
                if let entity = makeEntity(group) {
                    chunk.entities[key] = entity
                    root.addChild(entity)
                }
            }
            chunks.append(chunk)
            index = end
        }
        committedCount = steps.count
        current = Chunk()
    }

    private func rebuildBucket(for step: PresetStep, in chunk: Chunk) {
        let key = bucketKey(for: step)
        let group = chunk.steps.filter { bucketKey(for: $0) == key }
        chunk.entities[key]?.removeFromParent()
        chunk.entities[key] = nil
        guard let entity = makeEntity(group) else { return }
        chunk.entities[key] = entity
        root.addChild(entity)
    }

    private func makeEntity(_ steps: [PresetStep]) -> ModelEntity? {
        guard let first = steps.first else { return nil }
        let batch = steps.map {
            BatchStroke(path: $0.idealStrokePath,
                        width: max($0.width, 0.0015),
                        brush: $0.brushType,
                        color: $0.color,
                        seed: seed(for: $0))
        }
        guard let descriptor = StrokeMeshBuilder.buildBatch(batch, thickness: thickness),
              let mesh = try? MeshResource.generate(from: descriptor) else { return nil }

        let material = BrushMaterialFactory.material(brush: first.brushType,
                                                     color: averageColor(of: steps))
        return ModelEntity(mesh: mesh, materials: [material])
    }

    // MARK: - 撤销

    func undo() {
        guard committedCount > 0 else { return }

        if current.steps.isEmpty {
            guard let last = chunks.popLast() else { return }
            last.sealed = false
            current = last
        }
        guard let removed = current.steps.popLast() else { return }

        let key = bucketKey(for: removed)
        current.entities[key]?.removeFromParent()
        current.entities[key] = nil

        let remaining = current.steps.filter { bucketKey(for: $0) == key }
        if let entity = makeEntity(remaining) {
            current.entities[key] = entity
            root.addChild(entity)
        }
        committedCount -= 1
    }

    func removeAll() {
        for chunk in chunks {
            chunk.entities.values.forEach { $0.removeFromParent() }
            chunk.entities.removeAll()
        }
        current.entities.values.forEach { $0.removeFromParent() }
        current.entities.removeAll()
        current.steps.removeAll()
        current.sealed = false
        chunks.removeAll()
        committedCount = 0
    }

    // MARK: - 工具

    private func bucketKey(for step: PresetStep) -> BucketKey {
        let r = min(max(Int(step.color.x * 3), 0), 2)
        let g = min(max(Int(step.color.y * 3), 0), 2)
        let b = min(max(Int(step.color.z * 3), 0), 2)
        let brush = BrushType.allCases.firstIndex(of: step.brushType) ?? 0
        return BucketKey(brush: brush, r: r, g: g, b: b)
    }

    private func averageColor(of steps: [PresetStep]) -> UIColor {
        var r: Float = 0, g: Float = 0, b: Float = 0
        for step in steps {
            r += step.color.x; g += step.color.y; b += step.color.z
        }
        let n = max(Float(steps.count), 1)
        return UIColor(red: CGFloat(r / n), green: CGFloat(g / n), blue: CGFloat(b / n), alpha: 1)
    }

    private func seed(for step: PresetStep) -> UInt32 {
        // UUID 字节做 FNV-1a，跨启动稳定（Hasher 每次启动的种子不同，会导致颗粒位置变化）
        var uuid = step.id.uuid
        return withUnsafeBytes(of: &uuid) { raw -> UInt32 in
            var hash: UInt32 = 2166136261
            for byte in raw {
                hash = (hash ^ UInt32(byte)) &* 16777619
            }
            return hash
        }
    }
}
