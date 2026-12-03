import Foundation
import UIKit
import Combine
/// 磁盘上的预设条目
struct PresetRecord: Identifiable, Equatable {
    let id: UUID
    let name: String
    let url: URL
    let strokeCount: Int
    let brushKit: [BrushType]
    let modifiedAt: Date

    static func == (lhs: PresetRecord, rhs: PresetRecord) -> Bool { lhs.id == rhs.id }
}

/// .s3dpreset 预设库：扫描 Documents、增删、重命名
final class PresetLibrary: ObservableObject {

    @Published private(set) var records: [PresetRecord] = []
    @Published private(set) var lastError: String?

    init() {
        PresetCodec.migrateIfNeeded()
        reload()
    }

    func reload() {
        lastError = nil
        do {
            let directory = try PresetCodec.presetDirectory()
            let files = try FileManager.default.contentsOfDirectory(at: directory,
                                                                    includingPropertiesForKeys: [.contentModificationDateKey])
            var result: [PresetRecord] = []
            for url in files where url.pathExtension == PresetCodec.fileExtension {
                guard let preset = try? PresetCodec.load(from: url) else { continue }
                let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
                let date = (attributes?[.modificationDate] as? Date) ?? Date.distantPast
                result.append(PresetRecord(id: preset.id,
                                           name: preset.name,
                                           url: url,
                                           strokeCount: preset.steps.count,
                                           brushKit: preset.brushKit,
                                           modifiedAt: date))
            }
            records = result.sorted { $0.modifiedAt > $1.modifiedAt }
        } catch {
            lastError = "读取预设目录失败：\(error.localizedDescription)"
        }
    }

    func load(_ record: PresetRecord) -> StrokePreset? {
        do {
            return try PresetCodec.load(from: record.url)
        } catch {
            lastError = "载入预设失败：\(error.localizedDescription)"
            return nil
        }
    }

    func delete(_ record: PresetRecord) {
        PresetCodec.delete(record.url)
        reload()
    }

    func image(for record: PresetRecord) -> UIImage? {
        PresetCodec.referenceImage(for: record.url)
    }
}
