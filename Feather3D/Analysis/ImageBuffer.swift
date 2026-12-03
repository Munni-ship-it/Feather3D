import UIKit
import simd

/// 顶向下的 RGBA8 像素缓冲。CGBitmapContext 的内存布局第 0 行对应图像最上面一行，
/// 整个分析管线统一按「行号 0 = 图像顶部」处理。
struct RGBAImage {
    let width: Int
    let height: Int
    let pixels: [UInt8]

    init?(uiImage: UIImage, maxSide: Int) {
        guard maxSide > 0, uiImage.size.width > 0, uiImage.size.height > 0 else { return nil }

        let longest = max(uiImage.size.width, uiImage.size.height)
        let scale = min(1.0, CGFloat(maxSide) / longest)
        let w = max(1, Int((uiImage.size.width * scale).rounded()))
        let h = max(1, Int((uiImage.size.height * scale).rounded()))
        let targetSize = CGSize(width: w, height: h)

        // 先按 UIImage 的方向信息重绘一次，避免 EXIF 旋转导致分析结果倒置
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let normalized = UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
            uiImage.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        guard let cg = normalized.cgImage else { return nil }

        guard let ctx = RGBAImage.makeContext(width: w, height: h) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

        guard let data = ctx.data else { return nil }
        let count = w * h * 4
        let buffer = UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: count)
        self.width = w
        self.height = h
        self.pixels = Array(buffer)
    }

    static func makeContext(width: Int, height: Int) -> CGContext? {
        CGContext(data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: width * 4,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    func luma(x: Int, y: Int) -> Float {
        let i = (y * width + x) * 4
        return (Float(pixels[i]) * 0.299 + Float(pixels[i + 1]) * 0.587 + Float(pixels[i + 2]) * 0.114) / 255
    }

    func rgb(x: Int, y: Int) -> SIMD3<Float> {
        let i = (y * width + x) * 4
        return SIMD3<Float>(Float(pixels[i]) / 255,
                            Float(pixels[i + 1]) / 255,
                            Float(pixels[i + 2]) / 255)
    }
}

/// 图像特征：给 BrushKit 推荐用，不影响还原精度
struct ImageMetrics {
    let edgeDensity: Float      // 强边缘像素占比
    let textureEnergy: Float    // 高频能量均值
    let colorRichness: Float    // 局部颜色方差
    let distinctColors: Int

    static func compute(_ image: RGBAImage) -> ImageMetrics {
        let w = image.width, h = image.height
        guard w > 2, h > 2 else {
            return ImageMetrics(edgeDensity: 0, textureEnergy: 0, colorRichness: 0, distinctColors: 1)
        }

        // 亮度图 + 颜色粗量化计数
        var luma = [Float](repeating: 0, count: w * h)
        var buckets = Set<Int>()
        for y in 0..<h {
            for x in 0..<w {
                luma[y * w + x] = image.luma(x: x, y: y)
                let i = (y * w + x) * 4
                let r = Int(image.pixels[i]) >> 4
                let g = Int(image.pixels[i + 1]) >> 4
                let b = Int(image.pixels[i + 2]) >> 4
                buckets.insert((r << 8) | (g << 4) | b)
            }
        }

        // Sobel
        var strongEdges = 0
        var energy: Float = 0
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                let a = luma[(y - 1) * w + x - 1], b = luma[(y - 1) * w + x], c = luma[(y - 1) * w + x + 1]
                let d = luma[y * w + x - 1],                          f = luma[y * w + x + 1]
                let g = luma[(y + 1) * w + x - 1], hh = luma[(y + 1) * w + x], i = luma[(y + 1) * w + x + 1]
                let gx = (c + 2 * f + i) - (a + 2 * d + g)
                let gy = (g + 2 * hh + i) - (a + 2 * b + c)
                let mag = sqrt(gx * gx + gy * gy)
                energy += mag
                if mag > 0.35 { strongEdges += 1 }
            }
        }

        let inner = Float((w - 2) * (h - 2))
        let edgeDensity = strongEdges > 0 ? Float(strongEdges) / inner : 0
        let textureEnergy = energy / max(inner, 1)

        // 8×8 局部块的色彩方差均值
        var blockVariance: Float = 0
        var blocks = 0
        let bs = 8
        for by in stride(from: 0, to: h - bs, by: bs) {
            for bx in stride(from: 0, to: w - bs, by: bs) {
                var meanR: Float = 0, meanG: Float = 0, meanB: Float = 0
                for y in by..<(by + bs) {
                    for x in bx..<(bx + bs) {
                        let c = image.rgb(x: x, y: y)
                        meanR += c.x; meanG += c.y; meanB += c.z
                    }
                }
                let n = Float(bs * bs)
                meanR /= n; meanG /= n; meanB /= n

                var variance: Float = 0
                for y in by..<(by + bs) {
                    for x in bx..<(bx + bs) {
                        let c = image.rgb(x: x, y: y)
                        let dr = c.x - meanR, dg = c.y - meanG, db = c.z - meanB
                        variance += (dr * dr + dg * dg + db * db) / 3
                    }
                }
                blockVariance += variance / n
                blocks += 1
            }
        }

        return ImageMetrics(edgeDensity: edgeDensity,
                            textureEnergy: textureEnergy,
                            colorRichness: blocks > 0 ? blockVariance / Float(blocks) : 0,
                            distinctColors: buckets.count)
    }
}
