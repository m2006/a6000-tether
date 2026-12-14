import SwiftUI
import Vision
import Photos
import UniformTypeIdentifiers

struct PhotoEditorView: View {
    let photo: CapturedPhoto

    @EnvironmentObject private var studio: StudioController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    @State private var adjustments: PhotoEditAdjustments
    @State private var undoStack: [PhotoEditAdjustments] = []
    @State private var redoStack: [PhotoEditAdjustments] = []
    @State private var selectedTab: EditorTab = .color
    @State private var colorSub: ColorSub = .basic
    @State private var previewImage: UIImage?
    @State private var basePreview: UIImage?
    @State private var face: VNFaceObservation?
    @State private var faceChecked = false
    @State private var isComparing = false
    @State private var showSavePreset = false
    @State private var presetName = ""
    @State private var showSyncConfirm = false
    @State private var showExportShare = false
    @State private var exportURL: URL?
    @State private var toast: String?
    @State private var cropAspect: CropAspectPreset = .free
    @State private var isCropping = false
    @State private var draftCrop: CGRect = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
    @State private var isRendering = false
    @State private var isExporting = false
    @State private var renderGeneration = 0
    @State private var isPressingPreview = false
    @State private var compareBeforePress = false
    @State private var pendingAdjustments: PhotoEditAdjustments?
    @State private var sliderUndoPushed = false
    @State private var liquifyMode: LiquifyMode = .push
    @State private var brushRadius: Double = 0.08
    @State private var brushStrength: Double = 0.45
    @State private var currentStrokePoints: [CodablePoint] = []
    @State private var hslBand: HSLBand = .red
    @State private var currentPhotoID: CapturedPhoto.ID

    private let previewMaxPixels: CGFloat = 1280

    private var isLandscape: Bool { verticalSizeClass == .compact }

    private var currentPhoto: CapturedPhoto {
        studio.photos.first(where: { $0.id == currentPhotoID }) ?? photo
    }

    init(photo: CapturedPhoto) {
        self.photo = photo
        _currentPhotoID = State(initialValue: photo.id)
        _adjustments = State(initialValue: .identity)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                StudioTheme.bg.ignoresSafeArea()
                if isLandscape {
                    landscapeLayout
                } else {
                    portraitLayout
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text("修图").font(.headline)
                        Text("\(currentPhoto.mediaKind.badgeTitle) · \(currentPhoto.fileName)")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("完成") { commitAndDismiss() }
                        .fontWeight(.semibold)
                }
            }
            .alert("保存为预设", isPresented: $showSavePreset) {
                TextField("预设名称", text: $presetName)
                Button("保存") { saveCurrentAsPreset() }
                Button("取消", role: .cancel) {}
            }
            .confirmationDialog("同步到本项目其它照片？", isPresented: $showSyncConfirm, titleVisibility: .visible) {
                Button("同步效果") {
                    let count = studio.syncAdjustments(adjustments, from: currentPhoto)
                    flash("已同步到另外 \(count) 张")
                }
                Button("取消", role: .cancel) {}
            }
            .sheet(isPresented: $showExportShare) {
                if let exportURL {
                    ActivityView(activityItems: [exportURL])
                }
            }
            .overlay(alignment: .top) {
                if let toast {
                    Text(toast)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.75), in: Capsule())
                        .padding(.top, 56)
                }
            }
            .task(id: currentPhotoID) {
                await loadCurrentPhoto()
            }
            .onChange(of: adjustments) { _, newValue in
                schedulePreview(newValue)
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: Layouts

    private var portraitLayout: some View {
        VStack(spacing: 0) {
            editorToolbar
            previewArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            filmStrip
            if isCropping {
                cropControls
            } else {
                tabBar
                tabContent
                    .frame(height: panelHeight)
            }
        }
    }

    private var landscapeLayout: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                editorToolbar
                previewArea
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                filmStrip
            }
            .frame(maxWidth: .infinity)

            VStack(spacing: 0) {
                if isCropping {
                    cropControls
                } else {
                    tabBar
                    tabContent
                }
            }
            .frame(width: 300)
            .background(StudioTheme.panel)
        }
    }

    private var panelHeight: CGFloat {
        switch selectedTab {
        case .preset: return 130
        case .curve, .hsl: return 190
        case .liquify, .heal: return 150
        default: return 176
        }
    }

    // MARK: Toolbar

    private var editorToolbar: some View {
        HStack(spacing: 12) {
            toolIcon("arrow.uturn.backward", enabled: !undoStack.isEmpty) { undo() }
            toolIcon("arrow.uturn.forward", enabled: !redoStack.isEmpty) { redo() }
            toolIcon("arrow.counterclockwise", enabled: !adjustments.isIdentity) {
                pushUndo(); adjustments = .identity; flash("已重置")
            }
            Spacer()
            Button {
                isComparing.toggle()
            } label: {
                Image(systemName: isComparing ? "photo" : "rectangle.on.rectangle")
                    .foregroundStyle(isComparing ? Color.orange : .white.opacity(0.9))
                    .frame(width: 32, height: 32)
            }
            Menu {
                Button("导出修图 JPEG 到相册") { exportToAlbum() }
                Button("分享修图 JPEG") { exportAndShare() }
                if currentPhoto.isRAW {
                    ShareLink("分享 ARW 原文件", item: currentPhoto.fileURL)
                }
                Button("同步到其它照片…") { showSyncConfirm = true }
                Button("存为预设…") { presetName = "我的预设"; showSavePreset = true }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 32, height: 32)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
    }

    private func toolIcon(_ name: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.body.weight(.semibold))
                .foregroundStyle(enabled ? .white.opacity(0.9) : .white.opacity(0.22))
                .frame(width: 32, height: 32)
        }
        .disabled(!enabled)
    }

    // MARK: Preview

    private var previewArea: some View {
        GeometryReader { geo in
            let image = (isComparing ? basePreview : previewImage) ?? basePreview
            ZStack {
                Color.black
                if let image {
                    let fit = fitted(image.size, in: geo.size)
                    Image(uiImage: image)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: fit.width, height: fit.height)
                        .gesture(previewGesture(in: fit, container: geo.size))
                } else {
                    ProgressView().tint(.white)
                }
                if isComparing {
                    Text("原图")
                        .font(.caption2.weight(.semibold))
                        .padding(6)
                        .background(.black.opacity(0.55), in: Capsule())
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .padding(8)
                }
                if selectedTab == .beauty && faceChecked && face == nil {
                    Text("未检测到人脸，美颜不会生效")
                        .font(.caption2)
                        .padding(6)
                        .background(.black.opacity(0.6), in: Capsule())
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(10)
                }
                if isRendering || isExporting {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(10)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private func previewGesture(in fit: CGSize, container: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if selectedTab == .liquify || selectedTab == .heal {
                    let p = normalizedPoint(value.location, fit: fit, container: container)
                    if selectedTab == .liquify {
                        currentStrokePoints.append(CodablePoint(p))
                    }
                } else {
                    if !isPressingPreview {
                        compareBeforePress = isComparing
                        isPressingPreview = true
                    }
                    isComparing = true
                }
            }
            .onEnded { value in
                if selectedTab == .liquify {
                    finishLiquifyStroke()
                } else if selectedTab == .heal {
                    let p = normalizedPoint(value.location, fit: fit, container: container)
                    pushUndo()
                    var next = adjustments
                    next.healStrokes.append(HealStroke(center: CodablePoint(p), radius: brushRadius))
                    adjustments = next
                } else {
                    isComparing = compareBeforePress
                    isPressingPreview = false
                }
            }
    }

    private func normalizedPoint(_ loc: CGPoint, fit: CGSize, container: CGSize) -> CGPoint {
        let origin = CGPoint(x: (container.width - fit.width) / 2, y: (container.height - fit.height) / 2)
        let x = (loc.x - origin.x) / max(fit.width, 1)
        let y = (loc.y - origin.y) / max(fit.height, 1)
        return CGPoint(x: min(max(x, 0), 1), y: min(max(y, 0), 1))
    }

    private func finishLiquifyStroke() {
        guard currentStrokePoints.count >= 1 else { return }
        pushUndo()
        var next = adjustments
        next.liquifyStrokes.append(LiquifyStroke(mode: liquifyMode, points: currentStrokePoints, radius: brushRadius, strength: brushStrength))
        adjustments = next
        currentStrokePoints = []
    }

    // MARK: Film strip

    private var filmStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 6) {
                ForEach(studio.photos) { p in
                    Button {
                        guard p.id != currentPhotoID else { return }
                        // 切图前保存当前
                        studio.saveAdjustments(adjustments, for: currentPhoto)
                        currentPhotoID = p.id
                    } label: {
                        AsyncPhotoThumbnail(
                            photo: p,
                            maxPixelSize: 160,
                            adjustments: studio.adjustments(for: p)
                        )
                        .frame(width: 48, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                        .overlay(
                            RoundedRectangle(cornerRadius: 3)
                                .strokeBorder(p.id == currentPhotoID ? Color.white : Color.clear, lineWidth: 1.5)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
        }
        .frame(height: 52)
        .padding(.vertical, 4)
    }

    // MARK: Tabs

    private var tabBar: some View {
        VStack(spacing: 0) {
            StudioHairline()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(EditorTab.allCases) { tab in
                        Button {
                            selectedTab = tab
                        } label: {
                            VStack(spacing: 6) {
                                Text(tab.title)
                                    .font(.system(size: 13, weight: selectedTab == tab ? .semibold : .regular))
                                    .foregroundStyle(selectedTab == tab ? StudioTheme.text : StudioTheme.secondary)
                                Rectangle()
                                    .fill(selectedTab == tab ? StudioTheme.accent : Color.clear)
                                    .frame(height: 1.5)
                                    .padding(.horizontal, 6)
                            }
                            .padding(.horizontal, 10)
                            .padding(.top, 10)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 6)
            }
            StudioHairline()
        }
        .background(StudioTheme.panel)
    }

    @ViewBuilder
    private var tabContent: some View {
        switch selectedTab {
        case .color:
            colorPanel
        case .curve:
            curvePanel
        case .hsl:
            hslPanel
        case .compose:
            composePanel
        case .beauty:
            beautyPanel
        case .liquify:
            liquifyPanel
        case .heal:
            healPanel
        case .preset:
            presetPanel
        }
    }

    private var colorPanel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach(ColorSub.allCases) { sub in
                    Button(sub.title) { colorSub = sub }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(colorSub == sub ? .white : .white.opacity(0.35))
                }
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)

            ScrollView {
                VStack(spacing: 8) {
                    switch colorSub {
                    case .basic:
                        editSlider("曝光", value: binding(\.exposure, -2...2), range: -2...2)
                        editSlider("对比度", value: binding(\.contrast, -1...1), range: -1...1)
                        editSlider("高光", value: binding(\.highlights, -1...1), range: -1...1)
                        editSlider("阴影", value: binding(\.shadows, -1...1), range: -1...1)
                        editSlider("白色", value: binding(\.whites, -1...1), range: -1...1)
                        editSlider("黑色", value: binding(\.blacks, -1...1), range: -1...1)
                    case .presence:
                        editSlider("色温", value: binding(\.temperature, -1...1), range: -1...1)
                        editSlider("色调", value: binding(\.tint, -1...1), range: -1...1)
                        editSlider("自然饱和度", value: binding(\.vibrance, -1...1), range: -1...1)
                        editSlider("饱和度", value: binding(\.saturation, -1...1), range: -1...1)
                        editSlider("清晰度", value: binding(\.clarity, -1...1), range: -1...1)
                        editSlider("锐化", value: binding(\.sharpness, 0...1), range: 0...1, bipolar: false)
                        editSlider("降噪", value: binding(\.noiseReduction, 0...1), range: 0...1, bipolar: false)
                        editSlider("暗角", value: binding(\.vignette, 0...1), range: 0...1, bipolar: false)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
        }
    }

    private var curvePanel: some View {
        VStack(spacing: 8) {
            Text("RGB 曲线（拖动节点）")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.45))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
            CurveEditor(values: Binding(
                get: { adjustments.curveMaster },
                set: { newValue in
                    if !sliderUndoPushed { pushUndo(); sliderUndoPushed = true }
                    adjustments.curveMaster = newValue
                }
            ))
            .frame(height: 120)
            .padding(.horizontal, 12)
            .onDisappear { sliderUndoPushed = false }
        }
        .padding(.top, 8)
    }

    private var hslPanel: some View {
        VStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(HSLBand.allCases) { band in
                        Button(band.title) { hslBand = band }
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(hslBand == band ? Color.white.opacity(0.2) : Color.white.opacity(0.06)))
                            .foregroundStyle(.white)
                    }
                }
                .padding(.horizontal, 12)
            }
            let idx = hslBand.rawValue
            editSlider("色相", value: hslBinding(\.hslHue, index: idx), range: -1...1)
                .padding(.horizontal, 12)
            editSlider("饱和度", value: hslBinding(\.hslSat, index: idx), range: -1...1)
                .padding(.horizontal, 12)
            editSlider("明度", value: hslBinding(\.hslLum, index: idx), range: -1...1)
                .padding(.horizontal, 12)
        }
        .padding(.top, 6)
    }

    private var composePanel: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                composeBtn("左转", "rotate.left") { pushUndo(); var n = adjustments; n.rotateLeft(); adjustments = n }
                composeBtn("右转", "rotate.right") { pushUndo(); var n = adjustments; n.rotateRight(); adjustments = n }
                composeBtn("翻转", "arrow.left.and.right.righttriangle.left.righttriangle.right") {
                    pushUndo(); adjustments.flipHorizontal.toggle()
                }
                composeBtn(adjustments.cropRect == nil ? "裁剪" : "改裁剪", "crop") { beginCrop() }
            }
            .padding(.horizontal, 12)
            editSlider("拉直", value: binding(\.straightenDegrees, -45...45), range: -45...45)
                .padding(.horizontal, 12)
            if adjustments.cropRect != nil {
                Button("清除裁剪") {
                    pushUndo(); adjustments.cropRect = nil
                }
                .font(.caption)
                .foregroundStyle(.orange)
            }
        }
        .padding(.top, 10)
    }

    private var beautyPanel: some View {
        VStack(spacing: 8) {
            if faceChecked && face == nil {
                Text("未检测到人脸。磨皮 / 美白 / 瘦脸 / 大眼不会改图。")
                    .font(.caption2)
                    .foregroundStyle(.orange.opacity(0.9))
                    .padding(.horizontal, 12)
            } else {
                Text("本机 Vision 美颜（非云端 AI 精修）")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.35))
                    .padding(.horizontal, 12)
            }
            editSlider("磨皮", value: binding(\.beautySmooth, 0...1), range: 0...1, bipolar: false)
                .padding(.horizontal, 12)
            editSlider("美白", value: binding(\.beautyWhiten, 0...1), range: 0...1, bipolar: false)
                .padding(.horizontal, 12)
            editSlider("瘦脸", value: binding(\.beautySlimFace, 0...1), range: 0...1, bipolar: false)
                .padding(.horizontal, 12)
            editSlider("大眼", value: binding(\.beautyBigEye, 0...1), range: 0...1, bipolar: false)
                .padding(.horizontal, 12)
        }
        .padding(.top, 8)
    }

    private var liquifyPanel: some View {
        VStack(spacing: 8) {
            HStack {
                ForEach([LiquifyMode.push, .shrink, .expand], id: \.self) { mode in
                    Button(modeTitle(mode)) { liquifyMode = mode }
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(liquifyMode == mode ? Color.white.opacity(0.2) : Color.white.opacity(0.06)))
                        .foregroundStyle(.white)
                }
                Spacer()
                Button("清除") {
                    pushUndo(); adjustments.liquifyStrokes = []
                }
                .font(.caption2)
                .foregroundStyle(.orange)
            }
            .padding(.horizontal, 12)
            Text("在预览上拖动笔刷")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.35))
            editSlider("半径", value: $brushRadius, range: 0.03...0.2, bipolar: false)
                .padding(.horizontal, 12)
            editSlider("强度", value: $brushStrength, range: 0.1...1, bipolar: false)
                .padding(.horizontal, 12)
        }
        .padding(.top, 8)
    }

    private var healPanel: some View {
        VStack(spacing: 8) {
            Text("点按预览中的污点进行修复")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.35))
            editSlider("半径", value: $brushRadius, range: 0.02...0.15, bipolar: false)
                .padding(.horizontal, 12)
            Button("清除修复") {
                pushUndo(); adjustments.healStrokes = []
            }
            .font(.caption)
            .foregroundStyle(.orange)
        }
        .padding(.top, 10)
    }

    private var presetPanel: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                presetChip("原图") {
                    pushUndo(); adjustments = .identity
                }
                ForEach(studio.presets) { preset in
                    presetChip(preset.name) {
                        pushUndo()
                        var next = preset.adjustments
                        next.rotationQuarterTurns = adjustments.rotationQuarterTurns
                        next.flipHorizontal = adjustments.flipHorizontal
                        next.straightenDegrees = adjustments.straightenDegrees
                        next.cropRect = adjustments.cropRect
                        next.liquifyStrokes = adjustments.liquifyStrokes
                        next.healStrokes = adjustments.healStrokes
                        adjustments = next
                    }
                    .contextMenu {
                        if !preset.isBuiltIn {
                            Button("删除预设", role: .destructive) { studio.deleteUserPreset(preset) }
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
        }
    }

    private var cropControls: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(CropAspectPreset.allCases) { aspect in
                        Button(aspect.title) {
                            cropAspect = aspect
                            draftCrop = centeredCrop(aspect: aspect.ratio)
                        }
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(cropAspect == aspect ? Color.white.opacity(0.2) : Color.white.opacity(0.06)))
                        .foregroundStyle(.white)
                    }
                }
                .padding(.horizontal, 12)
            }
            CropOverlay(crop: $draftCrop, aspect: cropAspect.ratio)
                .frame(height: isLandscape ? 180 : 200)
                .padding(.horizontal, 12)
            HStack {
                Button("取消") { isCropping = false }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                Button("应用") {
                    pushUndo()
                    adjustments.cropRect = CodableRect(draftCrop).clamped()
                    isCropping = false
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
        }
    }

    // MARK: Controls helpers

    private func editSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, bipolar: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.caption2.weight(.medium)).foregroundStyle(.white.opacity(0.7))
                Spacer()
                Text(bipolar ? String(format: "%+.2f", value.wrappedValue) : String(format: "%.2f", value.wrappedValue))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.4))
            }
            Slider(value: value, in: range, onEditingChanged: { editing in
                if !editing { sliderUndoPushed = false }
            })
            .tint(StudioTheme.accent)
        }
    }

    private func binding(_ keyPath: WritableKeyPath<PhotoEditAdjustments, Double>, _ range: ClosedRange<Double>) -> Binding<Double> {
        Binding(
            get: { adjustments[keyPath: keyPath] },
            set: { newValue in
                let clamped = min(max(newValue, range.lowerBound), range.upperBound)
                if abs(adjustments[keyPath: keyPath] - clamped) < 0.0001 { return }
                if !sliderUndoPushed { pushUndo(); sliderUndoPushed = true }
                adjustments[keyPath: keyPath] = clamped
            }
        )
    }

    private func hslBinding(_ keyPath: WritableKeyPath<PhotoEditAdjustments, [Double]>, index: Int) -> Binding<Double> {
        Binding(
            get: {
                let arr = adjustments[keyPath: keyPath]
                return index < arr.count ? arr[index] : 0
            },
            set: { newValue in
                if !sliderUndoPushed { pushUndo(); sliderUndoPushed = true }
                var arr = adjustments[keyPath: keyPath]
                while arr.count < 8 { arr.append(0) }
                arr[index] = min(max(newValue, -1), 1)
                adjustments[keyPath: keyPath] = arr
            }
        )
    }

    private func composeBtn(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.caption)
                Text(title).font(.system(size: 9))
            }
            .foregroundStyle(.white.opacity(0.9))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.07)))
        }
        .buttonStyle(.plain)
    }

    private func presetChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 16)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }

    private func modeTitle(_ mode: LiquifyMode) -> String {
        switch mode {
        case .push: return "推"
        case .shrink: return "缩"
        case .expand: return "胀"
        }
    }

    private func fitted(_ imageSize: CGSize, in container: CGSize) -> CGSize {
        let scale = min(container.width / max(imageSize.width, 1), container.height / max(imageSize.height, 1))
        return CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
    }

    // MARK: Logic

    private func loadCurrentPhoto() async {
        renderGeneration += 1
        isRendering = false
        pendingAdjustments = nil
        basePreview = nil
        previewImage = nil
        face = nil
        faceChecked = false
        let p = currentPhoto
        adjustments = studio.adjustments(for: p)
        undoStack.removeAll()
        redoStack.removeAll()

        let previewSize = previewMaxPixels
        let preview = await Task.detached(priority: .userInitiated) {
            p.loadImage(maxPixelSize: previewSize)
        }.value
        guard !Task.isCancelled, p.id == currentPhotoID else { return }
        guard let preview else {
            flash("无法打开图片")
            return
        }
        basePreview = preview
        if adjustments.isIdentity {
            previewImage = preview
        } else {
            schedulePreview(adjustments)
        }

        let detectedFace = await Task.detached(priority: .utility) {
            FaceDetector.primaryFace(in: preview)
        }.value
        guard !Task.isCancelled, p.id == currentPhotoID else { return }
        face = detectedFace
        faceChecked = true
        if adjustments.hasBeauty {
            schedulePreview(adjustments)
        }
    }

    private func schedulePreview(_ value: PhotoEditAdjustments) {
        guard let base = basePreview else { return }
        if value.isIdentity {
            renderGeneration += 1
            pendingAdjustments = nil
            isRendering = false
            previewImage = base
            return
        }
        pendingAdjustments = value
        guard !isRendering else { return }
        isRendering = true
        let generation = renderGeneration
        let target = pendingAdjustments ?? value
        pendingAdjustments = nil
        let faceObs = face
        let previewSize = previewMaxPixels
        Task.detached(priority: .userInitiated) {
            let rendered = PhotoEditEngine.render(
                image: base,
                adjustments: target,
                maxPixelSize: previewSize,
                faceObservation: target.hasBeauty ? faceObs : nil
            )
            await MainActor.run {
                guard renderGeneration == generation else { return }
                previewImage = rendered ?? base
                isRendering = false
                if let pending = pendingAdjustments {
                    pendingAdjustments = nil
                    schedulePreview(pending)
                }
            }
        }
    }

    private func pushUndo() {
        undoStack.append(adjustments)
        if undoStack.count > 50 { undoStack.removeFirst(undoStack.count - 50) }
        redoStack.removeAll()
    }

    private func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(adjustments)
        adjustments = previous
    }

    private func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(adjustments)
        adjustments = next
    }

    private func beginCrop() {
        draftCrop = adjustments.cropRect?.cgRect ?? CGRect(x: 0.08, y: 0.08, width: 0.84, height: 0.84)
        cropAspect = .free
        isCropping = true
    }

    private func centeredCrop(aspect: CGFloat?) -> CGRect {
        guard let aspect, aspect > 0 else {
            return CGRect(x: 0.08, y: 0.08, width: 0.84, height: 0.84)
        }
        if aspect >= 1 {
            let height = min(0.9, 0.9 / aspect)
            let width = height * aspect
            return CGRect(x: (1 - width) / 2, y: (1 - height) / 2, width: width, height: height)
        } else {
            let width = min(0.9, 0.9 * aspect)
            let height = width / aspect
            return CGRect(x: (1 - width) / 2, y: (1 - height) / 2, width: width, height: height)
        }
    }

    private func commitAndDismiss() {
        studio.saveAdjustments(adjustments, for: currentPhoto)
        dismiss()
    }

    private func saveCurrentAsPreset() {
        let name = presetName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        studio.saveUserPreset(name: name, adjustments: adjustments)
        flash("已保存预设「\(name)」")
    }

    private static func renderExportData(
        photo p: CapturedPhoto,
        adjustments adj: PhotoEditAdjustments,
        face faceObs: VNFaceObservation?,
        fallback: UIImage?
    ) async -> Data? {
        await Task.detached(priority: .userInitiated) { () -> Data? in
            let full: UIImage?
            if p.isRAW {
                full = fallback ?? p.loadImage(maxPixelSize: 6000)
            } else {
                full = p.loadImage(maxPixelSize: 6000) ?? fallback
            }
            guard let full else { return nil }
            return PhotoEditEngine.exportJPEG(image: full, adjustments: adj, faceObservation: faceObs)
        }.value
    }

    private func exportToAlbum() {
        guard !isExporting else { return }
        isExporting = true
        flash("正在导出…")
        let p = currentPhoto
        let adj = adjustments
        let faceObs = face
        let fallback = basePreview
        Task {
            guard let data = await Self.renderExportData(photo: p, adjustments: adj, face: faceObs, fallback: fallback) else {
                isExporting = false
                flash("导出失败")
                return
            }
            let message = await studio.saveEditedJPEGToAlbum(data: data, suggestedName: p.fileName)
            isExporting = false
            flash(message)
        }
    }

    private func exportAndShare() {
        guard !isExporting else { return }
        isExporting = true
        flash("正在导出…")
        let p = currentPhoto
        let adj = adjustments
        let faceObs = face
        let fallback = basePreview
        let stem = (p.fileName as NSString).deletingPathExtension
        Task {
            guard let data = await Self.renderExportData(photo: p, adjustments: adj, face: faceObs, fallback: fallback) else {
                isExporting = false
                flash("导出失败")
                return
            }
            let url = await Task.detached(priority: .userInitiated) { () -> URL? in
                let target = FileManager.default.temporaryDirectory.appendingPathComponent("\(stem)-edited.jpg")
                do {
                    try data.write(to: target, options: .atomic)
                    return target
                } catch {
                    return nil
                }
            }.value
            isExporting = false
            if let url {
                exportURL = url
                showExportShare = true
            } else {
                flash("分享文件写入失败")
            }
        }
    }

    private func flash(_ message: String) {
        withAnimation { toast = message }
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            withAnimation { if toast == message { toast = nil } }
        }
    }
}

private enum EditorTab: String, CaseIterable, Identifiable {
    case color, curve, hsl, compose, beauty, liquify, heal, preset
    var id: String { rawValue }
    var title: String {
        switch self {
        case .color: return "色彩"
        case .curve: return "曲线"
        case .hsl: return "HSL"
        case .compose: return "构图"
        case .beauty: return "美颜"
        case .liquify: return "液化"
        case .heal: return "修复"
        case .preset: return "预设"
        }
    }
    var icon: String {
        switch self {
        case .color: return "slider.horizontal.3"
        case .curve: return "point.topleft.down.to.point.bottomright.curvepath"
        case .hsl: return "paintpalette"
        case .compose: return "crop.rotate"
        case .beauty: return "face.smiling"
        case .liquify: return "hand.draw"
        case .heal: return "bandage"
        case .preset: return "square.stack.3d.up"
        }
    }
}

private enum ColorSub: String, CaseIterable, Identifiable {
    case basic, presence
    var id: String { rawValue }
    var title: String { self == .basic ? "影调" : "风格" }
}

private struct CurveEditor: View {
    @Binding var values: [Double]

    var body: some View {
        GeometryReader { geo in
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.04))
                Path { path in
                    let pts = points(in: geo.size)
                    guard let first = pts.first else { return }
                    path.move(to: first)
                    for p in pts.dropFirst() { path.addLine(to: p) }
                }
                .stroke(Color.white.opacity(0.85), lineWidth: 1.5)

                ForEach(0..<5, id: \.self) { i in
                    Circle()
                        .fill(Color.white)
                        .frame(width: 12, height: 12)
                        .position(points(in: geo.size)[i])
                        .gesture(
                            DragGesture()
                                .onChanged { value in
                                    var v = values
                                    while v.count < 5 { v.append(Double(v.count) * 0.25) }
                                    let y = 1 - value.location.y / max(geo.size.height, 1)
                                    v[i] = min(max(y, 0), 1)
                                    values = v
                                }
                        )
                }
            }
        }
    }

    private func points(in size: CGSize) -> [CGPoint] {
        let xs: [CGFloat] = [0, 0.25, 0.5, 0.75, 1]
        return (0..<5).map { i in
            let yv = i < values.count ? values[i] : Double(xs[i])
            return CGPoint(x: xs[i] * size.width, y: (1 - CGFloat(yv)) * size.height)
        }
    }
}

private struct CropOverlay: View {
    @Binding var crop: CGRect
    var aspect: CGFloat?
    @State private var dragStartCrop: CGRect?

    var body: some View {
        GeometryReader { geo in
            let rect = CGRect(
                x: crop.origin.x * geo.size.width,
                y: crop.origin.y * geo.size.height,
                width: crop.size.width * geo.size.width,
                height: crop.size.height * geo.size.height
            )
            ZStack {
                Color.black.opacity(0.45)
                Rectangle()
                    .fill(Color.clear)
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
                    .overlay(Rectangle().strokeBorder(Color.white, lineWidth: 1))
                    .position(x: rect.midX, y: rect.midY)
                    .gesture(
                        DragGesture()
                            .onChanged { value in
                                if dragStartCrop == nil { dragStartCrop = crop }
                                guard let start = dragStartCrop else { return }
                                var next = start
                                next.origin.x += value.translation.width / geo.size.width
                                next.origin.y += value.translation.height / geo.size.height
                                crop = clamp(next)
                            }
                            .onEnded { _ in dragStartCrop = nil }
                    )
            }
            .onChange(of: aspect) { _, newAspect in
                if let newAspect { crop = enforce(aspect: newAspect, crop: crop) }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func clamp(_ rect: CGRect) -> CGRect {
        var r = rect
        r.size.width = min(max(r.size.width, 0.08), 1)
        r.size.height = min(max(r.size.height, 0.08), 1)
        r.origin.x = min(max(r.origin.x, 0), 1 - r.size.width)
        r.origin.y = min(max(r.origin.y, 0), 1 - r.size.height)
        return r
    }

    private func enforce(aspect: CGFloat, crop: CGRect) -> CGRect {
        var r = crop
        let current = r.width / max(r.height, 0.0001)
        if current > aspect {
            let newWidth = r.height * aspect
            r.origin.x += (r.width - newWidth) / 2
            r.size.width = newWidth
        } else {
            let newHeight = r.width / aspect
            r.origin.y += (r.height - newHeight) / 2
            r.size.height = newHeight
        }
        return clamp(r)
    }
}

struct ActivityView: UIViewControllerRepresentable {
    let activityItems: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct NewPhotoEffectPolicyView: View {
    @EnvironmentObject private var studio: StudioController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(NewPhotoEffectPolicy.allCases) { policy in
                        Button {
                            studio.newPhotoEffectPolicy = policy
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(policy.title).foregroundStyle(.primary)
                                    Text(subtitle(policy)).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if studio.newPhotoEffectPolicy == policy {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.orange)
                                }
                            }
                        }
                    }
                } header: {
                    Text("新照片")
                } footer: {
                    Text("影响联机 / 本机拍摄 / 导入的新照片。RAW 修图作用在解码预览，导出 JPEG，ARW 原文件保留。美颜为人像本机近似，非像素蛋糕云端 AI。")
                }
                if studio.newPhotoEffectPolicy == .preset {
                    Section("选择预设") {
                        ForEach(studio.presets) { preset in
                            Button {
                                studio.newPhotoEffectPresetID = preset.id
                            } label: {
                                HStack {
                                    Text(preset.name)
                                    Spacer()
                                    if studio.newPhotoEffectPresetID == preset.id {
                                        Image(systemName: "checkmark").foregroundStyle(.orange)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("新照片效果")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func subtitle(_ policy: NewPhotoEffectPolicy) -> String {
        switch policy {
        case .none: return "保持原图"
        case .last: return "套用上一张修图参数"
        case .preset: return "套用指定预设"
        }
    }
}
