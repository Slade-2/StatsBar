import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Ring preview + editor for the launcher's pinned items. Uses the same slice
/// math and icon resolution as the real ring so the preview matches what the
/// hotkey shows.
struct RadialRingEditorView: View {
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

    private let previewSize: CGFloat = 380
    private let innerRadius: CGFloat = 80
    private let outerRadius: CGFloat = 175
    private let cardCornerRadius: CGFloat = 10
    private let cardPadding: CGFloat = 12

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

    /// Items and the trailing "+" slot share the circle, so every slice angle
    /// is computed against the slot count to match the real launcher layout.
    private var slotTotal: Int {
        min(items.count + 1, RadialLauncherSettings.maxItemCount)
    }

    private var showsAddSlice: Bool {
        items.count < RadialLauncherSettings.maxItemCount
    }

    private var selectedItem: PinnedLaunchItem? {
        guard let selectedItemID else { return nil }
        return items.first { $0.id == selectedItemID }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            ringPreview
            editArea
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

    private var header: some View {
        HStack {
            Text("固定条目")
                .font(.system(size: 13, weight: .semibold))
            Spacer()
            Text("\(items.count)/\(RadialLauncherSettings.maxItemCount)")
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private var ringPreview: some View {
        ZStack {
            Circle()
                .fill(Color(white: 0.1, opacity: 0.95))
                .frame(width: outerRadius * 2, height: outerRadius * 2)
                .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                sliceView(for: item, index: index, total: slotTotal)
            }
            if items.isEmpty {
                emptyRing
            } else if showsAddSlice {
                addSlice
            }
            centerPreview
                .frame(width: innerRadius * 2, height: innerRadius * 2)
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
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private func sliceView(
        for item: PinnedLaunchItem,
        index: Int,
        total: Int
    ) -> some View {
        let math = RadialLauncherMath.getSliceMath(index: index, total: total)
        let isHovered = hoveredItemID == item.id
        let isSelected = selectedItemID == item.id

        return ZStack {
            PieSliceShape(
                startDegrees: math.start,
                endDegrees: math.end,
                innerRadius: innerRadius,
                outerRadius: outerRadius
            )
            .fill(isHovered ? Color.blue.opacity(0.3) : Color.clear)
            .overlay(
                PieSliceShape(
                    startDegrees: math.start,
                    endDegrees: math.end,
                    innerRadius: innerRadius,
                    outerRadius: outerRadius
                )
                .stroke(
                    isHovered
                        ? Color.blue.opacity(0.8)
                        : (isSelected ? Color.accentColor.opacity(0.9) : Color.clear),
                    lineWidth: 1.5
                )
            )
            .animation(.easeOut(duration: 0.1), value: isHovered)
            .animation(.easeOut(duration: 0.15), value: isSelected)

            let radians = math.mid * .pi / 180
            let midRadius = (innerRadius + outerRadius) / 2
            LauncherIconView(
                image: icon(for: item),
                size: 42,
                cornerRadius: iconCornerRadius(for: item, size: 42)
            )
            .id(iconRevisions[item.id, default: 0])
            .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
            .position(
                x: previewSize / 2 + cos(radians) * midRadius,
                y: previewSize / 2 + sin(radians) * midRadius
            )
            .allowsHitTesting(false)
        }
        .contentShape(
            PieSliceShape(
                startDegrees: math.start,
                endDegrees: math.end,
                innerRadius: innerRadius,
                outerRadius: outerRadius
            )
        )
        .onTapGesture {
            selectedItemID = item.id
        }
        .onDragStart {
            draggingItemID = item.id
        }
    }

    private var addSlice: some View {
        let index = items.count
        let math = RadialLauncherMath.getSliceMath(index: index, total: slotTotal)

        return PieSliceShape(
            startDegrees: math.start,
            endDegrees: math.end,
            innerRadius: innerRadius,
            outerRadius: outerRadius
        )
        .fill(Color.white.opacity(0.03))
        .overlay(
            PieSliceShape(
                startDegrees: math.start,
                endDegrees: math.end,
                innerRadius: innerRadius,
                outerRadius: outerRadius
            )
            .stroke(
                Color.secondary.opacity(0.7),
                style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])
            )
        )
        .overlay {
            ZStack {
                Image(systemName: "plus")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .position(
                        x: previewSize / 2
                            + cos(math.mid * .pi / 180) * (innerRadius + outerRadius) / 2,
                        y: previewSize / 2
                            + sin(math.mid * .pi / 180) * (innerRadius + outerRadius) / 2
                    )
            }
        }
        .contentShape(
            PieSliceShape(
                startDegrees: math.start,
                endDegrees: math.end,
                innerRadius: innerRadius,
                outerRadius: outerRadius
            )
        )
        .onTapGesture {
            isShowingAddMenu = true
        }
        .popover(isPresented: $isShowingAddMenu, arrowEdge: .bottom) {
            addMenuContent
        }
        .help("添加应用或网页")
    }

    /// Dashed full ring shown while no items are pinned; the whole annulus is
    /// the tap target for the add menu.
    private var emptyRing: some View {
        ZStack {
            Circle()
                .stroke(
                    Color.secondary.opacity(0.7),
                    style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])
                )
                .frame(width: outerRadius * 2, height: outerRadius * 2)
            Image(systemName: "plus")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.secondary)
                .offset(y: -(innerRadius + outerRadius) / 2)
        }
        .contentShape(
            PieSliceShape(
                startDegrees: -270,
                endDegrees: 90,
                innerRadius: innerRadius,
                outerRadius: outerRadius
            )
        )
        .onTapGesture {
            isShowingAddMenu = true
        }
        .popover(isPresented: $isShowingAddMenu, arrowEdge: .bottom) {
            addMenuContent
        }
        .help("添加应用或网页")
    }

    private var addMenuContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button("添加应用") {
                isShowingAddMenu = false
                DispatchQueue.main.async {
                    onRequestAddApplication()
                }
            }
            Button("添加网页") {
                isShowingAddMenu = false
                DispatchQueue.main.async {
                    onRequestAddWeb()
                }
            }
        }
        .buttonStyle(.borderless)
        .padding(12)
    }

    @ViewBuilder
    private var centerPreview: some View {
        Circle()
            .fill(Color.black.opacity(0.85))
            .overlay(Circle().stroke(Color.white.opacity(0.15), lineWidth: 1))
            .shadow(color: .black.opacity(0.5), radius: 8)
            .overlay {
                if let item = centerItem {
                    VStack(spacing: 5) {
                        LauncherIconView(
                            image: icon(for: item),
                            size: 40,
                            cornerRadius: iconCornerRadius(for: item, size: 40)
                        )
                        .id(iconRevisions[item.id, default: 0])
                        Text(item.name)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .frame(width: innerRadius * 1.6)
                    }
                } else if items.isEmpty {
                    Text("点击 + 添加应用/网页")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.75))
                        .multilineTextAlignment(.center)
                        .frame(width: innerRadius * 1.6)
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
            total: slotTotal
        )
    }

    @ViewBuilder
    private var editArea: some View {
        if let item = selectedItem {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    LauncherIconView(
                        image: icon(for: item),
                        size: 26,
                        cornerRadius: iconCornerRadius(for: item, size: 26)
                    )
                    .id(iconRevisions[item.id, default: 0])

                    TextField("名称", text: nameBinding(for: item))
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 220)

                    Spacer()

                    Button {
                        remove(item)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .help("删除")
                }

                HStack(spacing: 8) {
                    if case .web = item.kind {
                        TextField("网址", text: urlBinding(for: item))
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11))
                            .frame(maxWidth: 280)
                            .focused($focusedURLItemID, equals: item.id)
                            .onSubmit {
                                commitURL(for: item)
                            }

                        Spacer()

                        Button("自定图标…") {
                            chooseCustomIcon(for: item)
                        }

                        Button("恢复自动") {
                            restoreAutomaticIcon(for: item)
                        }
                        .disabled(item.customIconName == nil)
                    } else {
                        Text(applicationPath(for: item))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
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
                    Text("未获取到图标")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color.white.opacity(0.06),
                in: RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
                    .stroke(Color.white.opacity(0.08), lineWidth: 0.5)
            }
        } else {
            Text("点击圆环中的条目进行编辑")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(cardPadding)
                .background(
                    Color.white.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
                        .stroke(Color.white.opacity(0.08), lineWidth: 0.5)
                }
        }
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
            total: slotTotal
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
