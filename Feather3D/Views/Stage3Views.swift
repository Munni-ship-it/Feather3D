import SwiftUI
import UIKit

/// 预设库：列出 Documents 里的 .s3dpreset，点选进入引导模式
struct PresetLibrarySheet: View {

    @ObservedObject var controller: SketchController
    @ObservedObject private var library: PresetLibrary
    @Environment(\.dismiss) private var dismiss

    init(controller: SketchController) {
        self.controller = controller
        _library = ObservedObject(wrappedValue: controller.library)
    }

    var body: some View {
        NavigationStack {
            List {
                if library.records.isEmpty {
                    Section {
                        VStack(spacing: 8) {
                            Image(systemName: "tray")
                                .font(.system(size: 30, weight: .light))
                                .foregroundStyle(.secondary)
                            Text("还没有预设")
                                .font(.headline)
                            Text("先导入一张图生成预设，保存后会出现在这里。")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                    }
                } else {
                    Section {
                        ForEach(library.records) { record in
                            Button {
                                controller.loadPreset(record)
                                dismiss()
                            } label: {
                                row(record)
                            }
                            .buttonStyle(.plain)
                        }
                        .onDelete { indexSet in
                            for index in indexSet {
                                library.delete(library.records[index])
                            }
                        }
                    } footer: {
                        Text("左滑删除。点选任意预设直接进入引导模式。")
                    }
                }
            }
            .navigationTitle("预设库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        library.reload()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
        }
        .onAppear { library.reload() }
    }

    private func row(_ record: PresetRecord) -> some View {
        HStack(spacing: 12) {
            Group {
                if let image = library.image(for: record) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    ZStack {
                        Color(uiColor: .secondarySystemBackground)
                        Image(systemName: "scribble")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(record.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("\(record.strokeCount) 笔 · \(record.brushKit.map { $0.displayName }.joined(separator: " / "))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(record.modifiedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            Image(systemName: "play.circle")
                .font(.system(size: 20))
                .foregroundStyle(.green)
        }
        .contentShape(Rectangle())
        .padding(.vertical, 4)
    }
}

/// 完成校验：画布截图与原图 50% 叠加
struct ComparisonSheet: View {

    let image: UIImage?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .padding(.horizontal, 16)
                    Text("画布截图与原图按 50% 叠加，偏差会以重影形式显现。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                } else {
                    Text("暂无对比图")
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.top, 16)
            .navigationTitle("对比原图")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
