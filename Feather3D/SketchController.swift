import Foundation
import UIKit
import Combine
import SwiftUI
import QuartzCore
import simd

/// 阶段 1 的核心控制器：自由绘画 + 3D 空间笔迹
/// 阶段 3 会在这里插入容错归属分支（引导模式下忽略真实坐标）
final class SketchController: NSObject, ObservableObject, StrokeTouchDelegate {

    let canvas = RealityCanvas()
    let ink = BrushInkPreview()

    private let haptics = UIImpactFeedbackGenerator(style: .light)

    @Published var strokeCount: Int = 0
    @Published var currentBrush: BrushType = .hardMarker {
        didSet { canvas.currentBrush = currentBrush }
    }
    @Published var currentColor: ColorSwatch = .pencilOrange

    /// 引导模式占位：阶段 3 打开后，输入只作为触发信号
    @Published var isGuidedMode: Bool = false

    // 阶段 2：图片分析
    @Published var analysisState: AnalysisState = .idle
    @Published var showAnalysisSheet: Bool = false
    @Published var savedPresetURL: URL?

    // 阶段 3：引导模式
    @Published var guidedIndex: Int = 0
    @Published var guidedTotal: Int = 0
    @Published var guidedPresetName: String = ""
    @Published var guidedFinished: Bool = false
    @Published var isGuidedPaused: Bool = false
    @Published var showLibrary: Bool = false
    @Published var showComparison: Bool = false
    @Published var comparisonImage: UIImage?
    @Published var perfText: String?

    let library = PresetLibrary()

    private var analyzedPreset: StrokePreset?
    private var guidedPreset: StrokePreset?
    private var guidedReference: UIImage?
    private var lastReferenceImage: UIImage?

    private weak var canvasView: UIView?
    private var activeSamples: [StrokeSample] = []
    private var lastAcceptedPoint: CGPoint = .zero

    /// 采样最小间距（屏幕点），过滤抖动
    private let minSampleDistance: CGFloat = 1.2

    func attach(canvasView: UIView) {
        self.canvasView = canvasView
    }

    // MARK: - 绘制

    private func sample(at point: CGPoint, pressure: Float, tilt: Float) -> StrokeSample? {
        guard let view = canvasView,
              let world = canvas.pointOnPlane(from: point, viewSize: view.bounds.size) else {
            return nil
        }
        return StrokeSample(position: world, pressure: pressure, tilt: tilt)
    }

    func touchBegan(at point: CGPoint, pressure: Float, tilt: Float, in view: UIView) {
        activeSamples.removeAll()
        lastAcceptedPoint = point

        // ---- 容错归属：引导模式下用户输入只是触发信号 ----
        // 不采样用户坐标，直接把当前步骤的 idealStrokePath 写进渲染缓冲
        if guidedPreset != nil {
            consumeGuidedTrigger()
            return
        }

        if let s = sample(at: point, pressure: pressure, tilt: tilt) {
            activeSamples.append(s)
        }
    }

    func touchMoved(at point: CGPoint, pressure: Float, tilt: Float, in view: UIView) {
        guard guidedPreset == nil else { return }
        let dx = point.x - lastAcceptedPoint.x
        let dy = point.y - lastAcceptedPoint.y
        guard sqrt(dx * dx + dy * dy) >= minSampleDistance else { return }
        lastAcceptedPoint = point

        if let s = sample(at: point, pressure: pressure, tilt: tilt) {
            activeSamples.append(s)
            canvas.updatePreview(samples: activeSamples, color: currentColor.uiColor)
        }
    }

    func touchEnded(at point: CGPoint, pressure: Float, tilt: Float, in view: UIView) {
        guard guidedPreset == nil else {
            finishGuidedTrigger()
            return
        }
        if let s = sample(at: point, pressure: pressure, tilt: tilt) {
            activeSamples.append(s)
        }
        commitActiveStroke()
    }

    func touchCancelled() {
        if guidedPreset != nil {
            if guidedTriggerActive {
                canvas.removeLastPresetStep()
                guidedTriggerActive = false
            }
            return
        }
        activeSamples.removeAll()
        canvas.clearPreview()
    }

    private func commitActiveStroke() {
        defer {
            activeSamples.removeAll()
        }
        guard activeSamples.count >= 2 else {
            canvas.clearPreview()
            return
        }
        canvas.commit(samples: activeSamples, color: currentColor.uiColor)
        strokeCount += 1
    }

    // MARK: - 阶段 3：引导模式（容错归属）

    private var guidedTriggerActive = false

    /// 有分析结果就直接进入，否则打开预设库
    func startGuidedMode() {
        if let preset = analyzedPreset {
            startGuided(with: preset, reference: lastReferenceImage)
        } else {
            library.reload()
            showLibrary = true
        }
    }

    func startGuided(with preset: StrokePreset, reference: UIImage?) {
        guard !preset.steps.isEmpty else { return }

        guidedPreset = preset
        guidedReference = reference
        guidedPresetName = preset.name
        guidedTotal = preset.steps.count
        guidedIndex = 0
        guidedFinished = false
        guidedTriggerActive = false
        isGuidedPaused = false
        showComparison = false
        isGuidedMode = true

        canvas.clearGuidedScene()
        canvas.showGhost(preset.steps.first)
        showLibrary = false
    }

    /// 笔尖/手指落下：不采用户坐标，直接写预设笔迹
    private func consumeGuidedTrigger() {
        guard !isGuidedPaused,
              !guidedTriggerActive,
              let preset = guidedPreset,
              guidedIndex < preset.steps.count else { return }
        canvas.commitPresetStep(preset.steps[guidedIndex])
        strokeCount = canvas.strokeCount
        guidedTriggerActive = true
        haptics.impactOccurred(intensity: 0.6)
    }

    /// 一笔结束：只负责推进到下一步
    private func finishGuidedTrigger() {
        guard guidedTriggerActive,
              let preset = guidedPreset else { return }
        guidedTriggerActive = false
        guidedIndex += 1

        if guidedIndex >= preset.steps.count {
            canvas.clearGhost()
            guidedFinished = true
            buildComparison()
        } else {
            canvas.showGhost(preset.steps[guidedIndex])
        }
    }

    func undoGuidedStep() {
        guard let preset = guidedPreset, guidedIndex > 0 else { return }
        if guidedTriggerActive {
            canvas.removeLastPresetStep()
            guidedTriggerActive = false
            strokeCount = canvas.strokeCount
            return
        }
        guidedIndex -= 1
        canvas.removeLastPresetStep()
        strokeCount = canvas.strokeCount
        guidedFinished = false
        showComparison = false
        canvas.showGhost(preset.steps[guidedIndex])
    }

    func exitGuidedMode() {
        guidedPreset = nil
        guidedTriggerActive = false
        guidedIndex = 0
        guidedTotal = 0
        guidedFinished = false
        isGuidedMode = false
        isGuidedPaused = false
        canvas.clearGhost()
    }

    /// 完成校验：画布截图与参考图 50% 叠加
    private func buildComparison() {
        canvas.snapshot { [weak self] image in
            guard let self, let image, let reference = self.guidedReference else { return }
            self.comparisonImage = self.blend(image, reference, alpha: 0.5)
            self.showComparison = true
        }
    }

    private func blend(_ base: UIImage, _ overlay: UIImage, alpha: CGFloat) -> UIImage {
        let size = base.size
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            base.draw(in: CGRect(origin: .zero, size: size))
            overlay.draw(in: CGRect(origin: .zero, size: size), blendMode: .normal, alpha: alpha)
        }
    }

    func loadPreset(_ record: PresetRecord) {
        guard let preset = library.load(record) else { return }
        startGuided(with: preset, reference: library.image(for: record))
    }

    // MARK: - 相机

    func orbitChanged(delta: CGSize) {
        canvas.orbit(delta: delta)
    }

    func zoomChanged(scale: CGFloat) {
        canvas.zoom(scale: scale)
    }

    // MARK: - 操作

    func undoLastStroke() {
        // 阶段 1 只做整体清空，阶段 4 再补逐笔撤销栈
        clearAll()
    }

    func clearAll() {
        canvas.clearAll()
        strokeCount = 0
    }

    func resetCamera() {
        canvas.resetCamera()
    }

    // MARK: - 阶段 2：图片分析

    func analyze(image: UIImage) {
        guard let buffer = RGBAImage(uiImage: image, maxSide: DecompositionOptions().maxAnalysisSide) else {
            analysisState = .failed("图片解码失败")
            showAnalysisSheet = true
            return
        }

        savedPresetURL = nil
        lastReferenceImage = image
        analysisState = .analyzing(DecompositionProgress(iteration: 0, strokeCount: 0, ssim: 0))
        showAnalysisSheet = true

        Task.detached(priority: .userInitiated) { [weak self] in
            let decomposer = StrokeDecomposer(image: buffer)
            let outcome = decomposer.run { progress in
                Task { @MainActor in
                    guard let self else { return }
                    if case .analyzing = self.analysisState {
                        self.analysisState = .analyzing(progress)
                    }
                }
            }

            await MainActor.run {
                guard let self else { return }
                switch outcome {
                case .converged(let result):
                    self.analyzedPreset = result.preset
                    self.analysisState = .finished(result)
                case .needsMoreStrokes(let result):
                    self.analyzedPreset = result.preset
                    self.analysisState = .finished(result)
                case .failed(let message):
                    self.analysisState = .failed(message)
                }
            }
        }
    }

    func applyAnalyzedPreset() {
        guard let preset = analyzedPreset else { return }
        canvas.applyPreset(preset)
        strokeCount = preset.steps.count
    }

    func saveAnalyzedPreset() {
        guard let preset = analyzedPreset else { return }
        do {
            let name = "preset-\(Int(Date().timeIntervalSince1970))"
            savedPresetURL = try PresetCodec.save(preset,
                                                  named: name,
                                                  reference: lastReferenceImage)
            library.reload()
        } catch {
            analysisState = .failed("保存失败：\(error.localizedDescription)")
        }
    }

    func resetAnalysis() {
        analysisState = .idle
        analyzedPreset = nil
        savedPresetURL = nil
    }

    // MARK: - 阶段 4：性能自检

    /// 生成一批合成笔迹，测量合批 + 建网格耗时，用于千笔级压测
    func performStressTest(count: Int = 2000) {
        guard !isGuidedMode else { return }

        var steps: [PresetStep] = []
        steps.reserveCapacity(count)
        for i in 0..<count {
            let t = Float(i) / Float(max(count - 1, 1))
            let y = (t - 0.5) * 1.4
            let x0 = -1.05 + Float(i % 12) * 0.024
            let path = [SIMD3<Float>(x0, y, 0), SIMD3<Float>(x0 + 0.55, y, 0)]
            let brush = BrushType.allCases[i % BrushType.allCases.count]
            let color = SIMD4<Float>(Float((i * 37) % 255) / 255,
                                     Float((i * 91) % 255) / 255,
                                     Float((i * 53) % 255) / 255,
                                     1)
            steps.append(PresetStep(targetPosition: SIMD3<Float>(x0 + 0.27, y, 0),
                                    brushType: brush,
                                    color: color,
                                    idealStrokePath: path,
                                    layerOrder: 0,
                                    width: 0.018))
        }

        let preset = StrokePreset(id: UUID(), name: "压测", brushKit: BrushType.allCases, steps: steps)
        let start = CACurrentMediaTime()
        canvas.applyPreset(preset)
        let elapsed = (CACurrentMediaTime() - start) * 1000
        perfText = String(format: "%d 笔 · 合批耗时 %.0f ms · 实体 %d 个",
                          count, elapsed, canvas.entityCount)
    }
}

/// 图片分析状态机
enum AnalysisState {
    case idle
    case analyzing(DecompositionProgress)
    case finished(DecompositionResult)
    case failed(String)

    var isReady: Bool {
        if case .finished = self { return true }
        return false
    }
}

/// 阶段 1 的固定色板
enum ColorSwatch: String, CaseIterable, Identifiable {
    case pencilOrange, mint, cream, sky, charcoal

    var id: String { rawValue }

    var uiColor: UIColor {
        switch self {
        case .pencilOrange: return UIColor(red: 0.92, green: 0.45, blue: 0.24, alpha: 1)
        case .mint:         return UIColor(red: 0.60, green: 0.76, blue: 0.48, alpha: 1)
        case .cream:        return UIColor(red: 0.96, green: 0.93, blue: 0.85, alpha: 1)
        case .sky:          return UIColor(red: 0.45, green: 0.66, blue: 0.82, alpha: 1)
        case .charcoal:     return UIColor(red: 0.20, green: 0.21, blue: 0.19, alpha: 1)
        }
    }

    var swiftUIColor: Color { Color(uiColor) }
}
