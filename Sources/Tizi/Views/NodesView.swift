import AppKit
import SwiftUI
import TiziCore
import UniformTypeIdentifiers

struct NodesView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.tiziUsesGlass) private var useGlass
    @State private var highlightedID: UUID?
    @FocusState private var listFocused: Bool
    @State private var isSearchPresented = false
    @State private var showingImportSheet = false
    @State private var editingNode: ProxyNode? = nil
    @State private var qrCodeNode: ProxyNode? = nil
    @State private var isCreatingNewNode = false
    @State private var removalIDs: Set<UUID> = []
    @State private var confirmRemoval = false
    @State private var multiSelectedIDs: Set<UUID> = []
    @State private var lastMultiAnchorID: UUID?
    @State private var isDropTargeted = false

    private var hasFilters: Bool {
        appState.nodesPinnedOnly
            || appState.nodesReachableOnly
            || appState.nodesSelectedGroupId != nil
            || appState.nodesSelectedRegion != nil
    }

    private func clearFilters() {
        appState.nodesPinnedOnly = false
        appState.nodesReachableOnly = false
        appState.nodesSelectedGroupId = nil
        appState.nodesSelectedRegion = nil
    }

    private var filteredNodes: [ProxyNode] {
        var list = appState.nodes
        if let gid = appState.nodesSelectedGroupId {
            list = list.filter { $0.subscriptionId == gid }
        }
        if let region = appState.nodesSelectedRegion {
            list = list.filter { $0.regionIdentifier == region }
        }
        if appState.nodesPinnedOnly { list = list.filter(\.isPinned) }
        if appState.nodesReachableOnly { list = list.filter { ($0.latencyMs ?? 0) > 0 } }
        let q = appState.nodesSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            list = list.filter {
                $0.displayName.localizedCaseInsensitiveContains(q)
                    || $0.server.localizedCaseInsensitiveContains(q)
                    || $0.displayBadge.localizedCaseInsensitiveContains(q)
            }
        }
        let sorted = appState.nodesSortOrder.sorted(list)
        return sorted.filter(\.isPinned) + sorted.filter { !$0.isPinned }
    }

    var body: some View {
        @Bindable var appState = appState
        let list = filteredNodes

        VStack(spacing: 0) {
            if !appState.nodes.isEmpty {
                HStack {
                    Text(L10n.tr("默认代理")).font(.headline)
                    Spacer()
                    RoutingModePicker().fixedSize()
                }
                .padding(.horizontal, TiziLayout.pageInset)
                .padding(.top, TiziLayout.pageInset)
                scopeBar
                Divider()
            }

            if appState.isTestingAll {
                ProgressView(value: Double(appState.testProgress), total: Double(appState.testTotal))
                    .progressViewStyle(.linear)
                    .padding(.horizontal, TiziLayout.pageInset)
                    .padding(.top, 8)
            }

            if appState.nodes.isEmpty {
                emptyStateView
            } else if list.isEmpty {
                TiziEmptyStateView(
                    L10n.tr("没有匹配的节点"),
                    systemImage: "magnifyingglass",
                    description: L10n.tr("尝试调整搜索关键词或筛选条件。"),
                    symbolColor: .secondary
                ) {
                    Button(L10n.tr("显示全部节点")) {
                        appState.nodesSearchText = ""
                        clearFilters()
                    }
                    .buttonStyle(.bordered)
                }
            } else {
                nodeList(list)
            }
        }
        .searchable(
            text: $appState.nodesSearchText,
            isPresented: $isSearchPresented,
            placement: .toolbar,
            prompt: L10n.tr("搜索节点、地址或协议")
        )
        .onChange(of: appState.searchRequested, initial: true) { _, requested in
            guard requested else { return }
            appState.searchRequested = false
            isSearchPresented = true
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    if appState.isTestingAll {
                        appState.cancelLatencyTests()
                    } else {
                        appState.testAllLatencies(filteredNodes: list)
                    }
                } label: {
                    if appState.isTestingAll {
                        HStack(spacing: 5) {
                            Image(systemName: "stop.circle")
                            Text(appState.testProgressLabel)
                                .font(.callout.monospacedDigit())
                        }
                    } else {
                        Label(L10n.tr("测速"), systemImage: "bolt.horizontal")
                    }
                }
                .disabled(list.isEmpty && !appState.isTestingAll)
                .help(appState.isTestingAll ? L10n.tr("停止测速") : L10n.tr("测试当前列表中的 HTTPS 延迟  ⌘R"))

                Menu {
                    Button {
                        appState.importFromClipboard()
                    } label: {
                        Label(L10n.tr("从剪贴板导入"), systemImage: "doc.on.clipboard")
                    }

                    Button {
                        showingImportSheet = true
                    } label: {
                        Label(L10n.tr("粘贴链接 / WireGuard 配置…"), systemImage: "text.badge.plus")
                    }

                    Button {
                        appState.importWireGuardConfFiles()
                    } label: {
                        Label(L10n.tr("导入 WireGuard 配置 (.conf)…"), systemImage: "doc.badge.plus")
                    }

                    Button {
                        isCreatingNewNode = true
                    } label: {
                        Label(L10n.tr("手动新建节点…"), systemImage: "plus.circle")
                    }

                    if appState.environmentInfo.v2rayNDatabasePath != nil {
                        Divider()
                        Button {
                            appState.importFromLocalV2RayN()
                        } label: {
                            Label(L10n.tr("从本机 v2rayN 迁移节点…"), systemImage: "square.and.arrow.down")
                        }
                    }
                } label: {
                    Label(L10n.tr("导入节点"), systemImage: "plus")
                }
                .help(L10n.tr("导入或新建节点"))

                Menu {
                    Button {
                        appState.exportShareLinks(list)
                    } label: {
                        Label(
                            L10n.tr("复制列表中的 \(list.count) 个链接", "Copy \(list.count) \(list.count == 1 ? "Link" : "Links") in List"),
                            systemImage: "doc.on.doc"
                        )
                    }
                    .disabled(list.isEmpty)

                    let timedOut = list.filter { ($0.latencyMs ?? 0) < 0 }
                    if !timedOut.isEmpty {
                        Button(role: .destructive) {
                            removalIDs = Set(timedOut.map(\.id))
                            confirmRemoval = true
                        } label: {
                            Label(L10n.tr("清理列表中的超时节点"), systemImage: "trash")
                        }
                    }
                } label: {
                    Label(L10n.tr("更多操作"), systemImage: "ellipsis")
                }
                .menuIndicator(.hidden)
                .help(L10n.tr("批量操作"))
            }
        }
        .focusedSceneValue(\.nodeScope, list)
        .alert(
            L10n.tr(
                "删除 \(removalIDs.count) 个节点？",
                "Delete \(removalIDs.count) \(removalIDs.count == 1 ? "Node" : "Nodes")?"
            ),
            isPresented: $confirmRemoval
        ) {
            Button(L10n.tr("取消"), role: .cancel) {}
            Button(L10n.tr("删除"), role: .destructive) {
                let ids = removalIDs
                appState.deleteNodes(ids)
                multiSelectedIDs.subtract(ids)
            }
            .disabled(appState.connectionStatus.isConnecting)
        } message: {
            Text(appState.removalMessage(for: removalIDs))
        }
        .sheet(isPresented: $showingImportSheet) {
            ImportLinksSheet { text in
                appState.importFromText(text)
            }
        }
        .sheet(item: $editingNode) { node in
            NodeEditorSheet(node: node) { updated in
                appState.upsertNode(updated)
            }
        }
        .sheet(item: $qrCodeNode) { node in
            NodeQRCodeSheet(
                node: node,
                onCopyLink: { appState.copyShareLink(for: node) },
                onCopyConf: { appState.copyWireGuardConf(for: node) }
            )
        }
        .sheet(isPresented: $isCreatingNewNode) {
            NodeEditorSheet(node: nil) { created in
                appState.upsertNode(created)
            }
        }
        .overlay {
            if isDropTargeted {
                ZStack {
                    let shape = RoundedRectangle(cornerRadius: TiziLayout.cardRadius, style: .continuous)
                    shape.fill(useGlass ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(Color.tiziWindowBackground))
                    shape
                        .strokeBorder(Color.tiziAccent, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                    VStack(spacing: 10) {
                        Image(systemName: "arrow.down.doc.fill")
                            .font(.system(size: 32))
                            .foregroundStyle(Color.tiziAccent)
                        Text(L10n.tr("松开以导入节点链接或配置文件"))
                            .font(.headline)
                    }
                }
                .padding(16)
                .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL, .plainText, .url], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .onChange(of: idSignature(of: appState.subscriptions)) { _, _ in
            if let selectedGroupId = appState.nodesSelectedGroupId,
               !appState.subscriptions.contains(where: { $0.id == selectedGroupId }) {
                appState.nodesSelectedGroupId = nil
            }
        }
        .onChange(of: appState.availableRegions) { _, regions in
            if let region = appState.nodesSelectedRegion, !regions.contains(region) {
                appState.nodesSelectedRegion = nil
            }
        }
        .onChange(of: idSignature(of: list)) { _, _ in
            let valid = Set(list.map(\.id))
            if let highlightedID, !valid.contains(highlightedID) {
                self.highlightedID = nil
            }
            multiSelectedIDs.formIntersection(valid)
        }
        .overlay(alignment: .bottom) {
            if !multiSelectedIDs.isEmpty {
                multiSelectionBar(list)
                    .padding(.bottom, 14)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : TiziMotion.smooth, value: multiSelectedIDs.isEmpty)
    }

    private func idSignature<S: Sequence>(of items: S) -> Int where S.Element: Identifiable, S.Element.ID: Hashable {
        var hasher = Hasher()
        for item in items { hasher.combine(item.id) }
        return hasher.finalize()
    }

    // MARK: - Scope Bar

    private var scopeBar: some View {
        @Bindable var appState = appState
        var regionCounts: [String: Int] = [:]
        for node in appState.nodes {
            if let region = node.regionIdentifier {
                regionCounts[region, default: 0] += 1
            }
        }
        let regions = appState.availableRegions

        let toggles = HStack(spacing: 8) {
            ScopeToggleButton(
                title: L10n.tr("仅收藏"),
                icon: appState.nodesPinnedOnly ? "star.fill" : "star",
                selected: appState.nodesPinnedOnly
            ) {
                appState.nodesPinnedOnly.toggle()
            }
            ScopeToggleButton(title: L10n.tr("仅可用"), icon: "checkmark.circle", selected: appState.nodesReachableOnly) {
                appState.nodesReachableOnly.toggle()
            }
            .help(L10n.tr("只显示测速成功的节点"))
        }

        let menus = HStack(spacing: 8) {
            if regions.count >= 2 {
                let regionTitle = appState.nodesSelectedRegion.map(RegionFormatter.label(for:)) ?? L10n.tr("全部地区")
                Menu {
                    Picker(L10n.tr("地区"), selection: $appState.nodesSelectedRegion) {
                        Text(L10n.tr("全部地区")).tag(String?.none)
                        ForEach(regions, id: \.self) { region in
                            let count = regionCounts[region, default: 0]
                            Text(
                                L10n.tr(
                                    "\(RegionFormatter.label(for: region))（\(count)）",
                                    "\(RegionFormatter.label(for: region)) (\(count))"
                                )
                            ).tag(Optional(region))
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    TiziMenuPillLabel(
                        title: regionTitle,
                        active: appState.nodesSelectedRegion != nil
                    )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(maxWidth: 200)
                .accessibilityLabel(L10n.tr("按地区筛选"))
                .accessibilityValue(regionTitle)
            }

            if !appState.subscriptions.isEmpty {
                let sourceTitle = appState.subscriptions.first { $0.id == appState.nodesSelectedGroupId }?.name ?? L10n.tr("全部来源")
                Menu {
                    Picker(L10n.tr("来源"), selection: $appState.nodesSelectedGroupId) {
                        Text(L10n.tr("全部来源")).tag(UUID?.none)
                        ForEach(appState.subscriptions) { sub in
                            Text(sub.name).tag(Optional(sub.id))
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    TiziMenuPillLabel(
                        title: sourceTitle,
                        active: appState.nodesSelectedGroupId != nil
                    )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(maxWidth: 200)
                .accessibilityLabel(L10n.tr("按订阅筛选"))
                .accessibilityValue(sourceTitle)
            }
        }

        let clear = Group {
            if hasFilters {
                Button(L10n.tr("清除"), action: clearFilters)
                    .buttonStyle(.link)
                    .font(.callout)
                    .fixedSize()
            }
        }

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                toggles
                if regions.count >= 2 || !appState.subscriptions.isEmpty {
                    Divider().frame(height: 16)
                    menus.fixedSize()
                }
                Spacer(minLength: 0)
                clear
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    toggles
                    Spacer()
                    clear
                }
                menus.fixedSize()
            }
        }
        .padding(.horizontal, TiziLayout.pageInset)
        .padding(.vertical, TiziLayout.compactGap)
    }

    private func nodeSummary(_ list: [ProxyNode]) -> some View {
        let reachableLatencies = list.compactMap { ($0.latencyMs ?? -1) > 0 ? $0.latencyMs : nil }
        return HStack(spacing: 5) {
            Text(L10n.tr("\(list.count) 个节点", "\(list.count) \(list.count == 1 ? "node" : "nodes")"))
            if !appState.isTestingAll, let fastest = reachableLatencies.min() {
                Text("·")
                let summary = HStack(spacing: 5) {
                    Text(L10n.tr("\(reachableLatencies.count) 可用", "\(reachableLatencies.count) reachable"))
                    Text(L10n.tr("最快 \(fastest) ms", "fastest \(fastest) ms"))
                        .foregroundStyle(Color.tiziConnected)
                }
                if appState.nodesSortOrder != .latency && reachableLatencies.count >= 2 {
                    Button {
                        appState.nodesSortOrder = .latency
                    } label: {
                        summary
                        .frame(minHeight: TiziLayout.controlSize)
                    }
                    .buttonStyle(HoverHighlightButtonStyle())
                    .help(L10n.tr("按延迟从低到高排序"))
                } else {
                    summary
                }
            }
        }
        .font(.subheadline.monospacedDigit())
        .foregroundStyle(.secondary)
        .numericRoll(reduceMotion: reduceMotion)
        .lineLimit(1)
        .layoutPriority(1)
    }

    // MARK: - Multi-selection

    private func handleMultiSelect(node: ProxyNode, in list: [ProxyNode], shift: Bool) {
        if shift,
           let anchor = lastMultiAnchorID ?? highlightedID ?? appState.selectedNode?.id,
           let start = list.firstIndex(where: { $0.id == anchor }),
           let end = list.firstIndex(where: { $0.id == node.id }) {
            let range = min(start, end)...max(start, end)
            for item in list[range] {
                multiSelectedIDs.insert(item.id)
            }
        } else if multiSelectedIDs.contains(node.id) {
            multiSelectedIDs.remove(node.id)
        } else {
            multiSelectedIDs.insert(node.id)
        }
        lastMultiAnchorID = node.id
        listFocused = true
    }

    private func multiSelectionBar(_ list: [ProxyNode]) -> some View {
        let selectedNodes = list.filter { multiSelectedIDs.contains($0.id) }
        return HStack(spacing: 10) {
            Text(L10n.tr("已选 \(multiSelectedIDs.count) 个节点", "\(multiSelectedIDs.count) selected"))
                .font(.callout.weight(.semibold).monospacedDigit())
                .numericRoll(reduceMotion: reduceMotion)

            if multiSelectedIDs.count < list.count {
                Button(L10n.tr("全选")) {
                    multiSelectedIDs = Set(list.map(\.id))
                }
                .buttonStyle(.link)
                .font(.callout)
            }

            Divider().frame(height: 14)

            Button {
                appState.testAllLatencies(filteredNodes: selectedNodes)
            } label: {
                Label(L10n.tr("测速"), systemImage: "bolt.horizontal")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(appState.isTestingAll)

            Button(role: .destructive) {
                removalIDs = multiSelectedIDs
                confirmRemoval = true
            } label: {
                Label(L10n.tr("删除"), systemImage: "trash")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(appState.connectionStatus.isConnecting)

            Button(L10n.tr("取消")) {
                multiSelectedIDs.removeAll()
                lastMultiAnchorID = nil
            }
            .buttonStyle(.borderless)
            .font(.callout)
            .foregroundStyle(.secondary)
            .help(L10n.tr("取消多选  Esc"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .tiziFloatingMaterial(in: Capsule(), interactive: true)
    }

    // MARK: - Node List

    private func nodeList(_ list: [ProxyNode]) -> some View {
        @Bindable var appState = appState
        return ScrollViewReader { scroll in
            ScrollView {
                VStack(spacing: TiziLayout.compactGap) {
                    if appState.nodes.count > 1 && appState.nodesSearchText.isEmpty && !hasFilters {
                        AutomaticNodeRow()
                            .padding(8)
                            .modifier(TiziCardSurface(compact: true))
                            .padding(.bottom, 4)
                    }

                    HStack {
                        nodeSummary(list)
                        Spacer()
                        Menu {
                            Picker(L10n.tr("排序方式"), selection: $appState.nodesSortOrder) {
                                ForEach(NodeSortOrder.allCases) { Text($0.title).tag($0) }
                            }
                            .pickerStyle(.inline)
                        } label: {
                            TiziMenuPillLabel(
                                title: appState.nodesSortOrder.title,
                                symbol: "arrow.up.arrow.down",
                                active: appState.nodesSortOrder != .original
                            )
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .accessibilityLabel(L10n.tr("排序方式"))
                    }
                    .padding(.horizontal, 8)

                    let activeSelectedID = appState.isAutoSelectRunning ? appState.selectedNode?.id : appState.settings.selectedNodeId
                    LazyVStack(spacing: 2) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { index, node in
                            let isHighlighted = listFocused && highlightedID == node.id
                            let isMultiSelected = multiSelectedIDs.contains(node.id)
                            let isNodeSelected = activeSelectedID == node.id
                            let prevSelected = index > 0 && (
                                activeSelectedID == list[index - 1].id
                                || multiSelectedIDs.contains(list[index - 1].id)
                            )
                            if index > 0 && !isNodeSelected && !isMultiSelected && !prevSelected {
                                Divider()
                                    .opacity(0.6)
                                    .padding(.leading, 54)
                                    .padding(.trailing, 12)
                            }
                            NodeRowCard(
                                node: node,
                                isSelected: isNodeSelected,
                                isMultiSelected: isMultiSelected,
                                isMultiSelecting: !multiSelectedIDs.isEmpty,
                                isConnected: appState.isUsing(node),
                                isTunActive: appState.isTunActive,
                                isTesting: appState.testingNodeIds.contains(node.id),
                                hideServerAddress: appState.settings.hideServerAddress,
                                onSelect: {
                                    let flags = NSEvent.modifierFlags
                                    if flags.contains(.command) || flags.contains(.shift) {
                                        handleMultiSelect(node: node, in: list, shift: flags.contains(.shift))
                                    } else {
                                        multiSelectedIDs.removeAll()
                                        lastMultiAnchorID = node.id
                                        highlightedID = nil
                                        listFocused = true
                                        appState.selectNode(node)
                                    }
                                },
                                onDoubleClick: {
                                    multiSelectedIDs.removeAll()
                                    appState.selectNode(node, connectIfDisconnected: true)
                                },
                                onTest: { appState.testLatency(for: node) },
                                onTogglePin: { appState.togglePin(for: node) },
                                onShowQR: { qrCodeNode = node },
                                onDuplicate: { appState.duplicateNode(node) },
                                onEdit: { editingNode = node },
                                onCopyLink: { appState.copyShareLink(for: node) },
                                onCopyConf: { appState.copyWireGuardConf(for: node) },
                                onExportConf: { appState.exportWireGuardConfFile(for: node) },
                                onDelete: {
                                    removalIDs = [node.id]
                                    confirmRemoval = true
                                }
                            )
                            .id(node.id)
                            .overlay {
                                if isHighlighted {
                                    RoundedRectangle(cornerRadius: TiziLayout.rowRadius, style: .continuous)
                                        .strokeBorder(Color.tiziAccent, lineWidth: 1.5)
                                        .allowsHitTesting(false)
                                }
                            }
                        }
                    }
                    .padding(8)
                    .modifier(TiziCardSurface(compact: true))
                }
                .padding(.horizontal, TiziLayout.pageInset)
                .padding(.top, TiziLayout.pageInset)
                .padding(.bottom, multiSelectedIDs.isEmpty ? TiziLayout.pageInset : 64)
                .tiziGlassContainer()
            }
            .tiziSoftScrollEdge()
            .focusable()
            .focused($listFocused)
            .focusEffectDisabled()
            .onAppear {
                if !isSearchPresented && !appState.searchRequested {
                    listFocused = true
                }
            }
            .onChange(of: highlightedID) { _, id in
                if let id { scroll.scrollTo(id) }
            }
            .onKeyPress(keys: [.downArrow, .upArrow]) { press in
                let origin = highlightedID ?? appState.selectedNode?.id
                let current = list.firstIndex { $0.id == origin }
                let index = press.key == .downArrow
                    ? min((current ?? -1) + 1, list.count - 1)
                    : max((current ?? list.count) - 1, 0)
                highlightedID = list[index].id
                return .handled
            }
            .onKeyPress(.return) {
                let selectedID = highlightedID ?? appState.selectedNode?.id
                guard let node = list.first(where: { $0.id == selectedID }) ?? list.first else { return .ignored }
                appState.selectNode(node, connectIfDisconnected: true)
                return .handled
            }
            .onKeyPress(.space) {
                guard let id = highlightedID ?? appState.selectedNode?.id,
                      let node = list.first(where: { $0.id == id }) else { return .ignored }
                appState.testLatency(for: node)
                return .handled
            }
            .onKeyPress(.escape) {
                guard !multiSelectedIDs.isEmpty else { return .ignored }
                multiSelectedIDs.removeAll()
                lastMultiAnchorID = nil
                return .handled
            }
            .onKeyPress(.delete) {
                if !multiSelectedIDs.isEmpty {
                    removalIDs = multiSelectedIDs
                    confirmRemoval = true
                    return .handled
                }
                guard let id = highlightedID, list.contains(where: { $0.id == id }) else { return .ignored }
                removalIDs = [id]
                confirmRemoval = true
                return .handled
            }
        }
    }

    private var emptyStateView: some View {
        TiziEmptyStateView(
            L10n.tr("还没有节点"),
            systemImage: "square.3.layers.3d",
            description: L10n.tr("拖入配置文件，或从剪贴板导入节点和订阅链接。")
        ) {
            Button(L10n.tr("从剪贴板导入")) {
                appState.importFromClipboard()
            }
            .buttonStyle(.borderedProminent)

            Button(L10n.tr("添加订阅")) {
                appState.selectedTabRaw = SidebarTab.subscriptions.rawValue
            }
            .buttonStyle(.bordered)
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        var handled = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                handled = true
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    guard let data = item as? Data,
                          let url = URL(dataRepresentation: data, relativeTo: nil),
                          let content = try? String(contentsOf: url, encoding: .utf8)
                    else { return }
                    let defaultName = url.deletingPathExtension().lastPathComponent.nonEmpty
                    Task { @MainActor in
                        appState.importFromText(content, sourceLabel: L10n.tr("拖入文件导入"), defaultName: defaultName)
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                handled = true
                provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
                    let urlStr: String? = (item as? URL)?.absoluteString
                        ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil)?.absoluteString ?? String(data: $0, encoding: .utf8) }
                        ?? (item as? String)
                    guard let urlStr else { return }
                    Task { @MainActor in
                        appState.importFromText(urlStr, sourceLabel: L10n.tr("拖入链接导入"))
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                handled = true
                provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                    let text: String? = (item as? String) ?? (item as? Data).flatMap { String(data: $0, encoding: .utf8) }
                    guard let text else { return }
                    Task { @MainActor in
                        appState.importFromText(text, sourceLabel: L10n.tr("拖入文本导入"))
                    }
                }
            }
        }
        return handled
    }
}

// MARK: - Node Details Popover

struct NodeDetails: View {
    @Environment(AppState.self) private var appState
    let node: ProxyNode

    var body: some View {
        let isTesting = appState.testingNodeIds.contains(node.id)
        let isActive = appState.isUsing(node)
        VStack(alignment: .leading, spacing: 8) {
            Text(appState.nodeTitle(node))
                .font(.headline)
                .lineLimit(2)

            LabeledContent(L10n.tr("协议"), value: node.displayBadge)

            if !appState.settings.hideServerAddress {
                LabeledContent(L10n.tr("服务器"), value: "\(node.server):\(node.port)")
                if let sni = node.sni?.nonEmpty, sni != node.server {
                    LabeledContent("SNI", value: sni)
                }
                if let ip = node.wireguardLocalAddresses.first {
                    LabeledContent(L10n.tr("本地地址"), value: ip)
                }
                if isActive, let exit = appState.exitIPInfo {
                    LabeledContent(L10n.tr("出口 IP"), value: exit.ip)
                }
            }

            if let date = node.lastTestedAt {
                LabeledContent(L10n.tr("上次测速"), value: Formatters.dateTime(date, date: .abbreviated, time: .standard))
            }

            Divider().padding(.top, 2)

            HStack(spacing: 8) {
                Button {
                    appState.testLatency(for: node)
                } label: {
                    HStack(spacing: 4) {
                        if isTesting {
                            ProgressView().controlSize(.mini).scaleEffect(0.75)
                        } else {
                            Image(systemName: "bolt.horizontal")
                        }
                        Text(L10n.tr("测速"))
                    }
                }
                .disabled(isTesting)

                if isActive {
                    Button {
                        appState.refreshExitIP(reportFailure: true)
                    } label: {
                        HStack(spacing: 4) {
                            if appState.isCheckingExitIP {
                                ProgressView().controlSize(.mini).scaleEffect(0.75)
                            } else {
                                Image(systemName: "globe")
                            }
                            Text(L10n.tr("刷新 IP"))
                        }
                    }
                    .disabled(appState.isCheckingExitIP)
                }

                Spacer(minLength: 0)

                Button {
                    if node.protocolType == .wireguard {
                        appState.copyWireGuardConf(for: node)
                    } else {
                        appState.copyShareLink(for: node)
                    }
                } label: {
                    Label(node.protocolType == .wireguard ? L10n.tr("复制配置") : L10n.tr("复制链接"), systemImage: "doc.on.doc")
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .font(.callout)
        .textSelection(.enabled)
    }
}

// MARK: - Native Node Row

private struct NodeRowCard: View {
    let node: ProxyNode
    let isSelected: Bool
    let isMultiSelected: Bool
    let isMultiSelecting: Bool
    let isConnected: Bool
    let isTunActive: Bool
    let isTesting: Bool
    let hideServerAddress: Bool
    let onSelect: () -> Void
    let onDoubleClick: () -> Void
    let onTest: () -> Void
    let onTogglePin: () -> Void
    let onShowQR: () -> Void
    let onDuplicate: () -> Void
    let onEdit: () -> Void
    let onCopyLink: () -> Void
    let onCopyConf: () -> Void
    let onExportConf: () -> Void
    let onDelete: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @State private var showDetails = false
    @State private var lastTapAt: Date?

    private var pinTitle: String { node.isPinned ? L10n.tr("取消收藏") : L10n.tr("收藏") }

    var body: some View {
        let label = RegionFormatter.nodeLabel(node, hidden: hideServerAddress)
        let activeTint: Color = isConnected ? (isTunActive ? .tiziTun : .tiziConnected) : .tiziAccent

        HStack(spacing: 8) {
            HStack(spacing: 12) {
                if isMultiSelecting {
                    Image(systemName: isMultiSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 14))
                        .foregroundStyle(isMultiSelected ? Color.tiziAccent : Color.secondary)
                        .frame(width: 18)
                }

                Group {
                    if let flag = label.flag {
                        Text(flag).font(.system(size: 21))
                    } else {
                        Image(systemName: "globe").font(.title3).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 30)

                VStack(alignment: .leading, spacing: 4) {
                    Text(label.title)
                        .font(.body.weight(isSelected || isConnected ? .semibold : .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    ProtocolBadge(text: node.displayBadge)
                }

                Spacer(minLength: 8)

                if isConnected || isSelected {
                    Label(isConnected ? L10n.tr("使用中") : L10n.tr("已选择"), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(activeTint)
                        .font(.callout.weight(.medium))
                        .fixedSize()
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture {
                let flags = NSEvent.modifierFlags
                if flags.contains(.command) || flags.contains(.shift) {
                    lastTapAt = nil
                    onSelect()
                    return
                }
                let now = Date()
                if let previous = lastTapAt, now.timeIntervalSince(previous) <= NSEvent.doubleClickInterval {
                    lastTapAt = nil
                    onDoubleClick()
                } else {
                    lastTapAt = now
                    onSelect()
                }
            }
            .help(
                L10n.tr(
                    "\(node.title(hidden: hideServerAddress))\n单击选择，双击连接，按住 ⌘ 可多选",
                    "\(node.title(hidden: hideServerAddress))\nClick to select, double-click to connect, hold ⌘ to multi-select"
                )
            )
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAddTraits(isSelected || isMultiSelected ? .isSelected : [])
            .accessibilityAction { onSelect() }
            .accessibilityAction(named: L10n.tr("选择并连接")) { onDoubleClick() }

            LatencyPill(node: node, isTesting: isTesting, onTap: onTest)
                .frame(width: 80, alignment: .trailing)

            Button(action: onTogglePin) {
                Image(systemName: node.isPinned ? "star.fill" : "star")
                    .font(.body)
                    .foregroundStyle(node.isPinned ? Color.orange : Color.secondary)
                    .frame(width: TiziLayout.controlSize, height: TiziLayout.controlSize)
            }
            .help(pinTitle)
            .accessibilityLabel(pinTitle)

            Button { showDetails.toggle() } label: {
                Image(systemName: "info.circle")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .frame(width: TiziLayout.controlSize, height: TiziLayout.controlSize)
            }
            .help(L10n.tr("节点详情"))
            .accessibilityLabel(L10n.tr("节点详情"))
            .popover(isPresented: $showDetails) {
                NodeDetails(node: node)
                    .padding(TiziLayout.sectionGap)
                    .frame(width: 296)
            }

            Menu { actions } label: {
                Image(systemName: "ellipsis")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .frame(width: TiziLayout.controlSize, height: TiziLayout.controlSize)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L10n.tr("更多节点操作"))
            .accessibilityLabel(L10n.tr("更多节点操作"))
        }
        .buttonStyle(HoverHighlightButtonStyle())
        .padding(.horizontal, 12)
        .frame(height: 60)
        .tiziRowSelection(isMultiSelected || isSelected || isConnected, tint: isMultiSelected ? .tiziAccent : activeTint)
        .background {
            if isHovered {
                RoundedRectangle(cornerRadius: TiziLayout.rowRadius, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            }
        }
        .onHover { isHovered = $0 }
        .animation(reduceMotion ? nil : TiziMotion.micro, value: isHovered)
        .animation(reduceMotion ? nil : TiziMotion.micro, value: isSelected)
        .contextMenu { actions }
    }

    @ViewBuilder
    private var actions: some View {
        Button(L10n.tr("设为当前节点"), action: onSelect)
        Button(L10n.tr("选择并连接"), action: onDoubleClick)
        Button(pinTitle, action: onTogglePin)
        Button(L10n.tr("节点详情…")) { showDetails = true }
        Button(L10n.tr("测速"), action: onTest)
        Divider()
        Button(L10n.tr("显示二维码…"), action: onShowQR)
        if node.protocolType == .wireguard {
            Button(L10n.tr("复制 WireGuard 配置 (.conf)"), action: onCopyConf)
            Button(L10n.tr("导出 .conf 文件…"), action: onExportConf)
        }
        Button(L10n.tr("复制分享链接"), action: onCopyLink)
        Button(L10n.tr("复制节点"), action: onDuplicate)
        Button(L10n.tr("编辑节点…"), action: onEdit)
        Divider()
        Button(L10n.tr("删除节点"), role: .destructive, action: onDelete)
    }
}
