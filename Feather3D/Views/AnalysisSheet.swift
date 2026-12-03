import SwiftUI
import Foundation
import UIKit

/// 阶段 2：图片分析结果面板（参考图 / 笔画合成 / 收敛指标）
struct AnalysisSheet: View {

    @ObservedObject var controller: SketchController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    content
                }
                .padding(20)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("图片分析")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch controller.analysisState {
        case .idle:
            statusCard(icon: "photo.on.rectangle",
                       title: "等待图片",
                       message: "从相册选择一张图，自动拆解为有序笔画。全程本地计算。")

        case .analyzing(let progress):
            VStack(spacing: 14) {
                ProgressView()
                    .controlSize(.large)
                Text("第 \(progress.iteration + 1) 层 · \(progress.strokeCount) 笔")
                    .font(.headline)
                Text(String(format: "SSIM  %.4f", progress.ssim))
                    .font(.system(.title3, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Text("先铺大色块，再按局部误差逐层加密。")
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
            }

        case .finished(let result):
            resultView(result)

        case .failed(let message):
            statusCard(icon: "exclamationmark.triangle",
                       title: "分析失败",
                       message: message)
        }
    }

    private func resultView(_ result: DecompositionResult) -> some View {
        VStack(spacing: 16) {
            HStack(spacing: 12) {
                imageCard(result.reference, title: "参考图")
                imageCard(result.preview, title: "笔画合成")
            }

            VStack(spacing: 10) {
                metricRow("SSIM", String(format: "%.4f", result.ssim),
                          highlight: result.ssim >= 0.98)
                metricRow("笔画数", "\(result.preset.steps.count)")
                metricRow("迭代层数", "\(result.iterations)")
                metricRow("分析尺寸", "\(result.analysisWidth) × \(result.analysisHeight)")
                metricRow("笔刷组成", result.brushKit.map { $0.displayName }.joined(separator: " / "))
            }
            .padding(14)
            .background(.background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            if result.ssim < 0.98 {
                Label("该图复杂度高，达到笔画安全上限仍未到 0.98。可以继续加密（不设上限），或降低精度目标。",
                       systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 12) {
                Button {
                    controller.applyAnalyzedPreset()
                } label: {
                    Label("应用到画布", systemImage: "square.3.layers.3d")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    controller.saveAnalyzedPreset()
                } label: {
                    Label("保存预设", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }

            Button {
                controller.startGuided(with: result.preset, reference: result.reference)
                dismiss()
            } label: {
                Label("进入引导模式", systemImage: "wand.and.stars")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)

            if let url = controller.savedPresetURL {
                Text("已保存：\(url.lastPathComponent)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text("合成结果与参考图逐像素比对，SSIM ≥ 0.98 视为收敛。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    private func imageCard(_ image: UIImage, title: String) -> some View {
        VStack(spacing: 6) {
            Image(uiImage: image)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(maxWidth: .infinity)
                .frame(height: 190)
                .background(Color(uiColor: .secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func metricRow(_ title: String, _ value: String, highlight: Bool = false) -> some View {
        HStack {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(.subheadline, design: .rounded).weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(highlight ? Color.green : Color.primary)
        }
    }

    private func statusCard(icon: String, title: String, message: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.secondary)
            Text(title).font(.headline)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .background(.background, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
