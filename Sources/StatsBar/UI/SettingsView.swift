import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var store: SettingsStore
    @State private var selection: SettingsSection? = .general
    @State private var isAddingWebItem = false
    @State private var webItemName = ""
    @State private var webItemURL = ""
    @State private var isRecordingHotkey = false
    @State private var hotkeyMonitor: Any?
    @State private var hotkeyError: String?
    @State private var faviconFailures: Set<UUID> = []
    @State private var iconRevisions: [UUID: Int] = [:]
    @State private var customIconErrors: [UUID: String] = [:]
    @State private var webURLDrafts: [UUID: String] = [:]
    @State private var webURLInputErrors: Set<UUID> = []
    @FocusState private var focusedWebItemID: UUID?

    var body: some View {
        NavigationSplitView {
            List(SettingsSection.allCases, selection: $selection) { section in
                Label(section.title, systemImage: section.symbolName)
                    .tag(section)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 150, ideal: 170, max: 200)
        } detail: {
            ScrollView {
                content
                    .padding(22)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minWidth: 640, minHeight: 480)
    }

    @ViewBuilder
    private var content: some View {
        switch selection ?? .general {
        case .general:
            generalSettings
        case .radial:
            radialLauncherSettings
        case .cpu:
            cpuSettings
        case .memory:
            memorySettings
        case .disk:
            diskSettings
        case .network:
            networkSettings
        }
    }

    private var radialLauncherSettings: some View {
        VStack(alignment: .leading, spacing: 18) {
            settingsTitle("径向菜单", subtitle: "按住自定义快捷键在鼠标处弹出圆环启动器")
            GroupBox("开关") {
                Toggle(
                    "启用径向菜单",
                    isOn: binding(\.radialLauncher.enabled)
                )
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            GroupBox("启动快捷键") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("全局快捷键")
                        Spacer()
                        Button {
                            if isRecordingHotkey {
                                stopHotkeyRecording()
                            } else {
                                startHotkeyRecording()
                            }
                        } label: {
                            Text(
                                isRecordingHotkey
                                    ? "请按下快捷键…（Esc 取消）"
                                    : store.settings.radialLauncher.hotkey.displayString
                            )
                            .frame(minWidth: 120)
                        }
                    }

                    if let hotkeyError {
                        Text(hotkeyError)
                            .font(.system(size: 11))
                            .foregroundStyle(.red)
                    } else if let warning = store.settings.radialLauncher.hotkey.conflictWarning {
                        Text(warning)
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                    } else if isRecordingHotkey {
                        Text("需包含 ⌘ 或 ⌃；按 Esc 取消")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            GroupBox("固定条目") {
                VStack(alignment: .leading, spacing: 10) {
                    let items = store.settings.radialLauncher.pinnedItems
                    if items.isEmpty {
                        Text("尚未添加条目")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(items) { item in
                            radialItemRow(item)
                        }
                    }

                    HStack(spacing: 8) {
                        Button {
                            addApplication()
                        } label: {
                            Label("添加应用", systemImage: "plus.app")
                        }
                        .disabled(items.count >= RadialLauncherSettings.maxItemCount)

                        Button {
                            webItemName = ""
                            webItemURL = ""
                            isAddingWebItem = true
                        } label: {
                            Label("添加网页", systemImage: "globe")
                        }
                        .disabled(items.count >= RadialLauncherSettings.maxItemCount)

                        Spacer()

                        Text("\(items.count)/\(RadialLauncherSettings.maxItemCount)")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onChange(of: focusedWebItemID) { previous, _ in
                    if let previous, let item = currentRadialItem(id: previous) {
                        commitWebURL(for: item)
                    }
                }
            }
        }
        .sheet(isPresented: $isAddingWebItem) {
            webItemSheet
        }
        .task {
            await fetchMissingFavicons()
        }
        .onDisappear {
            stopHotkeyRecording()
        }
    }

    private func startHotkeyRecording() {
        guard hotkeyMonitor == nil else { return }
        hotkeyError = nil
        isRecordingHotkey = true
        hotkeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handleHotkeyRecording(event)
            return nil
        }
    }

    private func stopHotkeyRecording() {
        if let hotkeyMonitor {
            NSEvent.removeMonitor(hotkeyMonitor)
        }
        hotkeyMonitor = nil
        isRecordingHotkey = false
    }

    private func handleHotkeyRecording(_ event: NSEvent) {
        if HotkeyConfig.isCancelKey(event.keyCode) {
            hotkeyError = nil
            stopHotkeyRecording()
            return
        }

        let config = HotkeyConfig.from(event: event)
        if let message = config.rejectionMessage {
            hotkeyError = message
            return
        }

        store.update { settings in
            settings.radialLauncher.hotkey = config
        }
        hotkeyError = nil
        stopHotkeyRecording()
    }

    private func radialItemRow(_ item: PinnedLaunchItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                LauncherIconView(
                    image: radialItemIcon(item),
                    size: 26,
                    cornerRadius: radialIconCornerRadius(for: item)
                )
                .id(iconRevisions[item.id, default: 0])

                TextField("名称", text: radialItemNameBinding(item))
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 220)

                Spacer()

                Button {
                    removeRadialItem(item)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("删除")
            }

            HStack(spacing: 8) {
                if case .web = item.kind {
                    TextField("网址", text: webURLDraftBinding(for: item))
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))
                        .frame(maxWidth: 280)
                        .focused($focusedWebItemID, equals: item.id)
                        .onSubmit {
                            commitWebURL(for: item)
                        }
                } else {
                    Text(radialItemSubtitle(item))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer()

                if case .web = item.kind {
                    Button("自定图标…") {
                        chooseCustomIcon(for: item)
                    }

                    Button("恢复自动") {
                        restoreAutomaticIcon(for: item)
                    }
                    .disabled(item.customIconName == nil)
                }
            }

            if let error = customIconErrors[item.id] {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
            } else if webURLInputErrors.contains(item.id) {
                Text("请输入有效的网址")
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
            } else if item.customIconName == nil, faviconFailures.contains(item.id) {
                Text("未获取到图标")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private var webItemSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("添加网页")
                .font(.system(size: 15, weight: .semibold))

            TextField("名称", text: $webItemName)
                .textFieldStyle(.roundedBorder)
            TextField("网址（例如 example.com）", text: $webItemURL)
                .textFieldStyle(.roundedBorder)

            if !webItemURL.isEmpty && normalizedWebURL == nil {
                Text("请输入有效的网址")
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("取消") {
                    isAddingWebItem = false
                }
                Button("添加") {
                    addWebItem()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(normalizedWebURL == nil || trimmedWebItemName.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 340)
    }

    private var trimmedWebItemName: String {
        webItemName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var normalizedWebURL: URL? {
        Self.normalizedWebURL(from: webItemURL)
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

    private func addWebItem() {
        guard let url = normalizedWebURL else { return }
        let item = PinnedLaunchItem(
            name: trimmedWebItemName,
            kind: .web(url: url)
        )
        appendRadialItem(item)
        isAddingWebItem = false
        fetchFavicon(for: item)
    }

    private func addApplication() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.prompt = "添加"
        panel.message = "选择一个应用"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let item = Self.makeApplicationItem(from: url) else { return }
        appendRadialItem(item)
    }

    private func appendRadialItem(_ item: PinnedLaunchItem) {
        store.update { settings in
            guard settings.radialLauncher.pinnedItems.count
                < RadialLauncherSettings.maxItemCount else { return }
            settings.radialLauncher.pinnedItems.append(item)
        }
    }

    private func removeRadialItem(_ item: PinnedLaunchItem) {
        LauncherIconStore.removeCustomIcon(for: item.id)
        store.update { settings in
            settings.radialLauncher.pinnedItems.removeAll { $0.id == item.id }
        }
        faviconFailures.remove(item.id)
        iconRevisions.removeValue(forKey: item.id)
        customIconErrors.removeValue(forKey: item.id)
        webURLDrafts.removeValue(forKey: item.id)
        webURLInputErrors.remove(item.id)
        if focusedWebItemID == item.id {
            focusedWebItemID = nil
        }
    }

    private func webURLDraftBinding(for item: PinnedLaunchItem) -> Binding<String> {
        Binding(
            get: {
                if let draft = webURLDrafts[item.id] {
                    return draft
                }
                if case .web(let url) = item.kind {
                    return url.absoluteString
                }
                return ""
            },
            set: { newValue in
                webURLDrafts[item.id] = newValue
            }
        )
    }

    private func commitWebURL(for item: PinnedLaunchItem) {
        guard let draft = webURLDrafts[item.id],
              let currentItem = currentRadialItem(id: item.id),
              case .web(let currentURL) = currentItem.kind else {
            webURLDrafts.removeValue(forKey: item.id)
            webURLInputErrors.remove(item.id)
            return
        }

        guard let newURL = Self.normalizedWebURL(from: draft) else {
            webURLInputErrors.insert(item.id)
            return
        }

        webURLDrafts.removeValue(forKey: item.id)
        webURLInputErrors.remove(item.id)
        guard newURL != currentURL else { return }

        store.update { settings in
            guard let index = settings.radialLauncher.pinnedItems
                .firstIndex(where: { $0.id == item.id }) else { return }
            settings.radialLauncher.pinnedItems[index].kind = .web(url: newURL)
        }
        faviconFailures.remove(item.id)
        iconRevisions[item.id, default: 0] += 1
        fetchFavicon(
            for: PinnedLaunchItem(
                id: currentItem.id,
                name: currentItem.name,
                kind: .web(url: newURL),
                customIconName: currentItem.customIconName
            )
        )
    }

    private func radialItemNameBinding(_ item: PinnedLaunchItem) -> Binding<String> {
        Binding(
            get: {
                store.settings.radialLauncher.pinnedItems
                    .first { $0.id == item.id }?.name ?? ""
            },
            set: { newValue in
                store.update { settings in
                    guard let index = settings.radialLauncher.pinnedItems
                        .firstIndex(where: { $0.id == item.id }) else { return }
                    settings.radialLauncher.pinnedItems[index].name = newValue
                }
            }
        )
    }

    private func radialItemSubtitle(_ item: PinnedLaunchItem) -> String {
        switch item.kind {
        case .app(let bookmark):
            return RadialLauncherStore.resolveApplicationURL(from: bookmark)?.path ?? "找不到应用"
        case .web(let url):
            return url.absoluteString
        }
    }

    private func radialItemIcon(_ item: PinnedLaunchItem) -> NSImage {
        switch item.kind {
        case .app(let bookmark):
            if let url = RadialLauncherStore.resolveApplicationURL(from: bookmark) {
                return NSWorkspace.shared.icon(forFile: url.path)
            }
            return NSImage(systemSymbolName: "questionmark.circle", accessibilityDescription: nil)
                ?? NSImage(size: NSSize(width: 22, height: 22))
        case .web:
            return LauncherIconStore.webIcon(for: item)
                ?? LauncherIconStore.defaultWebIcon()
        }
    }

    private func radialIconCornerRadius(for item: PinnedLaunchItem) -> CGFloat {
        if case .web = item.kind {
            return LauncherIconView.webCornerRadius(for: 26)
        }
        return 0
    }

    private func fetchMissingFavicons() async {
        let targets: [(UUID, URL)] = store.settings.radialLauncher.pinnedItems.compactMap { item in
            guard case .web(let url) = item.kind else { return nil }
            return (item.id, url)
        }

        await withTaskGroup(of: (UUID, Bool).self) { group in
            for (id, url) in targets {
                group.addTask {
                    let success = await FaviconService.shared.fetchIfNeeded(for: url)
                    return (id, success)
                }
            }

            for await (id, success) in group {
                guard !Task.isCancelled,
                      let item = currentRadialItem(id: id) else {
                    continue
                }
                if success {
                    faviconFailures.remove(id)
                    iconRevisions[id, default: 0] += 1
                } else if item.customIconName == nil {
                    faviconFailures.insert(id)
                }
            }
        }
    }

    private func fetchFavicon(for item: PinnedLaunchItem) {
        guard case .web(let url) = item.kind else { return }
        Task { @MainActor in
            let success = await FaviconService.shared.fetchIfNeeded(for: url)
            guard let current = currentRadialItem(id: item.id) else { return }
            if success {
                faviconFailures.remove(item.id)
                customIconErrors.removeValue(forKey: item.id)
                iconRevisions[item.id, default: 0] += 1
            } else if current.customIconName == nil {
                faviconFailures.insert(item.id)
            }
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
            let iconName = try LauncherIconStore.saveCustomIcon(
                from: url,
                for: item.id
            )
            store.update { settings in
                guard let index = settings.radialLauncher.pinnedItems
                    .firstIndex(where: { $0.id == item.id }) else { return }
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
                .firstIndex(where: { $0.id == item.id }) else { return }
            settings.radialLauncher.pinnedItems[index].customIconName = nil
        }
        customIconErrors.removeValue(forKey: item.id)
        iconRevisions[item.id, default: 0] += 1
        fetchFavicon(for: item)
    }

    private func currentRadialItem(id: UUID) -> PinnedLaunchItem? {
        store.settings.radialLauncher.pinnedItems.first { $0.id == id }
    }

    private static func makeApplicationItem(from url: URL) -> PinnedLaunchItem? {
        var bookmark = try? url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        if bookmark == nil {
            bookmark = try? url.bookmarkData(
                options: [],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        }
        guard let data = bookmark else { return nil }
        let name = url.deletingPathExtension().lastPathComponent
        return PinnedLaunchItem(name: name, kind: .app(bookmark: data))
    }

    private var generalSettings: some View {
        VStack(alignment: .leading, spacing: 18) {
            settingsTitle("通用", subtitle: "选择状态栏项目并调整布局")
            GroupBox("显示项目") {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(MonitorMetric.allCases) { metric in
                        Toggle(
                            isOn: Binding(
                                get: { store.settings.enabledMetrics.contains(metric) },
                                set: { store.setMetric(metric, enabled: $0) }
                            )
                        ) {
                            Label(metric.title, systemImage: metric.symbolName)
                        }
                        .disabled(isLastEnabledMetric(metric))
                    }
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            GroupBox("图标间距") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("额外间距")
                        Spacer()
                        Text("\(Int(store.settings.iconSpacing)) pt")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: binding(\.iconSpacing),
                        in: 0...24,
                        step: 1
                    )
                }
                .padding(6)
            }

            GroupBox("历史曲线") {
                HStack {
                    Text("历史曲线时间范围")
                    Spacer()
                    Picker(
                        "历史曲线时间范围",
                        selection: binding(\.historyTimeRange)
                    ) {
                        ForEach(HistoryTimeRange.allCases) { range in
                            Text(range.title).tag(range)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }
                .padding(6)
            }

            HStack {
                Spacer()
                Button("恢复默认值") {
                    for item in store.settings.radialLauncher.pinnedItems {
                        LauncherIconStore.removeCustomIcon(for: item.id)
                    }
                    store.reset()
                }
            }
        }
    }

    private var cpuSettings: some View {
        VStack(alignment: .leading, spacing: 18) {
            settingsTitle("CPU", subtitle: "配置点击 CPU 图标后显示的卡片与顺序")
            GroupBox("详情卡片") {
                detailCardList(
                    cards: store.settings.cpu.cards,
                    setVisible: { card, visible in
                        store.updateCards(\.cpu.cards) {
                            $0.setVisible(visible, for: card)
                        }
                    },
                    move: { card, offset in
                        store.updateCards(\.cpu.cards) {
                            $0.move(card, by: offset)
                        }
                    }
                )
            }
        }
    }

    private var memorySettings: some View {
        VStack(alignment: .leading, spacing: 18) {
            settingsTitle("内存", subtitle: "配置点击内存图标后显示的卡片与顺序")
            GroupBox("详情卡片") {
                detailCardList(
                    cards: store.settings.memory.cards,
                    setVisible: { card, visible in
                        store.updateCards(\.memory.cards) {
                            $0.setVisible(visible, for: card)
                        }
                    },
                    move: { card, offset in
                        store.updateCards(\.memory.cards) {
                            $0.move(card, by: offset)
                        }
                    }
                )
            }
        }
    }

    private var diskSettings: some View {
        VStack(alignment: .leading, spacing: 18) {
            settingsTitle("硬盘", subtitle: "配置点击硬盘图标后显示的卡片与顺序")
            GroupBox("详情卡片") {
                detailCardList(
                    cards: store.settings.disk.cards,
                    setVisible: { card, visible in
                        store.updateCards(\.disk.cards) {
                            $0.setVisible(visible, for: card)
                        }
                    },
                    move: { card, offset in
                        store.updateCards(\.disk.cards) {
                            $0.move(card, by: offset)
                        }
                    }
                )
            }
        }
    }

    private var networkSettings: some View {
        VStack(alignment: .leading, spacing: 18) {
            settingsTitle("网络", subtitle: "配置点击网络图标后显示的卡片与顺序")
            GroupBox("详情卡片") {
                detailCardList(
                    cards: store.settings.network.cards,
                    setVisible: { card, visible in
                        store.updateCards(\.network.cards) {
                            $0.setVisible(visible, for: card)
                        }
                    },
                    move: { card, offset in
                        store.updateCards(\.network.cards) {
                            $0.move(card, by: offset)
                        }
                    }
                )
            }
        }
    }

    private func detailCardList<Card: DetailCard>(
        cards: CardPreferences<Card>,
        setVisible: @escaping (Card, Bool) -> Void,
        move: @escaping (Card, Int) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(cards.entries.enumerated()), id: \.element.id) { index, entry in
                if let card = Card(rawValue: entry.id) {
                    detailCardRow(
                        card: card,
                        isFirst: index == 0,
                        isLast: index == cards.entries.count - 1,
                        isVisible: entry.visible,
                        canHide: !(entry.visible && cards.visibleCount <= 1),
                        setVisible: setVisible,
                        move: move
                    )
                }
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func detailCardRow<Card: DetailCard>(
        card: Card,
        isFirst: Bool,
        isLast: Bool,
        isVisible: Bool,
        canHide: Bool,
        setVisible: @escaping (Card, Bool) -> Void,
        move: @escaping (Card, Int) -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Text(card.title)
            Spacer(minLength: 8)
            Button {
                move(card, -1)
            } label: {
                Image(systemName: "arrow.up")
            }
            .buttonStyle(.borderless)
            .disabled(isFirst)
            .help("上移")
            Button {
                move(card, 1)
            } label: {
                Image(systemName: "arrow.down")
            }
            .buttonStyle(.borderless)
            .disabled(isLast)
            .help("下移")
            Toggle(
                "",
                isOn: Binding(
                    get: { isVisible },
                    set: { setVisible(card, $0) }
                )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .disabled(!canHide)
            .help(canHide ? "显示或隐藏卡片" : "每个弹窗至少保留一张卡片")
        }
        .padding(.vertical, 2)
    }

    private func settingsTitle(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 22, weight: .semibold))
            Text(subtitle)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }

    private func isLastEnabledMetric(_ metric: MonitorMetric) -> Bool {
        store.settings.enabledMetrics == [metric]
    }

    private func binding<Value>(
        _ keyPath: WritableKeyPath<AppSettings, Value>
    ) -> Binding<Value> {
        Binding(
            get: { store.settings[keyPath: keyPath] },
            set: { newValue in
                store.update { settings in
                    settings[keyPath: keyPath] = newValue
                }
            }
        )
    }
}

private enum SettingsSection: String, CaseIterable, Identifiable {
    case general
    case radial
    case cpu
    case memory
    case disk
    case network

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general:
            return "通用"
        case .radial:
            return "径向菜单"
        case .cpu:
            return "CPU"
        case .memory:
            return "内存"
        case .disk:
            return "硬盘"
        case .network:
            return "网络"
        }
    }

    var symbolName: String {
        switch self {
        case .general:
            return "gearshape"
        case .radial:
            return "circle.hexagongrid"
        case .cpu:
            return "cpu"
        case .memory:
            return "memorychip"
        case .disk:
            return "internaldrive"
        case .network:
            return "network"
        }
    }
}
