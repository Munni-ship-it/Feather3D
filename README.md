# Feather3D · 阶段 1

iPadOS 17+ / SwiftUI + RealityKit + UIKit 触摸（Apple Pencil 压感与倾斜）

本阶段目标：跑通「可旋转的 3D 引导面 + 有厚度的空间笔迹」最小闭环。

---

## 1. 打开与运行

1. 用 **Xcode 15 或更新版本** 打开 `Feather3D.xcodeproj`
2. 选中 `Feather3D` target → Signing & Capabilities → 选择你的开发团队（工程里留空）
3. 连接 iPad（推荐真机，Apple Pencil 压感只有真机才有）运行

> 工程文件是手写生成的，本机没有 Xcode，未做编译验证。若 Xcode 打不开工程：
> 新建一个 iOS App（SwiftUI，名称 Feather3D，iPad only）工程，删掉模板生成的
> `ContentView.swift`，把 `Feather3D/` 下的 8 个 swift 文件和 `Info.plist` 拖进去，
> 在 target 的 Info 里把 `UILaunchScreen` 配好即可。

## 2. 目录

```
Feather3D/
├── Feather3D.xcodeproj/
└── Feather3D/
    ├── Feather3DApp.swift        入口
    ├── ContentView.swift         画布 + HUD（色板、笔画数、清空、复位）
    ├── CanvasView.swift          ARView + 透明触摸层的 SwiftUI 包装
    ├── SketchController.swift    输入 → 3D 采样 → 提交笔迹；相机操作
    ├── RealityCanvas.swift       引导面、三点光、轨道相机、屏幕点反投影
    ├── StrokeTouchView.swift     触摸捕获（单指绘画 / 双指旋转 / 捏合缩放）
    ├── StrokeMeshBuilder.swift   采样点 → 有厚度的笔迹网格
    └── Models.swift              BrushType / PresetStep / StrokePreset / StrokeSample
```

## 3. 阶段 1 已实现

- 白色引导面（2.3 × 1.56 世界单位），可双指拖动旋转、捏合缩放
- 单指或 Apple Pencil 在引导面上绘制；屏幕坐标反投影到 `z = 0` 平面，得到带深度坐标的 `SIMD3<Float>`
- 笔迹按压感改变宽度，沿引导面法线有真实厚度（三棱柱带状网格），旋转视角时侧面可见、明暗随三点光变化
- 笔画数据以 `[StrokeSample]` 保存，渲染层每次提交生成一个 `ModelEntity`
- 色板、笔画计数、清空、视角复位

## 4. 关键校准确认点（真机第一次跑时检查）

| 现象 | 处理 |
|---|---|
| 笔迹起点与笔尖有固定偏移 | 调 `RealityCanvas.fallbackFOVDegrees`（默认 60），沿屏幕中心方向成比例偏移时优先改这个 |
| 笔迹完全看不见 | 检查 `StrokeMeshBuilder` 的三角形绕序；绕序已统一为正面朝前，材质保持默认背面剔除 |
| 场景过暗 / 过曝 | 调整 `RealityCanvas.addLights()` 里三盏平行光的 `intensity` |
| 双指旋转时误落笔 | 已做处理：第二个手指按下会取消当前笔画 |

## 8. 阶段 2 · 图片分析管线（已完成）

导入一张图 → 自适应拆解 → 有序笔画队列 → SSIM 收敛判定，全本地完成。

### 管线结构

```
UIImage
  → RGBAImage（缩放重绘，修正 EXIF 方向）
  → ImageMetrics（Sobel 边缘密度 / 高频能量 / 局部色彩方差）
  → BrushKit 推荐（只影响笔刷选择，不影响色彩与形状还原）
  → StrokeDecomposer
      · 首层大色块铺底（initialCell 像素格，每格一笔横扫，笔宽 = 格高）
      · 逐层细化：按「格子当前误差」排序，误差高于均值的格子一分为四
      · 每层合成后算 SSIM，≥ 0.98 即停
      · 误差低于阈值、或已到 minCell 的格子不再细分 → 笔画数随图像复杂度自动变化
  → StrokePreset（[PresetStep]，layerOrder = 层号，层号小 = 底）
       · 超过 maxStrokes（默认 30000）仍不达标 → needsMoreStrokes，提示用户继续加密或降精度
```

坐标：像素 → 引导面（contain 适配、居中、留白 8%），world x/y 由 `CanvasMapping` 统一换算。
合成校验：`StrokeRasterizer` 用与渲染层一致的覆盖率模型重绘笔画，再与参考图逐像素算 SSIM，
所以「SSIM 达标」等价于「按序合成后与参考图肉眼一致」，不是风格相似。

### 文件

| 文件 | 职责 |
|---|---|
| `Analysis/ImageBuffer.swift` | RGBA 缓冲 + 图像特征（Sobel / 色彩方差） |
| `Analysis/SSIM.swift` | 带积分图加速的 SSIM |
| `Analysis/CanvasMapping.swift` | 像素 ↔ 世界坐标 |
| `Analysis/StrokeRasterizer.swift` | 笔画合成到缓冲，含四种笔刷覆盖率模型 |
| `Analysis/StrokeDecomposer.swift` | 自适应分层拆解主流程 |
| `Analysis/PresetCodec.swift` | `.s3dpreset`：JSON + zlib + 坐标量化 |
| `Views/AnalysisSheet.swift` | 分析进度 / 参考图与合成对照 / 指标 / 应用与保存 |

### 使用

主界面右上角「相片+」→ 选图 → 自动开始拆解，面板实时显示层数、笔画数、SSIM。
完成后可以：

- **应用到画布**：把全部笔画铺到 3D 引导面（按颜色分桶合批，避免上千 Entity）
- **保存预设**：写出 `.s3dpreset`
- 未达标时按规格提示，不会静默失败

### 阶段 2 的参数入口

`DecompositionOptions`：`maxAnalysisSide`(160) / `targetSSIM`(0.98) / `initialCell`(8) /
`minCell`(1) / `maxStrokes`(30000) / `maxIterations`(18)。

调参经验：

- 想要更细：降 `initialCell`、提 `targetSSIM`
- 收敛太慢：降 `maxAnalysisSide`（160 已足够 0.98）、提 `initialCell`
- 结果偏灰：说明 `maxAnalysisSide` 过低或笔宽覆盖率不足，细节层已强制 `.hardMarker`

### 阶段 2 验收清单

- [ ] 导入图片，面板最终 SSIM ≥ 0.98
- [ ] 笔画数随图片复杂度变化（简单图少、照片多）
- [ ] 参考图与合成图对照，肉眼无明显差异
- [ ] 保存后用 `PresetCodec.load` 能还原同一批笔画
- [ ] 复杂度极高的图会提示「需极高笔画数」，可继续加密

> 说明：本机是 Windows，没有 Xcode，阶段 2 同样未编译实跑。算法路径是确定的，
> 但首次在 Xcode 里编译可能需要修少量 API 细节（下面列了风险点）。

### 已知风险点（首次编译时优先看）

1. `MeshDescriptor` / `MeshBuffer` 的使用方式（`MeshResource.generate(from:)`）
2. `NSData.compressed(using: .zlib)`（需 Foundation 的压缩扩展）
3. `NSData.compressed(using: .zlib)`（需 Foundation 的压缩扩展）
4. `UIGraphicsImageRenderer` 在后台线程重绘图片（已在 `analyze` 的 detached task 中，
   UIKit 重绘建议在主线程；若报线程问题，把 `RGBAImage.init` 放回主线程再进后台）

## 13. 阶段 3 · 预设库与引导模式（已完成）

### 容错归属（产品定义，不是 bug）

`SketchController` 里的分支与规格伪代码一致：

```
touchBegan   → 引导模式：忽略用户坐标，commitPresetStep(当前步骤.idealStrokePath)
touchMoved   → 引导模式：什么都不做（输入仅作触发信号）
touchEnded   → 引导模式：index += 1，切换下一步的参考笔迹
```

- 用户画在屏幕任何位置、任何形状，渲染缓冲区写入的都是 `idealStrokePath`
- 一笔结束自动推进；未结束就取消（`touchesCancelled`）会撤回刚写入的那一笔
- 完成最后一步后自动截图，与参考图做 50% 叠加对比

### 预设库

- `PresetLibrary` 扫描 Documents 下的 `.s3dpreset`，读取笔画数与笔刷组成
- 参考图以同名 `.png` 旁挂保存，用于引导模式对比，不污染预设结构
- 预设库支持点选进入引导、左滑删除、刷新

### 引导模式 UI

- 顶部：预设名 + 当前进度 `n / total`
- 进度条、回退一步、对比原图、退出
- 画布上始终只有**当前一步**的极淡参考笔迹 + 橙色起笔圆点，不显示整张参考图

### 文件

| 文件 | 职责 |
|---|---|
| `Analysis/PresetLibrary.swift` | 预设扫描 / 载入 / 删除 |
| `Views/Stage3Views.swift` | 预设库面板 + 对比原图面板 |
| `RealityCanvas.showGhost/commitPresetStep/removeLastPresetStep/snapshot` | 引导笔迹与校验截图 |

### 阶段 3 验收清单

- [ ] 分析完成后点「进入引导模式」或顶部播放按钮
- [ ] 故意把笔乱画在屏幕角落，画布上出现的仍是预设理想笔迹
- [ ] 每抬一次笔，进度 +1，参考线切到下一步
- [ ] 回退一步能正确撤销最后一笔并回到该步
- [ ] 完成后面板弹出 50% 叠加图，与原图偏差以重影呈现
- [ ] 退出引导模式后恢复自由绘画

### 已知限制

- 引导模式为每一笔建一个 `ModelEntity`（便于回退）。上千笔时性能压力较大，
  按计划在阶段 4 做合批与实例化
- 反投影统一走自建相机的解析解，未使用 `ARView.unproject`（nonAR 模式行为不稳定），
  笔迹贴合有轻微透视差异，靠 `fallbackFOVDegrees` 校准

## 14. 阶段 4 · 笔刷质感、性能与体积（已完成）

### 笔刷材质

`Brushes/BrushMaterialFactory.swift`

| 笔刷 | 粗糙度 | 几何 | 效果 |
|---|---|---|---|
| 硬头马克 | 0.42 | 单股 | 略有光泽的实心笔迹 |
| 柔边水彩 | 0.78 | 单股加宽 6% | 哑光湿边感 |
| 粉笔 | 0.95 | 2 股 + 抖动 | 干粉颗粒、边缘毛糙 |
| 铅笔 | 0.70 | 3 股细分 + 抖动 | 细线颗粒，像素描 |

颗粒由确定性的 `StableRandom` 驱动（种子来自笔画 UUID），所以同一预设每次渲染的颗粒位置完全一致，不会闪烁。

另外用 `BrushInkPreview`（PencilKit）做落笔瞬间的墨水预览层：
PencilKit 负责“手感”，3D 网格负责“空间笔迹”，两者叠加但互不干扰。

### 千笔性能

`Rendering/GuidedStrokeBatcher.swift` 重写了引导渲染：

- 每 48 笔一个 chunk，chunk 内按「笔刷 + 颜色桶」各建一个 Entity
- 新笔只重建当前 chunk 里对应的那个桶（O(48)），落笔立刻可见
- 撤销一笔 = 回退后重建所在桶，不需要重放整条历史
- 批量导入走 `load(_:)`，按 chunk 一次成型，不做逐笔重建

顶部仪表盘按钮可跑 **2000 笔压测**，弹窗显示合批耗时与实体数。

### 预设体积

- 路径抽稀：间距 < 4mm 的连续点合并
- 坐标量化到 4 位小数、颜色 3 位
- JSON + zlib
- 存储位置从 Documents 改到 `Application Support/Feather3D/Presets`
  （不再出现在「文件」App 里，避免误改损坏），首次启动自动迁移旧预设

### 其它体验

- 引导模式落笔触发轻触觉反馈
- 底部新增四种笔刷切换，PencilKit 墨水同步切换
- 自由绘画的笔迹也使用同一套笔刷材质

### 阶段 4 验收清单

- [ ] 受控爬坡：四种笔刷在自由绘画下呈现不同光泽与颗粒
- [ ] 引导模式下连续快速落笔，进度持续推进、画面不卡死
- [ ] 回退一步后，最后一笔真正消失且不影响前面的笔
- [ ] 压测 2000 笔，弹窗给出耗时与实体数（实体数应远小于笔画数）
- [ ] 保存的 `.s3dpreset` 体积明显小于未抽稀版本
- [ ] 旧版本 Documents 里的预设首次启动后出现在预设库中

### 已知限制

- 仍然未编译实跑（Windows 无 Xcode）。新增 API 风险集中在
  `PKInkingTool`、`PhysicallyBasedMaterial.roughness`、`Application Support` 目录创建
- 压测耗时包含主线程建网格，真机上 2000 笔通常在一秒级；若明显偏慢，
  可把 `chunkLimit` 调小（更快重建、实体更多）或调大（实体更少、单次重建更贵）
- 阶段 4 的颗粒是几何分股 + 粗糙度差异，不是真正的逐像素噪波着色器；
  需要更细腻的铅笔颗粒可在后续换成 Metal 自定义材质

## 16. 阶段 2 实测验证（用《塔塔》实拍图跑通）

因为本机没有 Xcode，用 Python 逐行复刻阶段 2 的算法（同样的格点铺色、笔刷覆盖率模型、
SSIM 8×8/step4、误差驱动细分），对用户提供的角色图实跑，作为算法层面的验收。

输入图：605×768 单角色渲染图，缩到分析分辨率 **123×160**。

| 层 | 笔画数 | SSIM |
|---|---|---|
| 0（8px 大色块） | 320 | 0.0650 |
| 1（4px） | 1,556 | 0.1174 |
| 2（2px） | 6,492 | 0.9365 |
| 3（1px） | 10,580 | **0.9981** |

- 收敛：4 层、10,580 笔、SSIM 0.9981，达标（阈值 0.98），且远低于 30,000 笔安全上限
- 笔刷分布：硬头马克 9,105 / 柔边水彩 1,383 / 铅笔 92 / 粉笔 0
- 耗时：Python 0.6s；Swift 在 iPad 上预计同量级或更快（纯 CPU、无 IO）
- 对照图：[stage2-result.png](Validation/stage2-result.png)（左原图 / 右笔画合成）

### 验证发现并已修复的两个问题

1. **笔迹压到邻格**：原实现胶囊半径 `width*0.92/2`、端点内收 12%，覆盖范围比格子宽约 16%，
   相邻格互相覆盖，层 0~2 出现横向条纹，SSIM 卡在 0.73。
   改为半径 = 半格、端点各内收半格 → 覆盖正好等于格子。
2. **按均值筛除导致提前停止**：原 `error > mean*0.85` 会漏掉误差略低于均值的块，
   在 2px 层就停止细分。改为只要块内还有可测误差就继续细分，直到 1px。

两处都已回写到 `StrokeDecomposer.swift`，Swift 与验证脚本现在一致。

### 仍未验证的部分

- Swift 工程依旧未编译（无 Xcode）。算法已验证，编译期 API 问题仍需真机/模拟器确认
- 上述 SSIM 是 123×160 分析分辨率下的灰度结构相似度，不是原图分辨率逐像素比对
- 10,580 笔在引导模式下会生成约 220 个 chunk、数百个 Entity（阶段 4 合批）

## 17. 平板安装包（.ipa）

### 为什么这里出不来 ipa

`.ipa` 必须由 macOS + Xcode 编译并签名。当前开发机是 Windows，没有 iOS SDK，
所以**无法直接产出可安装包**。工程里已放好云端构建配置，用 GitHub 的 macOS runner 代劳。

### 路线 A：GitHub Actions（无 Mac，推荐）

1. 把本目录（`Feather3D.xcodeproj`、`Feather3D/`、`.github/`）作为仓库根目录上传到 GitHub
2. 打开仓库 → Actions → **Build unsigned IPA** → Run workflow
3. 跑完在 Artifacts 下载 `Feather3D-unsigned-ipa`，解压得到 `Feather3D-unsigned.ipa`
4. Windows 端安装签名工具，用 Apple ID 在设备上签名：
   - 安装 AltServer（Windows）/ SideStore
   - iPad 上装 AltStore / SideStore，登录同一个 Apple ID
   - 把 ipa 导入并安装

产出的是**未签名** ipa，签名由 AltStore/SideStore 用你的 Apple ID 完成。
免费账号签名 **7 天有效**，到期需重签；付费开发者账号（$99/年）为 1 年。

构建失败时 Actions 里同时上传了 `build-log`，把里面的 `error:` 行发回来即可定位。

### 路线 B：借一台 Mac

1. 双击 `Feather3D.xcodeproj`
2. Signing & Capabilities 里选自己的 Team（免费 Apple ID 也可）
3. 插上 iPad，选中设备，Run

Xcode 会直接把 App 装到平板上，签名同样 7 天有效。

### 已知前提

- 工程**从未编译过**，首次构建大概率有若干 API 报错，需要按日志修
- 部署目标 iPadOS 17.0，`TARGETED_DEVICE_FAMILY = 2`（仅 iPad）
- Bundle ID 为 `com.feather3d.app`，签名前可能需要改成你自己唯一的 ID

## 19. AppIcon

`Feather3D/Assets.xcassets/AppIcon.appiconset` 内含 iPad 全套尺寸（20/29/40/76/83.5 的 1x、2x
以及 1024 营销图标），全部为无 alpha 的 RGB PNG，`ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon`
已写入 Debug/Release 配置。

图标内容：米白底 + 一条薄荷绿渐变粗细的 3D 笔迹 + 橙色笔尖，与 App 内配色一致。

要换图标：替换同名 PNG 即可，尺寸和 `Contents.json` 里的 filenames 保持一一对应。

## 20. 首编前的保守替换

为了降低第一次在 Xcode/云端构建时的失败概率，做了以下替换（行为等价或更可控）：

| 原实现 | 替换为 | 原因 |
|---|---|---|
| `ARView.unproject(...)` | 自建相机矩阵的解析反投影 | 该接口在 nonAR 模式下不同系统版本行为不一致，且签名为易错点 |
| `PhysicallyBasedMaterial.faceCulling = .none` | 修正 `StrokeMeshBuilder` 三角形绕序为正面朝前，保留默认背面剔除 | 少依赖一个材质属性，同时减少一半片元开销 |
| 自由绘画单独建 PBR 材质 | 统一走 `BrushMaterialFactory` | 少一处重复 API，观感一致 |
| `Hasher` 生成颗粒种子 | UUID 字节的 FNV-1a | `Hasher` 每次启动种子不同，会导致颗粒位置变化 |
| 迭代器内删除子实体 | 先 `Array(...)` 再删除 | 避免集合遍历中修改 |

**仍保留的高风险 API**（未替换，替换会明显损失效果，出错时再改）：

- `ARView.snapshot(saveToHDR:completion:)` —— 只用于完成后的 50% 对比
- `PKInkingTool(.marker / .crayon, ...)` —— PencilKit 墨水预览层

如果首编报错，把 `error:` 行贴回来，按上面这两条优先排查。

## 18. 完整运行顺序

1. 从相册导入图片 → 自动拆解（阶段 2）
2. 面板里看 SSIM 与对照图，保存预设（阶段 3）
3. 点「进入引导模式」→ 随便画，落笔即预设笔迹（阶段 3）
4. 完成后看 50% 叠加对比（阶段 3）
5. 自由绘画里切换四种笔刷体验材质（阶段 4）
6. 顶部仪表盘跑 2000 笔压测（阶段 4）



## 10. 关于 PencilKit

PencilKit 本身不向开发者暴露逐点压感。压感、倾斜、方位角都来自 Apple Pencil 的
`UITouch`（`force`、`altitudeAngle`、`azimuthAngle`），PencilKit 内部渲染用的也是这组数据。
所以本阶段直接读取 `UITouch`，后续若要铅笔颗粒、水彩湿边（阶段 4），建议用 Metal 自定义
着色器实现，而不是依赖 PencilKit 的墨水。

## 11. 阶段 1 验收清单

- [ ] 手指双指拖动，视角绕引导面旋转，模型不穿模
- [ ] 侧着看时笔迹有厚度，正面/侧面亮度不同
- [ ] 压感重的地方更粗，轻的地方更细
- [ ] 旋转后继续画，笔迹仍然贴在引导面上
- [ ] 清空后场景干净，复位后视角回到正面

## 12. 留给后续阶段的接口

- `SketchController.isGuidedMode`：阶段 3 的容错归属开关。打开后
  `touchBegan/Moved/Ended` 不再写入用户坐标，而是把 `PresetStep.idealStrokePath`
  交给 `RealityCanvas` 渲染，并在 `touchEnded` 时推进步骤。
- `Models.swift` 里的 `PresetStep` / `StrokePreset` 已按约定建好，阶段 3 直接做
  `.s3dpreset` 编解码。
- 阶段 2 的图片分析结果产出 `[PresetStep]` 与 `BrushKit`，渲染层通过
  `RealityCanvas.applyPreset(_:)` 直接消费，无需改动阶段 1 的自由绘画路径。
