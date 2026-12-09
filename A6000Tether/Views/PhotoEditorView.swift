import SwiftUI
import Photos

struct PhotoEditorView: View {
    let photo: CapturedPhoto

    @EnvironmentObject private var controller: TetherController
    @Environment(\.dismiss) private var dismiss

    @State private var adjustments: PhotoEditAdjustments
    @State private var undoStack: [PhotoEditAdjustments] = []
    @State private var redoStack: [PhotoEditAdjustments] = []
    @State private var selectedTab: EditorTab = .color
    @State private var previewImage: UIImage?
    @State private var basePreview: UIImage?
    @State private var fullImage: UIImage?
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
    @State private var renderTask: Task<Void, Never>?
    @State private var sliderUndoPushed = false

    private let previewMaxPixels: CGFloat = 1600

    init(photo: CapturedPhoto) {
        self.photo = photo
        _adjustments = State(initialValue: PhotoEditStore.loadAdjustments(forFileName: photo.fileName))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: 0) {
                    previewArea
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if isCropping {
                        cropControls
                    } else {
                        tabBar
                        tabContent
                            .frame(height: selectedTab == .preset ? 150 : 168)
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .principal) {
                    Text("修图")
                        .font(.headline)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("完成") { commitAndDismiss() }
                        .fontWeight(.semibold)
                }
            }
            .safeAreaInset(edge: .top) {
                editorToolbar
            }
            .overlay(alignment: .bottom) {
                if let toast {
                    Text(toast)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.bottom, 12)
                }
            }
            .alert("保存为预设", isPresented: $showSavePreset) {
                TextField("预设名称", text: $presetName)
                Button("保存") { saveCurrentAsPreset() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("把当前色彩与构图参数存成可复用预设。")
            }
            .confirmationDialog("同步到本次其它照片？", isPresented: $showSyncConfirm, titleVisibility: .visible) {
                Button("同步效果") {
                    let count = controller.syncAdjustments(adjustments, from: photo)
                    flash("已同步到另外 \(count) 张照片")
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("会覆盖其它照片现有的本地修图参数，原图文件不会改动。")
            }
            .sheet(isPresented: $showExportShare) {
                if let exportURL {
                    ActivityView(activityItems: [exportURL])
                }
            }
            .onAppear(perform: loadBase)
            .onChange(of: adjustments) { _, newValue in
                schedulePreview(newValue)
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Top toolbar

    private var editorToolbar: some View {
        HStack(spacing: 14) {
            toolbarIcon("arrow.uturn.backward", enabled: !undoStack.isEmpty) { undo() }
            toolbarIcon("arrow.uturn.forward", enabled: !redoStack.isEmpty) { redo() }
            toolbarIcon("arrow.counterclockwise", enabled: !adjustments.isIdentity) {
                pushUndo()
                adjustments = .identity
                flash("已重置全部效果")
            }

            Spacer()

            Button {
                // 按住对比在下面；这里是切换对比
                isComparing.toggle()
            } label: {
                Image(systemName: isComparing ? "photo" : "rectangle.on.rectangle")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(isComparing ? Color.orange : .white.opacity(0.9))
                    .frame(width: 36, height: 36)
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in isComparing = true }
                    .onEnded { _ in isComparing = false }
            )

            Menu {
                Button("导出修图 JPEG 到相册") { exportToAlbum() }
                Button("分享修图 JPEG") { exportAndShare() }
                Button("同步到其它照片…") { showSyncConfirm = true }
                Button("存为预设…") {
                    presetName = "我的预设"
                    showSavePreset = true
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 36, height: 36)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(.black.opacity(0.35))
    }

    private func toolbarIcon(_ name: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.body.weight(.semibold))
                .foregroundStyle(enabled ? .white.opacity(0.9) : .white.opacity(0.25))
                .frame(width: 36, height: 36)
        }
        .disabled(!enabled)
    }

    // MARK: - Preview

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
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { _ in isComparing = true }
                                .onEnded { _ in isComparing = false }
                        )
                } else {
                    ProgressView().tint(.white)
                }

                if isComparing {
                    VStack {
                        Text("原图")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.55), in: Capsule())
                            .padding(10)
                        Spacer()
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .padding(.horizontal, 8)
    }

    // MARK: - Tabs

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(EditorTab.allCases) { tab in
                Button {
                    selectedTab = tab
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.icon)
                        Text(tab.title)
                            .font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(selectedTab == tab ? Color.white : Color.white.opacity(0.4))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
            }
        }
        .background(Color.white.opacity(0.05))
    }

    @ViewBuilder
    private var tabContent: some View {
        switch selectedTab {
        case .color:
            colorSliders
        case .compose:
            composePanel
        case .preset:
            presetPanel
        }
    }

    private var colorSliders: some View {
        ScrollView {
            VStack(spacing: 10) {
                editSlider("曝光", value: binding(\.exposure, range: -2...2), range: -2...2)
                editSlider("对比度", value: binding(\.contrast, range: -1...1), range: -1...1)
                editSlider("高光", value: binding(\.highlights, range: -1...1), range: -1...1)
                editSlider("阴影", value: binding(\.shadows, range: -1...1), range: -1...1)
                editSlider("饱和度", value: binding(\.saturation, range: -1...1), range: -1...1)
                editSlider("色温", value: binding(\.temperature, range: -1...1), range: -1...1)
                editSlider("色调", value: binding(\.tint, range: -1...1), range: -1...1)
                editSlider("锐度", value: binding(\.sharpness, range: 0...1), range: 0...1, bipolar: false)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    private var composePanel: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                composeButton("左转 90°", systemImage: "rotate.left") {
                    pushUndo()
                    var next = adjustments
                    next.rotateLeft()
                    adjustments = next
                }
                composeButton("右转 90°", systemImage: "rotate.right") {
                    pushUndo()
                    var next = adjustments
                    next.rotateRight()
                    adjustments = next
                }
                composeButton(adjustments.cropRect == nil ? "裁剪" : "改裁剪", systemImage: "crop") {
                    beginCrop()
                }
            }
            .padding(.horizontal, 16)

            if adjustments.cropRect != nil {
                Button("清除裁剪") {
                    pushUndo()
                    adjustments.cropRect = nil
                }
                .font(.footnote)
                .foregroundStyle(.orange)
            }

            Text("裁剪支持自由与 1:1 / 3:2 / 4:3 / 16:9")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.35))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, 12)
    }

    private var presetPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    presetChip(title: "原图", selected: adjustments.isIdentity && adjustments.cropRect == nil) {
                        pushUndo()
                        adjustments = .identity
                    }
                    ForEach(controller.presets) { preset in
                        presetChip(title: preset.name, selected: false) {
                            pushUndo()
                            var next = preset.adjustments
                            // 预设默认不带构图，保留当前旋转/裁剪
                            next.rotationQuarterTurns = adjustments.rotationQuarterTurns
                            next.cropRect = adjustments.cropRect
                            adjustments = next
                        }
                        .contextMenu {
                            if !preset.isBuiltIn {
                                Button("删除预设", role: .destructive) {
                                    controller.deleteUserPreset(preset)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
            }

            Text("长按可删除自定义预设。内置预设不含 AI 人像 / 液化 / 衣物。")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.35))
                .padding(.horizontal, 16)
        }
        .padding(.top, 10)
    }

    private var cropControls: some View {
        VStack(spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(CropAspectPreset.allCases) { aspect in
                        Button {
                            cropAspect = aspect
                            draftCrop = centeredCrop(aspect: aspect.ratio)
                        } label: {
                            Text(aspect.title)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(
                                    Capsule().fill(cropAspect == aspect ? Color.white.opacity(0.2) : Color.white.opacity(0.06))
                                )
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }

            CropOverlay(crop: $draftCrop, aspect: cropAspect.ratio)
                .frame(height: 220)
                .padding(.horizontal, 16)

            HStack(spacing: 12) {
                Button("取消裁剪") {
                    isCropping = false
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                Button("应用裁剪") {
                    pushUndo()
                    adjustments.cropRect = CodableRect(draftCrop).clamped()
                    isCropping = false
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
        .background(Color.black.opacity(0.9))
    }

    // MARK: - Helpers UI

    private func editSlider(
        _ title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        bipolar: Bool = true
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.75))
                Spacer()
                Text(displayValue(value.wrappedValue, bipolar: bipolar))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.45))
            }
            Slider(value: value, in: range, onEditingChanged: { editing in
                if !editing {
                    sliderUndoPushed = false
                }
            })
            .tint(.white.opacity(0.85))
        }
    }

    private func composeButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: systemImage)
                Text(title)
                    .font(.caption2.weight(.medium))
            }
            .foregroundStyle(.white.opacity(0.9))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.08))
            )
        }
        .buttonStyle(.plain)
    }

    private func presetChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 18)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(selected ? Color.white.opacity(0.22) : Color.white.opacity(0.08))
                )
        }
        .buttonStyle(.plain)
    }

    private func binding(_ keyPath: WritableKeyPath<PhotoEditAdjustments, Double>, range: ClosedRange<Double>) -> Binding<Double> {
        Binding(
            get: { adjustments[keyPath: keyPath] },
            set: { newValue in
                let clamped = min(max(newValue, range.lowerBound), range.upperBound)
                if abs(adjustments[keyPath: keyPath] - clamped) < 0.0001 { return }
                if !sliderUndoPushed {
                    pushUndo()
                    sliderUndoPushed = true
                }
                adjustments[keyPath: keyPath] = clamped
            }
        )
    }

    private func displayValue(_ value: Double, bipolar: Bool) -> String {
        if bipolar {
            return String(format: "%+.2f", value)
        }
        return String(format: "%.2f", value)
    }

    private func fitted(_ imageSize: CGSize, in container: CGSize) -> CGSize {
        let iw = max(imageSize.width, 1)
        let ih = max(imageSize.height, 1)
        let scale = min(container.width / iw, container.height / ih)
        return CGSize(width: iw * scale, height: ih * scale)
    }

    // MARK: - Logic

    private func loadBase() {
        guard let image = photo.loadImage() else {
            flash("无法打开原图")
            return
        }
        fullImage = image
        // 降采样底图做预览
        let longest = max(image.size.width, image.size.height)
        if longest > previewMaxPixels {
            let scale = previewMaxPixels / longest
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let renderer = UIGraphicsImageRenderer(size: size)
            basePreview = renderer.image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
        } else {
            basePreview = image
        }
        schedulePreview(adjustments)
    }

    private func schedulePreview(_ value: PhotoEditAdjustments) {
        renderTask?.cancel()
        renderTask = Task.detached(priority: .userInitiated) {
            guard let base = await MainActor.run(body: { basePreview }) else { return }
            let rendered = PhotoEditEngine.render(image: base, adjustments: value, maxPixelSize: nil)
            await MainActor.run {
                guard !Task.isCancelled else { return }
                previewImage = rendered ?? base
            }
        }
    }

    private func pushUndo() {
        undoStack.append(adjustments)
        if undoStack.count > 40 {
            undoStack.removeFirst(undoStack.count - 40)
        }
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
        if let existing = adjustments.cropRect?.cgRect {
            draftCrop = existing
            cropAspect = .free
        } else {
            cropAspect = .free
            draftCrop = CGRect(x: 0.08, y: 0.08, width: 0.84, height: 0.84)
        }
        isCropping = true
    }

    private func centeredCrop(aspect: CGFloat?) -> CGRect {
        guard let aspect, aspect > 0 else {
            return CGRect(x: 0.08, y: 0.08, width: 0.84, height: 0.84)
        }
        // 在归一化 1×1 画布中居中放入目标比例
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
        controller.saveAdjustments(adjustments, for: photo)
        dismiss()
    }

    private func saveCurrentAsPreset() {
        let name = presetName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        // 预设只存色彩，构图按张处理更稳妥；仍允许把色彩参数存进去
        var colorOnly = adjustments
        colorOnly.rotationQuarterTurns = 0
        colorOnly.cropRect = nil
        controller.saveUserPreset(name: name, adjustments: colorOnly)
        flash("已保存预设「\(name)」")
    }

    private func exportToAlbum() {
        guard let full = fullImage,
              let data = PhotoEditEngine.exportJPEG(image: full, adjustments: adjustments) else {
            flash("导出失败")
            return
        }
        Task {
            let message = await controller.saveEditedJPEGToAlbum(data: data, suggestedName: photo.fileName)
            flash(message)
        }
    }

    private func exportAndShare() {
        guard let full = fullImage,
              let data = PhotoEditEngine.exportJPEG(image: full, adjustments: adjustments) else {
            flash("导出失败")
            return
        }
        let stem = (photo.fileName as NSString).deletingPathExtension
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(stem)-edited.jpg")
        do {
            try data.write(to: url, options: .atomic)
            exportURL = url
            showExportShare = true
        } catch {
            flash("分享文件写入失败")
        }
    }

    private func flash(_ message: String) {
        withAnimation { toast = message }
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            withAnimation {
                if toast == message { toast = nil }
            }
        }
    }
}

private enum EditorTab: String, CaseIterable, Identifiable {
    case color
    case compose
    case preset

    var id: String { rawValue }

    var title: String {
        switch self {
        case .color: return "色彩"
        case .compose: return "构图"
        case .preset: return "预设"
        }
    }

    var icon: String {
        switch self {
        case .color: return "slider.horizontal.3"
        case .compose: return "crop.rotate"
        case .preset: return "square.stack.3d.up"
        }
    }
}

/// 简易归一化裁剪框：拖动四角与中心。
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
                Color.white.opacity(0.06)
                    .overlay(
                        Rectangle()
                            .fill(Color.black.opacity(0.45))
                            .mask(
                                ZStack {
                                    Rectangle().fill(Color.white)
                                    Rectangle()
                                        .frame(width: rect.width, height: rect.height)
                                        .position(x: rect.midX, y: rect.midY)
                                        .blendMode(.destinationOut)
                                }
                                .compositingGroup()
                            )
                    )

                RoundedRectangle(cornerRadius: 2)
                    .strokeBorder(Color.white, lineWidth: 1.5)
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
                    .gesture(
                        DragGesture()
                            .onChanged { value in
                                if dragStartCrop == nil { dragStartCrop = crop }
                                guard let start = dragStartCrop else { return }
                                move(by: value.translation, in: geo.size, startNormalized: start)
                            }
                            .onEnded { _ in dragStartCrop = nil }
                    )

                ForEach(CropHandle.allCases) { handle in
                    Circle()
                        .fill(Color.white)
                        .frame(width: 16, height: 16)
                        .position(handle.position(in: rect))
                        .gesture(
                            DragGesture()
                                .onChanged { value in
                                    if dragStartCrop == nil { dragStartCrop = crop }
                                    guard let start = dragStartCrop else { return }
                                    resize(handle: handle, translation: value.translation, in: geo.size, startNormalized: start)
                                }
                                .onEnded { _ in dragStartCrop = nil }
                        )
                }
            }
            .onAppear {
                if let aspect {
                    crop = enforce(aspect: aspect, crop: crop)
                }
            }
            .onChange(of: aspect) { _, newAspect in
                if let newAspect {
                    crop = enforce(aspect: newAspect, crop: crop)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func move(by translation: CGSize, in size: CGSize, startNormalized: CGRect) {
        var next = startNormalized
        next.origin.x += translation.width / size.width
        next.origin.y += translation.height / size.height
        if let aspect {
            next = enforce(aspect: aspect, crop: next)
        }
        crop = clamp(next)
    }

    private func resize(handle: CropHandle, translation: CGSize, in size: CGSize, startNormalized: CGRect) {
        let start = CGRect(
            x: startNormalized.origin.x * size.width,
            y: startNormalized.origin.y * size.height,
            width: startNormalized.size.width * size.width,
            height: startNormalized.size.height * size.height
        )
        var r = start
        let dx = translation.width
        let dy = translation.height
        switch handle {
        case .topLeft:
            r.origin.x += dx
            r.origin.y += dy
            r.size.width -= dx
            r.size.height -= dy
        case .topRight:
            r.origin.y += dy
            r.size.width += dx
            r.size.height -= dy
        case .bottomLeft:
            r.origin.x += dx
            r.size.width -= dx
            r.size.height += dy
        case .bottomRight:
            r.size.width += dx
            r.size.height += dy
        }
        var normalized = CGRect(
            x: r.origin.x / size.width,
            y: r.origin.y / size.height,
            width: r.size.width / size.width,
            height: r.size.height / size.height
        )
        if let aspect {
            normalized = enforce(aspect: aspect, crop: normalized)
        }
        crop = clamp(normalized)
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

private enum CropHandle: CaseIterable, Identifiable {
    case topLeft, topRight, bottomLeft, bottomRight
    var id: String { String(describing: self) }

    func position(in rect: CGRect) -> CGPoint {
        switch self {
        case .topLeft: return CGPoint(x: rect.minX, y: rect.minY)
        case .topRight: return CGPoint(x: rect.maxX, y: rect.minY)
        case .bottomLeft: return CGPoint(x: rect.minX, y: rect.maxY)
        case .bottomRight: return CGPoint(x: rect.maxX, y: rect.maxY)
        }
    }
}

private struct ActivityView: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
