import SwiftUI
import PhotosUI
import UIKit

struct ContentView: View {

    @StateObject private var controller = SketchController()
    @State private var pickerItem: PhotosPickerItem?
    @State private var showPicker = false

    var body: some View {
        ZStack {
            CanvasView(controller: controller)
                .ignoresSafeArea()

            VStack(spacing: 12) {
                topBar
                Spacer()
                if controller.isGuidedMode {
                    guidedBar
                } else {
                    bottomBar
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .ignoresSafeArea(edges: .bottom)
        }
        .preferredColorScheme(.light)
        .photosPicker(isPresented: $showPicker, selection: $pickerItem, matching: .images)
        .onChange(of: pickerItem?.itemIdentifier) { _, _ in
            guard let item = pickerItem else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    controller.analyze(image: image)
                }
                pickerItem = nil
            }
        }
        .sheet(isPresented: $controller.showAnalysisSheet) {
            AnalysisSheet(controller: controller)
        }
        .sheet(isPresented: $controller.showLibrary) {
            PresetLibrarySheet(controller: controller)
        }
        .sheet(isPresented: $controller.showComparison) {
            ComparisonSheet(image: controller.comparisonImage)
        }
        .alert("性能自检", isPresented: Binding(
            get: { controller.perfText != nil },
            set: { if !$0 { controller.perfText = nil } }
        )) {
            Button("好") { controller.perfText = nil }
        } message: {
            Text(controller.perfText ?? "")
        }
    }

    // MARK: - 顶部

    private var topBar: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Feather3D")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                Text("阶段 1 · 3D 空间笔迹底座")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 8) {
                statPill(title: "笔画", value: "\(controller.strokeCount)")

                Button {
                    controller.startGuidedMode()
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .background(.ultraThinMaterial, in: Circle())

                Button {
                    controller.performStressTest()
                } label: {
                    Image(systemName: "speedometer")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .background(.ultraThinMaterial, in: Circle())

                Button {
                    controller.library.reload()
                    controller.showLibrary = true
                } label: {
                    Image(systemName: "square.stack")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .background(.ultraThinMaterial, in: Circle())

                Button {
                    showPicker = true
                } label: {
                    Image(systemName: "photo.badge.plus")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .background(.ultraThinMaterial, in: Circle())

                Button {
                    controller.resetCamera()
                } label: {
                    Image(systemName: "view.3d")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .background(.ultraThinMaterial, in: Circle())

                Button {
                    controller.clearAll()
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .background(.ultraThinMaterial, in: Circle())
            }
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func brushIcon(_ brush: BrushType) -> String {
        switch brush {
        case .hardMarker: return "highlighter"
        case .softWatercolor: return "drop"
        case .chalk: return "scribble"
        case .pencil: return "pencil"
        }
    }

    private func statPill(title: String, value: String) -> some View {        VStack(spacing: 1) {
            Text(value)
                .font(.system(size: 15, weight: .bold, design: .rounded))
            Text(title)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .frame(width: 46, height: 40)
        .background(.white.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - 底部

    private var bottomBar: some View {
        HStack(spacing: 14) {
            HStack(spacing: 10) {
                ForEach(ColorSwatch.allCases) { swatch in
                    Button {
                        controller.currentColor = swatch
                    } label: {
                        Circle()
                            .fill(swatch.swiftUIColor)
                            .frame(width: 30, height: 30)
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.black.opacity(controller.currentColor == swatch ? 0.55 : 0.08),
                                                  lineWidth: controller.currentColor == swatch ? 2 : 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider().frame(height: 26)

            HStack(spacing: 6) {
                ForEach(BrushType.allCases) { brush in
                    Button {
                        controller.currentBrush = brush
                    } label: {
                        Image(systemName: brushIcon(brush))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(controller.currentBrush == brush ? Color.primary : Color.secondary)
                            .frame(width: 34, height: 34)
                            .background(controller.currentBrush == brush
                                        ? Color.black.opacity(0.08)
                                        : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider().frame(height: 26)

            Label("单指画 · 双指转 · 捏合缩放", systemImage: "hand.draw")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Spacer()

            Text(controller.analysisState.isReady ? "已就绪：可进入引导模式" : "先导入图片生成预设")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    // MARK: - 引导模式 HUD

    private var guidedBar: some View {
        VStack(spacing: 10) {
            HStack {
                Label(controller.guidedPresetName.isEmpty ? "引导模式" : controller.guidedPresetName,
                      systemImage: "wand.and.stars")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text("\(controller.guidedIndex) / \(controller.guidedTotal)")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }

            ProgressView(value: Double(controller.guidedIndex),
                         total: Double(max(controller.guidedTotal, 1)))
                .tint(.green)

            Text(controller.guidedFinished
                 ? "完成 · 落笔位置由预设决定，结果与参考图一致"
                 : (controller.isGuidedPaused
                    ? "已暂停 · 落笔不会推进步骤"
                    : "随便画在哪、画成什么形状，落笔都会变成预设笔迹"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 10) {
                Button {
                    controller.undoGuidedStep()
                } label: {
                    Label("回退一步", systemImage: "arrow.uturn.backward")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .disabled(controller.guidedIndex == 0 && !controller.guidedFinished)

                Button {
                    controller.isGuidedPaused.toggle()
                } label: {
                    Label(controller.isGuidedPaused ? "继续" : "暂停",
                          systemImage: controller.isGuidedPaused ? "play" : "pause")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)

                Button {
                    controller.showComparison = controller.comparisonImage != nil
                } label: {
                    Label("对比原图", systemImage: "rectangle.on.rectangle")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .disabled(controller.comparisonImage == nil)

                Spacer()

                Button {
                    controller.exitGuidedMode()
                } label: {
                    Label("退出", systemImage: "xmark")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

#Preview {
    ContentView()
}
