import Foundation
import simd

/// 结构相似度（SSIM），用于判断笔画合成结果是否收敛到参考图
enum SSIM {

    static func index(reconstructed: [SIMD3<Float>],
                      reference: [SIMD3<Float>],
                      width: Int,
                      height: Int,
                      window: Int = 8,
                      step: Int = 4) -> Double {
        guard width >= window, height >= window,
              reconstructed.count == width * height,
              reference.count == width * height else {
            return 0
        }

        let count = width * height
        var lumaA = [Double](repeating: 0, count: count)
        var lumaB = [Double](repeating: 0, count: count)
        for i in 0..<count {
            let a = reconstructed[i]
            let b = reference[i]
            lumaA[i] = 0.299 * Double(a.x) + 0.587 * Double(a.y) + 0.114 * Double(a.z)
            lumaB[i] = 0.299 * Double(b.x) + 0.587 * Double(b.y) + 0.114 * Double(b.z)
        }

        let stride = width + 1

        func prefix(_ source: [Double]) -> [Double] {
            var p = [Double](repeating: 0, count: (width + 1) * (height + 1))
            for y in 0..<height {
                var rowSum = 0.0
                for x in 0..<width {
                    rowSum += source[y * width + x]
                    p[(y + 1) * stride + (x + 1)] = p[y * stride + (x + 1)] + rowSum
                }
            }
            return p
        }

        var sqA = [Double](repeating: 0, count: count)
        var sqB = [Double](repeating: 0, count: count)
        var mulAB = [Double](repeating: 0, count: count)
        for i in 0..<count {
            sqA[i] = lumaA[i] * lumaA[i]
            sqB[i] = lumaB[i] * lumaB[i]
            mulAB[i] = lumaA[i] * lumaB[i]
        }

        let pA = prefix(lumaA)
        let pB = prefix(lumaB)
        let pAA = prefix(sqA)
        let pBB = prefix(sqB)
        let pAB = prefix(mulAB)

        func rectSum(_ p: [Double], _ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) -> Double {
            p[y1 * stride + x1] - p[y0 * stride + x1] - p[y1 * stride + x0] + p[y0 * stride + x0]
        }

        let c1 = 0.01 * 0.01
        let c2 = 0.03 * 0.03
        let n = Double(window * window)

        var total = 0.0
        var windows = 0

        var y = 0
        while y + window <= height {
            var x = 0
            while x + window <= width {
                let x1 = x + window
                let y1 = y + window

                let meanA = rectSum(pA, x, y, x1, y1) / n
                let meanB = rectSum(pB, x, y, x1, y1) / n
                let varA = rectSum(pAA, x, y, x1, y1) / n - meanA * meanA
                let varB = rectSum(pBB, x, y, x1, y1) / n - meanB * meanB
                let cov = rectSum(pAB, x, y, x1, y1) / n - meanA * meanB

                let numerator = (2 * meanA * meanB + c1) * (2 * cov + c2)
                let denominator = (meanA * meanA + meanB * meanB + c1) * (varA + varB + c2)
                if denominator != 0 {
                    total += numerator / denominator
                    windows += 1
                }

                x += step
            }
            y += step
        }

        return windows > 0 ? total / Double(windows) : 0
    }
}
