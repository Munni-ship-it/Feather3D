import Foundation
import UIKit
import simd

/// 拆解设置。笔画数不设硬上限，只受安全阈值保护
struct DecompositionOptions {
    var maxAnalysisSide: Int = 160      // 分析分辨率长边
    var targetSSIM: Double = 0.98       // 收敛阈值
    var initialCell: Int = 8            // 首层大色块尺寸（像素）
    var minCell: Int = 1
    var maxStrokes: Int = 30000         // 安全上限，超出即提示用户
    var maxIterations: Int = 20
    var maxCellsPerIteration: Int = 65536   // 单层最大细分数，实际由误差门槛控制
    var stagnationLimit: Int = 3
}

struct DecompositionProgress {
    var iteration: Int
    var strokeCount: Int
    var ssim: Double
}

enum DecompositionOutcome {
    case converged(DecompositionResult)
    case needsMoreStrokes(DecompositionResult)   // 达到安全上限仍未达标
    case failed(String)
}

struct DecompositionResult {
    let preset: StrokePreset
    let ssim: Double
    let preview: UIImage
    let reference: UIImage
    let analysisWidth: Int
    let analysisHeight: Int
    let iterations: Int
    let brushKit: [BrushType]
}

/// 自适应拆解：大色块铺底 → 按误差递归加密 → SSIM 收敛
final class StrokeDecomposer {

    private let image: RGBAImage
    private let options: DecompositionOptions
    private let mapping: CanvasMapping
    private let metrics: ImageMetrics

    private var buffer: [SIMD3<Float>]
    private var steps: [PresetStep] = []

    init(image: RGBAImage, options: DecompositionOptions = DecompositionOptions()) {
        self.image = image
        self.options = options
        self.mapping = CanvasMapping(imageWidth: image.width,
                                     imageHeight: image.height,
                                     planeHalfWidth: 1.15,
                                     planeHalfHeight: 0.78)
        self.metrics = ImageMetrics.compute(image)
        self.buffer = [SIMD3<Float>](repeating: SIMD3<Float>(0.94, 0.94, 0.92),
                                     count: image.width * image.height)
    }

    // MARK: - 主流程

    func run(progress: @escaping (DecompositionProgress) -> Void) -> DecompositionOutcome {
        guard image.width >= 2, image.height >= 2 else {
            return .failed("图片尺寸过小，无法拆解")
        }

        let brushKit = recommendBrushKit()
        var cells = initialCells()
        var layer = 0
        var ssim = 0.0
        var lastSSIM = 0.0
        var stagnation = 0

        while true {
            // 逐块铺色，累积到同一缓冲
            for (index, cell) in cells.enumerated() {
                emit(cell: cell, layer: layer, brushKit: brushKit)
                if index % 256 == 0 {
                    progress(DecompositionProgress(iteration: layer,
                                                   strokeCount: steps.count,
                                                   ssim: ssim))
                }
            }

            ssim = currentSSIM()
            progress(DecompositionProgress(iteration: layer,
                                           strokeCount: steps.count,
                                           ssim: ssim))

            if ssim >= options.targetSSIM { break }
            if steps.count >= options.maxStrokes { break }
            if layer >= options.maxIterations { break }
            if layer > 0 {
                stagnation = (ssim - lastSSIM) < 0.0006 ? stagnation + 1 : 0
                if stagnation >= options.stagnationLimit { break }
            }
            lastSSIM = ssim

            let next = refine(cells)
            if next.isEmpty { break }
            cells = next
            layer += 1
        }

        guard let preview = makePreview() else {
            return .failed("合成结果渲染失败")
        }

        let sortedSteps = steps.sorted { $0.layerOrder < $1.layerOrder }
        let preset = StrokePreset(id: UUID(),
                                  name: "图片预设",
                                  brushKit: brushKit,
                                  steps: sortedSteps)
        let referenceImage = makeReferencePreview() ?? preview

        let result = DecompositionResult(preset: preset,
                                         ssim: ssim,
                                         preview: preview,
                                         reference: referenceImage,
                                         analysisWidth: image.width,
                                         analysisHeight: image.height,
                                         iterations: layer + 1,
                                         brushKit: brushKit)

        if ssim >= options.targetSSIM {
            return .converged(result)
        }
        return .needsMoreStrokes(result)
    }

    // MARK: - 分层

    private struct Cell {
        let x: Int
        let y: Int
        let size: Int
    }

    private func initialCells() -> [Cell] {
        var cells: [Cell] = []
        var y = 0
        while y < image.height {
            var x = 0
            while x < image.width {
                cells.append(Cell(x: x, y: y, size: options.initialCell))
                x += options.initialCell
            }
            y += options.initialCell
        }
        return cells
    }

    private func refine(_ cells: [Cell]) -> [Cell] {
        var scored: [(cell: Cell, error: Float)] = []
        scored.reserveCapacity(cells.count)

        for cell in cells where cell.size > options.minCell {
            let e = error(of: cell)
            if e > 0.0004 {
                scored.append((cell, e))
            }
        }
        guard !scored.isEmpty else { return [] }

        scored.sort { $0.error > $1.error }

        var children: [Cell] = []

        // 不按均值筛除：只要块内还有可测误差就继续细分，直到 1px 或无误差
        for item in scored {
            guard children.count < options.maxCellsPerIteration else { break }
            let size = item.cell.size / 2
            guard size >= options.minCell else { continue }
            for dy in 0..<2 {
                for dx in 0..<2 {
                    let cx = item.cell.x + dx * size
                    let cy = item.cell.y + dy * size
                    if cx < image.width, cy < image.height {
                        children.append(Cell(x: cx, y: cy, size: size))
                    }
                }
            }
        }
        return children
    }

    // MARK: - 生成一笔

    private func emit(cell: Cell, layer: Int, brushKit: [BrushType]) {
        let x0 = cell.x
        let y0 = cell.y
        let x1 = min(cell.x + cell.size, image.width)
        let y1 = min(cell.y + cell.size, image.height)
        guard x1 > x0, y1 > y0 else { return }

        let size = Float(max(x1 - x0, y1 - y0))
        let centerY = (Float(y0) + Float(y1)) * 0.5
        // 胶囊半径取半格，端点各内收半径 → 覆盖范围正好等于格子本身，避免压到邻格
        let radius = size * 0.5

        var start = SIMD2<Float>(Float(x0) + radius, centerY)
        var end = SIMD2<Float>(Float(x1) - radius, centerY)

        let strokeWidth = max(size, 1.0)
        let brush = size <= 2.5
            ? .hardMarker
            : pickBrush(for: SIMD2<Float>((Float(x0) + Float(x1)) * 0.5, centerY), kit: brushKit)
        let color = meanColor(x0: x0, y0: y0, x1: x1, y1: y1)

        // 单像素级时退化成圆点，避免退化线段
        if size <= 1.5 {
            let c = SIMD2<Float>((Float(x0) + Float(x1)) * 0.5, centerY)
            start = c
            end = c
        }

        let stroke = RasterStroke(path: [start, end],
                                  color: color,
                                  widthPixels: strokeWidth,
                                  brush: brush)
        StrokeRasterizer.paint(stroke, into: &buffer, width: image.width, height: image.height)

        let worldStart = mapping.world(start)
        let worldEnd = mapping.world(end)
        let worldCenter = (worldStart + worldEnd) * 0.5

        let step = PresetStep(
            targetPosition: worldCenter,
            brushType: brush,
            color: SIMD4<Float>(color, 1.0),
            idealStrokePath: [worldStart, worldEnd],
            layerOrder: layer,
            width: mapping.worldWidth(pixels: strokeWidth)
        )
        steps.append(step)
    }

    private func meanColor(x0: Int, y0: Int, x1: Int, y1: Int) -> SIMD3<Float> {
        var sum = SIMD3<Float>(0, 0, 0)
        var count: Float = 0
        for y in y0..<y1 {
            for x in x0..<x1 {
                let i = (y * image.width + x) * 4
                sum.x += Float(image.pixels[i])
                sum.y += Float(image.pixels[i + 1])
                sum.z += Float(image.pixels[i + 2])
                count += 1
            }
        }
        guard count > 0 else { return SIMD3<Float>(0.5, 0.5, 0.5) }
        return sum / (count * 255)
    }

    private func pickBrush(for point: SIMD2<Float>, kit: [BrushType]) -> BrushType {
        let px = min(max(Int(point.x), 0), image.width - 1)
        let py = min(max(Int(point.y), 0), image.height - 1)

        // 用局部梯度能量决定笔刷
        let left = image.luma(x: max(px - 1, 0), y: py)
        let right = image.luma(x: min(px + 1, image.width - 1), y: py)
        let up = image.luma(x: px, y: max(py - 1, 0))
        let down = image.luma(x: px, y: min(py + 1, image.height - 1))
        let grad = abs(right - left) + abs(down - up)

        let preferred: BrushType
        if grad > metrics.textureEnergy * 1.6 {
            preferred = .pencil
        } else if grad > metrics.textureEnergy * 0.8 {
            preferred = .hardMarker
        } else {
            preferred = .softWatercolor
        }

        if kit.contains(preferred) { return preferred }
        return kit.first ?? .hardMarker
    }

    /// 局部误差：块内像素与当前合成的平均差，用于决定是否需要继续加密
    private func error(of cell: Cell) -> Float {
        let x1 = min(cell.x + cell.size, image.width)
        let y1 = min(cell.y + cell.size, image.height)
        guard x1 > cell.x, y1 > cell.y else { return 0 }

        var sum: Float = 0
        var count: Float = 0
        for y in cell.y..<y1 {
            for x in cell.x..<x1 {
                let current = buffer[y * image.width + x]
                let target = image.rgb(x: x, y: y)
                let d = current - target
                sum += (d.x * d.x + d.y * d.y + d.z * d.z) / 3
                count += 1
            }
        }
        return count > 0 ? sum / count : 0
    }

    // MARK: - 收敛与输出

    private func currentSSIM() -> Double {
        var reference = [SIMD3<Float>](repeating: .zero, count: image.width * image.height)
        for y in 0..<image.height {
            for x in 0..<image.width {
                reference[y * image.width + x] = image.rgb(x: x, y: y)
            }
        }
        return SSIM.index(reconstructed: buffer,
                          reference: reference,
                          width: image.width,
                          height: image.height)
    }

    private func makePreview() -> UIImage? {
        var bytes = [UInt8](repeating: 255, count: image.width * image.height * 4)
        for i in 0..<(image.width * image.height) {
            let c = buffer[i]
            bytes[i * 4] = UInt8(clamping: Int(c.x * 255))
            bytes[i * 4 + 1] = UInt8(clamping: Int(c.y * 255))
            bytes[i * 4 + 2] = UInt8(clamping: Int(c.z * 255))
            bytes[i * 4 + 3] = 255
        }
        return millerImage(from: bytes, width: image.width, height: image.height)
    }

    private func makeReferencePreview() -> UIImage? {
        millerImage(from: image.pixels, width: image.width, height: image.height)
    }

    private func millerImage(from bytes: [UInt8], width: Int, height: Int) -> UIImage? {
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let cg = CGImage(width: width,
                               height: height,
                               bitsPerComponent: 8,
                               bitsPerPixel: 32,
                               bytesPerRow: width * 4,
                               space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: bitmapInfo,
                               provider: provider,
                               decode: nil,
                               shouldInterpolate: true,
                               intent: .defaultIntent) else { return nil }
        return UIImage(cgImage: cg)
    }

    private func recommendBrushKit() -> [BrushType] {
        var kit: [BrushType] = []
        kit.append(.hardMarker)
        if metrics.edgeDensity > 0.08 { kit.append(.pencil) }
        if metrics.edgeDensity < 0.06 { kit.append(.softWatercolor) }
        if metrics.textureEnergy > 0.35 { kit.append(.chalk) }
        if metrics.colorRichness > 0.02, !kit.contains(.softWatercolor) {
            kit.append(.softWatercolor)
        }
        return kit
    }
}
