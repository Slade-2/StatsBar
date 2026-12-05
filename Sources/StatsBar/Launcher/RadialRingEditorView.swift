import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Liquid Glass ring preview + side-by-side inspector for the launcher's pinned items.
/// Uses the same slice math and icon resolution as the live floating ring so the
/// preview matches what the hotkey shows.
struct RadialRingEditorView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var store: SettingsStore
    let onRequestAddApplication: () -> Void
    let onRequestAddWeb: () -> Void

    @State private var selectedItemID: UUID?
    @State private var hoveredItemID: UUID?
    @State private var draggingItemID: UUID?
    @State private var urlDrafts: [UUID: String] = [:]
    @State private var urlErrors: Set<UUID> = []
    @State private var iconRevisions: [UUID: Int] = [:]
    @State private var faviconFailures: Set<UUID> = []
    @State private var customIconErrors: [UUID: String] = [:]
    @State private var isShowingAddMenu = false
    @State private var knownItemIDs: Set<UUID> = []
    @FocusState private var focusedURLItemID: UUID?

    private let previewSize: CGFloat = 356
    private let innerRadius: CGFloat = 72
    private let outerRadius: CGFloat = 160

    init(
        store: SettingsStore,
        onRequestAddApplication: @escaping () -> Void,
        onRequestAddWeb: @escaping () -> Void
    ) {
        self.store = store
        self.onRequestAddApplication = onRequestAddApplication
        self.onRequestAddWeb = onRequestAddWeb
    }

    private var items: [PinnedLaunchItem] {
        Array(
            store.settings.radialLauncher.pinnedItems
                .prefix(RadialLauncherSettings.maxItemCount)
        )
    }

    private var selectedItem: PinnedLaunchItem? {
        guard let selectedItemID else { return nil }
        return items.first { $0.id == selectedItemID }
    }

    var body: some View {
        GlassSection(
            "固定条目",
            footer: "在圆环中按住图标拖动可插入式重排；点选任意扇区或右侧列表可编辑名称、网址与图标。",
            padding: 16
        ) {
            HStack(spacing: 8) {
                Text("\(items.count) / \(RadialLauncherSettings.maxItemCount)")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .recessedGlassWell(cornerRadius: GlassRadius.pill)

                Button {
                    isShowingAddMenu = true
                } label: {
                    Label("添加", systemImage: "plus")
                }
                .controlSize(.small)
                .glassActionButton(prominent: true)
                .disabled(items.count >= RadialLauncherSettings.maxItemCount)
                .help(
                    items.count >= RadialLauncherSettings.maxItemCount
                        ? "固定条目已满（最多 \(RadialLauncherSettings.maxItemCount) 项）"
                        : "添加应用或网页"
                )
                .popover(isPresented: $isShowingAddMenu, arrowEdge: .bottom) {
                    addMenuContent
                }
            }
        } content: {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 20) {
                    ringStage
                        .frame(width: previewSize + 24)
                    inspectorColumn
                        .frame(minWidth: 280, maxWidth: .infinity, alignment: .topLeading)
                }

                VStack(alignment: .leading, spacing: 18) {
                    ringStage
                        .frame(maxWidth: .infinity, alignment: .center)
                    inspectorColumn
                }
            }
        }
        .task {
            knownItemIDs = Set(items.map(\.id))
            await fetchMissingFavicons()
        }
        .onChange(of: items) { _, newItems in
            let ids = Set(newItems.map(\.id))
            let hasNewItems = !ids.subtracting(knownItemIDs).isEmpty
            knownItemIDs = ids
            if hasNewItems {
                Task {
                    await fetchMissingFavicons()
                }
            }
        }
        .onChange(of: store.settings.radialLauncher.pinnedItems) { _, newItems in
            if let selectedItemID,
               !newItems.contains(where: { $0.id == selectedItemID }) {
                self.selectedItemID = nil
                self.hoveredItemID = nil
                self.draggingItemID = nil
            }
        }
        .onChange(of: focusedURLItemID) { previous, _ in
            if let previous, let item = items.first(where: { $0.id == previous }) {
                commitURL(for: item)
            }
        }
    }

    /// Ambient wallpaper preview backdrop behind the Liquid Glass ring so the
    /// translucent refraction and center lens are clearly visible while editing.
    private var ringStage: some View {
        ZStack {
            RoundedRectangle(cornerRadius: GlassRadius.card, style: .continuous)
                .fill(
                    colorScheme == .dark
                        ? Color(white: 0.08)
                        : Color(red: 232 / 255, green: 236 / 255, blue: 245 / 255)
                )
                .overlay {
                    RadialGradient(
                        colors: [
                            GlassPalette.gpuAccent(for: colorScheme)
                                .opacity(colorScheme == .dark ? 0.28 : 0.18),
                            Color.clear
                        ],
                        center: .topLeading,
                        startRadius: 20,
                        endRadius: 240
                    )
                }
                .overlay {
                    RadialGradient(
                        colors: [
                            GlassPalette.cpuAccent(for: colorScheme)
                                .opacity(colorScheme == .dark ? 0.24 : 0.16),
                            Color.clear
                        ],
                        center: .bottomTrailing,
                        startRadius: 20,
                        endRadius: 240
                    )
                }
                .clipShape(RoundedRectangle(cornerRadius: GlassRadius.card, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: GlassRadius.card, style: .continuous)
                        .strokeBorder(GlassPalette.recessedWellStroke(for: colorScheme), lineWidth: 0.5)
                }

            ringPreview
        }
        .frame(height: previewSize + 16)
    }

    private var ringPreview: some View {
        ZStack {
            // Put slices, icons, and center lens INSIDE the view receiving
            // `.liquidGlassChrome` so Liquid Glass always renders strictly behind them.
            ZStack {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    sliceView(for: item, index: index, total: items.count)
                }

                if items.isEmpty {
                    emptyRing
                }

                centerPreview
                    .frame(width: innerRadius * 2, height: innerRadius * 2)

                Circle()
                    .strokeBorder(
                        GlassPalette.specularRimGradient(for: colorScheme),
                        lineWidth: 1
                    )
                    .allowsHitTesting(false)
            }
            .frame(width: outerRadius * 2, height: outerRadius * 2)
            .liquidGlassChrome(
                in: Circle(),
                style: .regular,
                shadowRadius: 18
            )
        }
        .frame(width: previewSize, height: previewSize)
        .contentShape(Rectangle())
        .onContinuousHover(coordinateSpace: .local) { phase in
            switch phase {
            case .active(let location):
                updateHover(at: location)
            case .ended:
                hoveredItemID = nil
            }
        }
        .simultaneousGesture(dragGesture)
    }

    private func sliceView(
        for item: PinnedLaunchItem,
        index: Int,
        total: Int
    ) -> some View {
        let math = RadialLauncherMath.getSliceMath(index: index, total: total)
        let isHovered = hoveredItemID == item.id
        let isSelected = selectedItemID == item.id
        let accent = GlassPalette.cpuAccent(for: colorScheme)
        let sliceShape = PieSliceShape(
            startDegrees: math.start,
            endDegrees: math.end,
            innerRadius: innerRadius,
            outerRadius: outerRadius
        )

        return ZStack {
            sliceShape
                .fill(
                    isHovered
                        ? accent.opacity(colorScheme == .dark ? 0.30 : 0.20)
                        : (isSelected ? accent.opacity(colorScheme == .dark ? 0.16 : 0.12) : Color.clear)
                )
                .overlay {
                    sliceShape
                        .stroke(
                            isHovered
                                ? accent.opacity(0.85)
                                : (isSelected ? accent.opacity(0.65) : Color.clear),
                            lineWidth: isHovered ? 1.5 : 1.0
                        )
                }
                .animation(.easeOut(duration: 0.12), value: isHovered)
                .animation(.easeOut(duration: 0.15), value: isSelected)

            let radians = math.mid * .pi / 180
            let midRadius = (innerRadius + outerRadius) / 2
            let iconSize: CGFloat = isHovered ? 44 : 38
            LauncherIconView(
                image: icon(for: item),
                size: iconSize,
                cornerRadius: iconCornerRadius(for: item, size: iconSize)
            )
            .id(iconRevisions[item.id, default: 0])
            .shadow(color: .black.opacity(isHovered ? 0.38 : 0.25), radius: isHovered ? 5 : 2, y: 1)
            .offset(
                x: cos(radians) * midRadius,
                y: sin(radians) * midRadius
            )
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: isHovered)
            .allowsHitTesting(false)
        }
        .contentShape(sliceShape)
        .onTapGesture {
            selectedItemID = item.id
        }
        .onDragStart {
            draggingItemID = item.id
        }
    }

    private var emptyRing: some View {
        Circle()
            .stroke(
                Color.secondary.opacity(0.55),
                style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])
            )
            .frame(width: outerRadius * 2 - 12, height: outerRadius * 2 - 12)
    }

    private var addMenuContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                isShowingAddMenu = false
                DispatchQueue.main.async {
                    onRequestAddApplication()
                }
            } label: {
                Label("添加应用…", systemImage: "app.badge")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
            }
            Button {
                isShowingAddMenu = false
                DispatchQueue.main.async {
                    onRequestAddWeb()
                }
            } label: {
                Label("添加网页…", systemImage: "globe")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .padding(6)
        .frame(width: 148)
    }

    @ViewBuilder
    private var centerPreview: some View {
        Circle()
            .fill(
                colorScheme == .dark
                    ? Color.black.opacity(0.32)
                    : Color.white.opacity(0.52)
            )
            .overlay {
                Circle()
                    .strokeBorder(
                        GlassPalette.specularRimGradient(for: colorScheme),
                        lineWidth: 1
                    )
            }
            .shadow(
                color: .black.opacity(colorScheme == .dark ? 0.26 : 0.08),
                radius: 8,
                y: 2
            )
            .overlay {
                if let item = centerItem {
                    VStack(spacing: 5) {
                        LauncherIconView(
                            image: icon(for: item),
                            size: 38,
                            cornerRadius: iconCornerRadius(for: item, size: 38)
                        )
                        .id(iconRevisions[item.id, default: 0])
                        Text(item.name)
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                            .frame(width: innerRadius * 1.55)
                    }
                } else if items.isEmpty {
                    Text("点右上「+ 添加」\n新建条目")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(width: innerRadius * 1.55)
                } else {
                    VStack(spacing: 3) {
                        Image(systemName: "hand.tap")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text("选择条目")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
            }
    }

    private var inspectorColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            editArea
            if !items.isEmpty {
                quickSelectList
            }
        }
    }

    private var quickSelectList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("条目顺序（12 点顺时针）")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 116, maximum: 180), spacing: 8)],
                alignment: .leading,
                spacing: 8
            ) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    let isSelected = selectedItemID == item.id
                    Button {
                        selectedItemID = item.id
                    } label: {
                        HStack(spacing: 7) {
                            Text("\(index + 1)")
                                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 14)
                            LauncherIconView(
                                image: icon(for: item),
                                size: 18,
                                cornerRadius: iconCornerRadius(for: item, size: 18)
                            )
                            .id(iconRevisions[item.id, default: 0])
                            Text(item.name)
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(
                            isSelected
                                ? Color.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.14)
                                : GlassPalette.recessedWellFill(for: colorScheme),
                            in: RoundedRectangle(cornerRadius: GlassRadius.pill, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: GlassRadius.pill, style: .continuous)
                                .strokeBorder(
                                    isSelected
                                        ? Color.accentColor.opacity(0.65)
                                        : GlassPalette.recessedWellStroke(for: colorScheme),
                                    lineWidth: isSelected ? 1 : 0.5
                                )
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var centerItem: PinnedLaunchItem? {
        if let hoveredItemID {
            return items.first { $0.id == hoveredItemID }
        }
        return selectedItem
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .local)
            .onChanged { value in
                guard let draggingItemID,
                      items.count > 1,
                      let target = targetIndex(for: value.location),
                      let from = items.firstIndex(where: { $0.id == draggingItemID }),
                      from != target else {
                    return
                }
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                    store.update { settings in
                        guard settings.radialLauncher.pinnedItems.indices.contains(from) else {
                            return
                        }
                        let item = settings.radialLauncher.pinnedItems.remove(at: from)
                        let destination = min(
                            max(target, 0),
                            settings.radialLauncher.pinnedItems.count
                        )
                        settings.radialLauncher.pinnedItems.insert(item, at: destination)
                    }
                }
                hoveredItemID = draggingItemID
            }
            .onEnded { _ in
                if let draggingItemID {
                    selectedItemID = draggingItemID
                    hoveredItemID = nil
                }
                draggingItemID = nil
            }
    }

    private func targetIndex(for point: CGPoint) -> Int? {
        RadialLauncherMath.activeIndex(
            for: point,
            in: CGSize(width: previewSize, height: previewSize),
            innerRadius: innerRadius,
            outerRadius: outerRadius,
            total: items.count
        )
    }

    @ViewBuilder
    private var editArea: some View {
        if let item = selectedItem {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    LauncherIconView(
                        image: icon(for: item),
                        size: 32,
                        cornerRadius: iconCornerRadius(for: item, size: 32)
                    )
                    .id(iconRevisions[item.id, default: 0])

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name.isEmpty ? "未命名条目" : item.name)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        Text(isWebItem(item) ? "网页快捷方式" : "应用程序")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button(role: .destructive) {
                        remove(item)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.red)
                    .help("删除此条目")
                }

                GlassSectionDivider()

                VStack(alignment: .leading, spacing: 4) {
                    Text("显示名称")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("名称", text: nameBinding(for: item))
                        .textFieldStyle(.roundedBorder)
                }

                if case .web = item.kind {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("网页地址")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        TextField("网址", text: urlBinding(for: item))
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                            .focused($focusedURLItemID, equals: item.id)
                            .onSubmit {
                                commitURL(for: item)
                            }
                    }

                    HStack(spacing: 8) {
                        Button("自定图标…") {
                            chooseCustomIcon(for: item)
                        }
                        .controlSize(.small)
                        .glassActionButton()

                        Button("恢复自动") {
                            restoreAutomaticIcon(for: item)
                        }
                        .controlSize(.small)
                        .glassActionButton()
                        .disabled(item.customIconName == nil)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("应用路径")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text(applicationPath(for: item))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .recessedGlassWell(cornerRadius: GlassRadius.pill)
                    }
                }

                if let error = customIconErrors[item.id] {
                    Text(error)
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                } else if urlErrors.contains(item.id) {
                    Text("请输入有效的网址")
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                } else if item.customIconName == nil, faviconFailures.contains(item.id) {
                    Text("未自动获取到站点图标，可点击「自定图标…」手动指定")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .recessedGlassWell(cornerRadius: GlassRadius.control)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Label("条目属性", systemImage: "slider.horizontal.below.square.and.square.filled")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(items.isEmpty ? "尚未添加条目。点击右上角「+ 添加」加入常用应用或网页。" : "点击左侧圆环扇区或下方列表，即可编辑条目名称、网址与图标。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .recessedGlassWell(cornerRadius: GlassRadius.control)
        }
    }

    private func isWebItem(_ item: PinnedLaunchItem) -> Bool {
        if case .web = item.kind { return true }
        return false
    }

    private func updateHover(at point: CGPoint) {
        guard !items.isEmpty else {
            hoveredItemID = nil
            return
        }
        guard let index = RadialLauncherMath.activeIndex(
            for: point,
            in: CGSize(width: previewSize, height: previewSize),
            innerRadius: innerRadius,
            outerRadius: outerRadius,
            total: items.count
        ), items.indices.contains(index) else {
            hoveredItemID = nil
            return
        }
        hoveredItemID = items[index].id
    }

    private func icon(for item: PinnedLaunchItem) -> NSImage {
        switch item.kind {
        case .app(let bookmark):
            if let url = RadialLauncherStore.resolveApplicationURL(from: bookmark) {
                return NSWorkspace.shared.icon(forFile: url.path)
            }
            return NSImage(
                systemSymbolName: "questionmark.circle",
                accessibilityDescription: nil
            ) ?? NSImage(size: NSSize(width: 32, height: 32))
        case .web:
            return LauncherIconStore.webIcon(for: item)
                ?? LauncherIconStore.defaultWebIcon()
        }
    }

    private func iconCornerRadius(for item: PinnedLaunchItem, size: CGFloat) -> CGFloat {
        if case .web = item.kind {
            return LauncherIconView.webCornerRadius(for: size)
        }
        return 0
    }

    private func applicationPath(for item: PinnedLaunchItem) -> String {
        guard case .app(let bookmark) = item.kind else { return "" }
        return RadialLauncherStore.resolveApplicationURL(from: bookmark)?.path
            ?? "找不到应用"
    }

    private func nameBinding(for item: PinnedLaunchItem) -> Binding<String> {
        Binding(
            get: {
                items.first { $0.id == item.id }?.name ?? ""
            },
            set: { newValue in
                store.update { settings in
                    guard let index = settings.radialLauncher.pinnedItems
                        .firstIndex(where: { $0.id == item.id }) else {
                        return
                    }
                    settings.radialLauncher.pinnedItems[index].name = newValue
                }
            }
        )
    }

    private func urlBinding(for item: PinnedLaunchItem) -> Binding<String> {
        Binding(
            get: {
                if let draft = urlDrafts[item.id] {
                    return draft
                }
                if case .web(let url) = item.kind {
                    return url.absoluteString
                }
                return ""
            },
            set: { newValue in
                urlDrafts[item.id] = newValue
                urlErrors.remove(item.id)
            }
        )
    }

    private func commitURL(for item: PinnedLaunchItem) {
        guard let draft = urlDrafts[item.id] else { return }
        guard let current = items.first(where: { $0.id == item.id }),
              case .web(let currentURL) = current.kind else {
            urlDrafts.removeValue(forKey: item.id)
            urlErrors.remove(item.id)
            return
        }
        guard let newURL = Self.normalizedWebURL(from: draft) else {
            urlErrors.insert(item.id)
            return
        }

        urlDrafts.removeValue(forKey: item.id)
        urlErrors.remove(item.id)
        guard newURL != currentURL else { return }

        store.update { settings in
            guard let index = settings.radialLauncher.pinnedItems
                .firstIndex(where: { $0.id == item.id }) else {
                return
            }
            settings.radialLauncher.pinnedItems[index].kind = .web(url: newURL)
        }
        faviconFailures.remove(item.id)
        iconRevisions[item.id, default: 0] += 1
        fetchFavicon(for: item.id, url: newURL)
    }

    private func remove(_ item: PinnedLaunchItem) {
        LauncherIconStore.removeCustomIcon(for: item.id)
        store.update { settings in
            settings.radialLauncher.pinnedItems.removeAll { $0.id == item.id }
        }
        urlDrafts.removeValue(forKey: item.id)
        urlErrors.remove(item.id)
        iconRevisions.removeValue(forKey: item.id)
        faviconFailures.remove(item.id)
        customIconErrors.removeValue(forKey: item.id)
        if selectedItemID == item.id {
            selectedItemID = nil
        }
        if hoveredItemID == item.id {
            hoveredItemID = nil
        }
    }

    private func chooseCustomIcon(for item: PinnedLaunchItem) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        panel.prompt = "选择"
        panel.message = "选择自定义图标"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let iconName = try LauncherIconStore.saveCustomIcon(from: url, for: item.id)
            store.update { settings in
                guard let index = settings.radialLauncher.pinnedItems
                    .firstIndex(where: { $0.id == item.id }) else {
                    return
                }
                settings.radialLauncher.pinnedItems[index].customIconName = iconName
            }
            faviconFailures.remove(item.id)
            customIconErrors.removeValue(forKey: item.id)
            iconRevisions[item.id, default: 0] += 1
        } catch {
            customIconErrors[item.id] = "无法读取所选图片"
        }
    }

    private func restoreAutomaticIcon(for item: PinnedLaunchItem) {
        LauncherIconStore.removeCustomIcon(for: item.id)
        store.update { settings in
            guard let index = settings.radialLauncher.pinnedItems
                .firstIndex(where: { $0.id == item.id }) else {
                return
            }
            settings.radialLauncher.pinnedItems[index].customIconName = nil
        }
        customIconErrors.removeValue(forKey: item.id)
        iconRevisions[item.id, default: 0] += 1
        guard case .web(let url) = item.kind else { return }
        fetchFavicon(for: item.id, url: url)
    }

    private func fetchFavicon(for id: UUID, url: URL) {
        Task { @MainActor in
            let success = await FaviconService.shared.fetchIfNeeded(for: url)
            guard items.contains(where: { $0.id == id }) else { return }
            if success {
                faviconFailures.remove(id)
                iconRevisions[id, default: 0] += 1
            } else if items.first(where: { $0.id == id })?.customIconName == nil {
                faviconFailures.insert(id)
            }
        }
    }

    private func fetchMissingFavicons() async {
        let targets: [(UUID, URL, String?)] = items.compactMap { item in
            guard case .web(let url) = item.kind else { return nil }
            return (item.id, url, item.customIconName)
        }

        await withTaskGroup(of: (UUID, Bool).self) { group in
            for (id, url, _) in targets {
                group.addTask {
                    let success = await FaviconService.shared.fetchIfNeeded(for: url)
                    return (id, success)
                }
            }

            for await (id, success) in group {
                guard !Task.isCancelled else { continue }
                if success {
                    faviconFailures.remove(id)
                    iconRevisions[id, default: 0] += 1
                } else if items.first(where: { $0.id == id })?.customIconName == nil {
                    faviconFailures.insert(id)
                }
            }
        }
    }

    private static func normalizedWebURL(from input: String) -> URL? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let candidate = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: candidate),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            return nil
        }
        return url
    }
}

private extension View {
    /// Reports the first movement of a drag so the ring can start reordering
    /// before the pointer leaves the source slice.
    func onDragStart(perform action: @escaping () -> Void) -> some View {
        simultaneousGesture(
            DragGesture(minimumDistance: 4)
                .onChanged { _ in action() }
        )
    }
}
