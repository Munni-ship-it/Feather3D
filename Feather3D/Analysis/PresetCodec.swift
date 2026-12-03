import Foundation
import UIKit
import simd

/// .s3dpreset 编解码：JSON + zlib 压缩 + 坐标量化（缩小体积）
enum PresetCodec {

    static let fileExtension = "s3dpreset"

    static func encode(_ preset: StrokePreset, quantize: Bool = true) throws -> Data {
        let value = quantize ? quantized(preset) : preset
        let encoder = JSONEncoder()
        encoder.outputFormatting = []
        let json = try encoder.encode(value)
        return try (json as NSData).compressed(using: .zlib) as Data
    }

    static func decode(_ data: Data) throws -> StrokePreset {
        let json = try (data as NSData).decompressed(using: .zlib) as Data
        return try JSONDecoder().decode(StrokePreset.self, from: json)
    }

    @discardableResult
    static func save(_ preset: StrokePreset,
                     named name: String,
                     reference: UIImage? = nil) throws -> URL {
        let directory = try presetDirectory()
        let safeName = name.replacingOccurrences(of: "/", with: "-")
        let url = directory.appendingPathComponent("\(safeName).\(fileExtension)")
        try encode(preset).write(to: url, options: .atomic)

        // 参考图作为同名 png 旁挂，用于引导模式的 50% 叠加对比
        let referenceURL = url.deletingPathExtension().appendingPathExtension("png")
        if let reference, let data = reference.pngData() {
            try data.write(to: referenceURL, options: .atomic)
        } else if FileManager.default.fileExists(atPath: referenceURL.path) {
            try? FileManager.default.removeItem(at: referenceURL)
        }

        return url
    }

    static func load(from url: URL) throws -> StrokePreset {
        try decode(try Data(contentsOf: url))
    }

    static func referenceImage(for presetURL: URL) -> UIImage? {
        let url = presetURL.deletingPathExtension().appendingPathExtension("png")
        return UIImage(contentsOfFile: url.path)
    }

    static func delete(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        let png = url.deletingPathExtension().appendingPathExtension("png")
        try? FileManager.default.removeItem(at: png)
    }

    static func documentsDirectory() throws -> URL {
        guard let directory = FileManager.default.urls(for: .documentDirectory,
                                                       in: .userDomainMask).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        return directory
    }

    /// 预设目录：Application Support（不暴露给「文件」App，避免用户误改损坏）
    static func presetDirectory() throws -> URL {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                                  in: .userDomainMask).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        let directory = base.appendingPathComponent("Feather3D/Presets", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// 一次性迁移：把旧版本写在 Documents 里的预设搬到新目录
    static func migrateIfNeeded() {
        let fm = FileManager.default
        guard let documents = try? documentsDirectory(),
              let target = try? presetDirectory() else { return }
        let marker = target.appendingPathComponent(".migrated")
        guard !fm.fileExists(atPath: marker.path) else { return }

        if let files = try? fm.contentsOfDirectory(at: documents, includingPropertiesForKeys: nil) {
            for url in files where url.pathExtension == fileExtension {
                let destination = target.appendingPathComponent(url.lastPathComponent)
                if !fm.fileExists(atPath: destination.path) {
                    try? fm.moveItem(at: url, to: destination)
                }
                let png = url.deletingPathExtension().appendingPathExtension("png")
                if fm.fileExists(atPath: png.path) {
                    let pngDestination = destination.deletingPathExtension().appendingPathExtension("png")
                    try? fm.moveItem(at: png, to: pngDestination)
                }
            }
        }
        try? Data().write(to: marker)
    }

    // MARK: - 量化与抽稀

    private static func quantized(_ preset: StrokePreset) -> StrokePreset {
        let steps = preset.steps.map { step -> PresetStep in
            PresetStep(
                id: step.id,
                targetPosition: quantize(step.targetPosition),
                brushType: step.brushType,
                color: quantize(step.color),
                idealStrokePath: simplify(step.idealStrokePath).map(quantize),
                layerOrder: step.layerOrder,
                width: roundTo(step.width, 4)
            )
        }
        return StrokePreset(id: preset.id, name: preset.name, brushKit: preset.brushKit, steps: steps)
    }

    /// 路径抽稀：连续点间距小于 4mm 的合并，首尾点始终保留
    private static func simplify(_ path: [SIMD3<Float>], minimumDistance: Float = 0.004) -> [SIMD3<Float>] {
        guard path.count > 2 else { return path }
        var result: [SIMD3<Float>] = [path[0]]
        for point in path.dropFirst() {
            if let last = result.last,
               simd_distance(last, point) < minimumDistance {
                continue
            }
            result.append(point)
        }
        if let last = path.last, result.last != last {
            result.append(last)
        }
        return result
    }

    private static func quantize(_ v: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3<Float>(roundTo(v.x, 4), roundTo(v.y, 4), roundTo(v.z, 4))
    }

    private static func quantize(_ v: SIMD4<Float>) -> SIMD4<Float> {
        SIMD4<Float>(roundTo(v.x, 3), roundTo(v.y, 3), roundTo(v.z, 3), roundTo(v.w, 3))
    }

    private static func roundTo(_ value: Float, _ digits: Int) -> Float {
        let factor = powf(10, Float(digits))
        return (value * factor).rounded() / factor
    }
}
