import UIKit
import ARKit
import RealityKit
import simd

/// 3D 画布：引导面、灯光、轨道相机、笔迹实体
final class RealityCanvas {

    let arView = ARView(frame: .zero)

    private let anchor = AnchorEntity(world: .zero)
    private let strokeRoot = Entity()
    private let guideRoot = Entity()
    private var previewEntity: ModelEntity?
    private var markerEntity: ModelEntity?

    // 轨道相机参数
    private var yaw: Float = 0
    private var pitch: Float = 0.10
    private var distance: Float = 3.4
    private let target = SIMD3<Float>(0, 0, 0)

    /// 反投影使用的垂直 FOV。全部走解析解，不依赖 ARView 的投影接口，
    /// 保证 nonAR 模式下行为确定、可编译。真机若发现笔迹沿中心方向成比例偏移，调这个值。
    private let fallbackFOVDegrees: Float = 60

    /// 引导面尺寸（世界单位）
    private let planeHalfWidth: Float = 1.15
    private let planeHalfHeight: Float = 0.78

    init() {
        setup()
    }

    // MARK: - 场景搭建

    private func setup() {
        arView.cameraMode = .nonAR
        arView.environment.background = .color(.white)
        arView.renderOptions.insert(.disableGroundingShadows)
        arView.scene.addAnchor(anchor)

        let planeMesh = MeshResource.generatePlane(
            width: planeHalfWidth * 2,
            height: planeHalfHeight * 2,
            cornerRadius: 0.05
        )
        let planeMaterial = SimpleMaterial(color: UIColor(white: 0.985, alpha: 1), isMetallic: false)
        let plane = ModelEntity(mesh: planeMesh, materials: [planeMaterial])
        plane.position = SIMD3<Float>(0, 0, -0.004)
        anchor.addChild(plane)

        anchor.addChild(strokeRoot)
        anchor.addChild(guideRoot)
        addLights()
        updateCamera()
    }

    private func addLights() {
        let key = DirectionalLight()
        key.light.intensity = 2600
        key.look(at: SIMD3<Float>(0, 0, 0),
                 from: SIMD3<Float>(-2.2, 3.0, 3.2),
                 relativeTo: nil)
        anchor.addChild(key)

        let fill = DirectionalLight()
        fill.light.intensity = 950
        fill.look(at: SIMD3<Float>(0, 0, 0),
                  from: SIMD3<Float>(2.6, 1.2, 2.6),
                  relativeTo: nil)
        anchor.addChild(fill)

        let rim = DirectionalLight()
        rim.light.intensity = 1600
        rim.look(at: SIMD3<Float>(0, 0, 0),
                 from: SIMD3<Float>(0.5, 2.0, -3.0),
                 relativeTo: nil)
        anchor.addChild(rim)
    }

    // MARK: - 相机

    private func cameraMatrix() -> simd_float4x4 {
        let cp = cos(pitch), sp = sin(pitch)
        let cy = cos(yaw), sy = sin(yaw)
        let offset = SIMD3<Float>(sy * cp, sp, cy * cp) * distance
        let eye = target + offset
        return Self.lookAt(eye: eye, center: target, up: SIMD3<Float>(0, 1, 0))
    }

    private static func lookAt(eye: SIMD3<Float>,
                               center: SIMD3<Float>,
                               up: SIMD3<Float>) -> simd_float4x4 {
        let forward = simd_normalize(center - eye)
        let right = simd_normalize(simd_cross(forward, up))
        let trueUp = simd_cross(right, forward)

        var m = matrix_identity_float4x4
        m.columns.0 = SIMD4<Float>(right, 0)
        m.columns.1 = SIMD4<Float>(trueUp, 0)
        m.columns.2 = SIMD4<Float>(-forward, 0)
        m.columns.3 = SIMD4<Float>(eye, 1)
        return m
    }

    func updateCamera() {
        arView.cameraTransform = Transform(matrix: cameraMatrix())
    }

    func orbit(delta: CGSize) {
        yaw -= Float(delta.width) * 0.006
        pitch = min(max(pitch + Float(delta.height) * 0.006, -0.55), 0.95)
        updateCamera()
    }

    func zoom(scale: CGFloat) {
        guard scale > 0 else { return }
        distance = min(max(distance / Float(scale), 2.2), 6.5)
        updateCamera()
    }

    func resetCamera() {
        yaw = 0
        pitch = 0.10
        distance = 3.4
        updateCamera()
    }

    // MARK: - 屏幕坐标 → 引导面

    /// 把屏幕点反投影到 z = 0 的引导面，返回带深度坐标的世界点。
    /// 只使用自建相机的解析反投影：ARView.unproject 在 nonAR 模式下的行为
    /// 各系统版本不一致，为避免运行时返回 nil 或坐标系差异，这里不依赖它。
    func pointOnPlane(from point: CGPoint, viewSize: CGSize) -> SIMD3<Float>? {
        guard viewSize.width > 0, viewSize.height > 0 else { return nil }
        return analyticPointOnPlane(from: point, viewSize: viewSize).map(clamped)
    }

    private func clamped(_ point: SIMD3<Float>) -> SIMD3<Float> {
        var hit = point
        // 允许一定越界，避免贴边时笔迹被硬切
        hit.x = min(max(hit.x, -2.6), 2.6)
        hit.y = min(max(hit.y, -2.2), 2.2)
        return hit
    }

    private func analyticPointOnPlane(from point: CGPoint, viewSize: CGSize) -> SIMD3<Float>? {
        let nx = Float(point.x / viewSize.width) * 2 - 1
        let ny = 1 - Float(point.y / viewSize.height) * 2
        let tanHalf = tan(fallbackFOVDegrees * .pi / 180 * 0.5)
        let aspect = Float(viewSize.width / viewSize.height)

        let camera = cameraMatrix()
        let right = SIMD3<Float>(camera.columns.0.x, camera.columns.0.y, camera.columns.0.z)
        let up = SIMD3<Float>(camera.columns.1.x, camera.columns.1.y, camera.columns.1.z)
        let forward = -SIMD3<Float>(camera.columns.2.x, camera.columns.2.y, camera.columns.2.z)
        let origin = SIMD3<Float>(camera.columns.3.x, camera.columns.3.y, camera.columns.3.z)

        let direction = simd_normalize(
            right * (nx * tanHalf * aspect) + up * (ny * tanHalf) + forward
        )

        guard abs(direction.z) > 1e-5 else { return nil }
        let t = -origin.z / direction.z
        guard t > 0 else { return nil }
        return origin + direction * t
    }

    // MARK: - 笔迹

    private func makeStrokeEntity(samples: [StrokeSample],
                                  color: UIColor) -> ModelEntity? {
        guard let descriptor = StrokeMeshBuilder.build(samples: samples,
                                                       baseWidth: 0.020,
                                                       thickness: 0.006),
              let mesh = try? MeshResource.generate(from: descriptor) else {
            return nil
        }

        // 复用同一套笔刷材质，自由绘画与预设渲染观感一致
        let material = BrushMaterialFactory.material(brush: currentBrush, color: color)
        return ModelEntity(mesh: mesh, materials: [material])
    }

    /// 自由绘画当前笔刷，由控制器同步
    var currentBrush: BrushType = .hardMarker

    func updatePreview(samples: [StrokeSample], color: UIColor) {
        previewEntity?.removeFromParent()
        previewEntity = nil
        guard let entity = makeStrokeEntity(samples: samples, color: color) else { return }
        strokeRoot.addChild(entity)
        previewEntity = entity
    }

    func commit(samples: [StrokeSample], color: UIColor) {
        previewEntity?.removeFromParent()
        previewEntity = nil
        guard let entity = makeStrokeEntity(samples: samples, color: color) else { return }
        strokeRoot.addChild(entity)
    }

    func clearPreview() {
        previewEntity?.removeFromParent()
        previewEntity = nil
    }

    func clearAll() {
        clearPreview()
        guidedBatcher.removeAll()
        let children = Array(strokeRoot.children)
        children.forEach { $0.removeFromParent() }
        strokeCount = 0
    }

    // MARK: - 应用图片预设

    /// 把图片拆解出的预设铺到引导面上。按笔刷 + 颜色分桶合批，避免上千笔各建 Entity。
    func applyPreset(_ preset: StrokePreset) {
        clearAll()
        guard !preset.steps.isEmpty else { return }
        guidedBatcher.load(preset.steps)
        strokeCount = guidedBatcher.committedCount
    }

    // MARK: - 引导模式

    /// 引导笔迹统一走合批渲染，撤销按 chunk 重建
    private lazy var guidedBatcher = GuidedStrokeBatcher(root: strokeRoot)

    private(set) var strokeCount = 0

    var entityCount: Int { strokeRoot.children.count }

    /// 画出当前步骤的极淡参考笔迹 + 起笔光标
    func showGhost(_ step: PresetStep?) {
        markerEntity?.removeFromParent()
        markerEntity = nil
        guard let step, step.idealStrokePath.count >= 2 else { return }

        let batch = [BatchStroke(path: step.idealStrokePath, width: max(step.width, 0.002))]
        guard let descriptor = StrokeMeshBuilder.buildBatch(batch, thickness: 0.0018),
              let mesh = try? MeshResource.generate(from: descriptor) else { return }

        let ghostMaterial = UnlitMaterial(color: UIColor.black.withAlphaComponent(0.10))
        let ghost = ModelEntity(mesh: mesh, materials: [ghostMaterial])

        // 起笔位置的小圆点
        if let first = step.idealStrokePath.first {
            let dot = MeshResource.generateSphere(radius: max(step.width * 0.55, 0.012))
            let dotMaterial = UnlitMaterial(color: UIColor.systemOrange.withAlphaComponent(0.85))
            let dotEntity = ModelEntity(mesh: dot, materials: [dotMaterial])
            dotEntity.position = first
            ghost.addChild(dotEntity)
        }

        guideRoot.addChild(ghost)
        markerEntity = ghost
    }

    func clearGhost() {
        markerEntity?.removeFromParent()
        markerEntity = nil
    }

    /// 写入一笔预设理想笔迹（用户坐标不参与）
    func commitPresetStep(_ step: PresetStep) {
        guidedBatcher.append(step)
        strokeCount = guidedBatcher.committedCount
    }

    func removeLastPresetStep() {
        guidedBatcher.undo()
        strokeCount = guidedBatcher.committedCount
    }

    func clearGuidedScene() {
        clearGhost()
        clearAll()
    }

    /// 画布截图，用于与参考图做 50% 叠加验证
    func snapshot(completion: @escaping (UIImage?) -> Void) {
        arView.snapshot(saveToHDR: false) { image in
            DispatchQueue.main.async {
                completion(image)
            }
        }
    }
}
