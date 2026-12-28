import SwiftUI
import TiziCore

struct SubscriptionsView: View {
    @Environment(AppState.self) private var appState
    @State private var showingEditor = false
    @State private var editingSubscription: SubscriptionItem?
    @State private var deletingSubscription: SubscriptionItem?

    private var deleteAlertPresented: Binding<Bool> {
        Binding(
            get: { deletingSubscription != nil },
            set: { if !$0 { deletingSubscription = nil } }
        )
    }

    var body: some View {
        Group {
            if appState.subscriptions.isEmpty {
                TiziEmptyStateView(
                    L10n.tr("暂无订阅"),
                    systemImage: "antenna.radiowaves.left.and.right",
                    description: L10n.tr("添加订阅链接后，可一键同步节点列表并查看流量用量与到期时间。")
                ) {
                    Button(L10n.tr("添加订阅")) {
                        editingSubscription = nil
                        showingEditor = true
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(appState.subscriptions) { sub in
                            SubscriptionCard(
                                subscription: sub,
                                isUpdating: appState.updatingSubIds.contains(sub.id),
                                hideServerAddress: appState.settings.hideServerAddress,
                                onOpenNodes: {
                                    appState.nodesSelectedGroupId = sub.id
                                    appState.selectedTabRaw = SidebarTab.nodes.rawValue
                                },
                                onUpdate: {
                                    Task { await appState.updateSubscription(sub) }
                                },
                                onEdit: {
                                    editingSubscription = sub
                                    showingEditor = true
                                },
                                onCopyURL: {
                                    appState.copyToClipboard(sub.url, toastText: L10n.tr("已复制订阅链接"))
                                },
                                onDelete: {
                                    deletingSubscription = sub
                                }
                            )
                        }

                        HStack(spacing: 6) {
                            Image(systemName: "clock.arrow.2.circlepath")
                                .font(.caption)
                            Text(
                                appState.settings.subscriptionAutoUpdate == .off
                                    ? L10n.tr("自动更新已关闭")
                                    : L10n.tr(
                                        "自动更新：\(appState.settings.subscriptionAutoUpdate.title)",
                                        "Auto-Update: \(appState.settings.subscriptionAutoUpdate.title)"
                                    )
                            )
                            Spacer()
                            let subCount = appState.subscriptions.count
                            Text(L10n.tr("共 \(subCount) 个订阅", "\(subCount) \(subCount == 1 ? "subscription" : "subscriptions")"))
                                .monospacedDigit()
                        }
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.top, 4)
                    }
                    .frame(maxWidth: 780)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity)
                }
                .tiziSoftScrollEdge()
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if !appState.subscriptions.isEmpty {
                    Menu {
                        Picker(L10n.tr("自动更新"), selection: Binding(
                            get: { appState.settings.subscriptionAutoUpdate },
                            set: {
                                appState.settings.subscriptionAutoUpdate = $0
                                appState.saveSettings()
                            }
                        )) {
                            ForEach(SubscriptionAutoUpdateInterval.allCases) { interval in
                                Text(interval.title).tag(interval)
                            }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        Label(
                            appState.settings.subscriptionAutoUpdate == .off
                                ? L10n.tr("自动更新：关")
                                : appState.settings.subscriptionAutoUpdate.title,
                            systemImage: "clock.arrow.2.circlepath"
                        )
                    }
                    .help(L10n.tr("设置订阅自动更新频率"))

                    if appState.subscriptions.count > 1 {
                        Button {
                            appState.updateAllSubscriptions()
                        } label: {
                            Label(L10n.tr("全部更新"), systemImage: "arrow.clockwise")
                        }
                        .disabled(!appState.updatingSubIds.isEmpty)
                        .help(L10n.tr("更新所有订阅"))
                    }
                }

                Button {
                    editingSubscription = nil
                    showingEditor = true
                } label: {
                    Label(L10n.tr("添加订阅"), systemImage: "plus")
                }
                .help(L10n.tr("添加新的订阅链接"))
            }
        }
        .sheet(isPresented: $showingEditor) {
            SubscriptionEditorSheet(
                existing: editingSubscription,
                isUpdating: editingSubscription.map { appState.updatingSubIds.contains($0.id) } ?? false
            ) { name, url, ua in
                if let existing = editingSubscription {
                    appState.editSubscription(existing.id, name: name, url: url, userAgent: ua)
                } else {
                    appState.addSubscription(name: name, url: url, userAgent: ua)
                }
            }
        }
        .alert(
            deletingSubscription.map {
                L10n.tr("删除订阅「\($0.name)」及其节点？", "Delete subscription “\($0.name)” and its nodes?")
            } ?? L10n.tr("删除订阅？"),
            isPresented: deleteAlertPresented,
            presenting: deletingSubscription
        ) { sub in
            Button(L10n.tr("取消"), role: .cancel) {}
            Button(L10n.tr("删除"), role: .destructive) {
                appState.deleteSubscription(sub)
            }
        } message: { sub in
            let ids = Set(appState.nodes.filter { $0.subscriptionId == sub.id }.map(\.id))
            Text(ids.isEmpty ? L10n.tr("此操作无法撤销。") : appState.removalMessage(for: ids))
        }
    }
}

// MARK: - Native Subscription Editor Sheet

private struct SubscriptionEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let existing: SubscriptionItem?
    let isUpdating: Bool
    let onSave: (String, String, String) -> Void

    @State private var name: String
    @State private var url: String
    @State private var userAgent: String

    init(
        existing: SubscriptionItem?,
        isUpdating: Bool,
        onSave: @escaping (String, String, String) -> Void
    ) {
        self.existing = existing
        self.isUpdating = isUpdating
        self.onSave = onSave
        _name = State(initialValue: existing?.name ?? "")
        _url = State(initialValue: existing?.url ?? "")
        _userAgent = State(initialValue: existing?.userAgent ?? "")
    }

    private var validURL: Bool {
        guard let parsed = URL(string: url.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = parsed.scheme?.lowercased() else { return false }
        return ["http", "https"].contains(scheme) && parsed.host?.nonEmpty != nil
    }

    private var validationHint: String? {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !validURL else { return nil }
        return L10n.tr("请输入有效的 http:// 或 https:// 订阅地址")
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(existing == nil ? L10n.tr("添加订阅") : L10n.tr("编辑订阅"))
                    .font(.title3.weight(.semibold))
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            Form {
                TextField(L10n.tr("名称"), text: $name, prompt: Text(L10n.tr("例如：主力机场")))
                TextField(L10n.tr("订阅地址"), text: $url, prompt: Text("https://..."))
                TextField(L10n.tr("User-Agent（可选）"), text: $userAgent, prompt: Text(L10n.tr("留空使用默认 User-Agent")))
            }
            .formStyle(.grouped)
            .frame(height: 158)

            Divider()

            HStack {
                if let hint = validationHint {
                    Label(hint, systemImage: "info.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Spacer()
                Button(L10n.tr("取消")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(existing == nil ? L10n.tr("添加并拉取") : L10n.tr("保存并更新")) {
                    onSave(name, url, userAgent)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!validURL || isUpdating)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(width: 460)
    }
}

// MARK: - Subscription Card

private struct SubscriptionCard: View {
    let subscription: SubscriptionItem
    let isUpdating: Bool
    let hideServerAddress: Bool
    let onOpenNodes: () -> Void
    let onUpdate: () -> Void
    let onEdit: () -> Void
    let onCopyURL: () -> Void
    let onDelete: () -> Void

    private var maskedHost: String {
        if hideServerAddress {
            return L10n.tr("已隐藏订阅地址")
        }
        if let url = URL(string: subscription.url), let host = url.host {
            let scheme = url.scheme ?? "https"
            let path = url.path.isEmpty || url.path == "/" ? "" : url.path
            let suffix = url.query == nil ? "" : "?…"
            return "\(scheme)://\(host)\(path)\(suffix)"
        }
        return subscription.url
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .center, spacing: 12) {
                SettingsIconBadge(
                    symbol: "antenna.radiowaves.left.and.right",
                    color: .tiziAccent,
                    size: 38
                )

                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .center, spacing: 8) {
                        Text(subscription.name)
                            .font(.system(size: 15, weight: .semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(subscription.name)

                        Button(action: onOpenNodes) {
                            let nodeCount = subscription.nodeCount
                            HStack(alignment: .center, spacing: 3) {
                                Text(L10n.tr("\(nodeCount) 个节点", "\(nodeCount) \(nodeCount == 1 ? "node" : "nodes")"))
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9, weight: .semibold))
                            }
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Color.tiziAccent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.tiziAccent.opacity(0.11), in: Capsule())
                        }
                        .buttonStyle(HoverHighlightButtonStyle(radius: 10))
                        .fixedSize()
                        .accessibilityLabel(L10n.tr("\(subscription.nodeCount) 个节点", "\(subscription.nodeCount) \(subscription.nodeCount == 1 ? "node" : "nodes")"))
                        .help(L10n.tr("在节点列表中筛选此订阅的节点"))
                    }

                    HStack(spacing: 7) {
                        Text(maskedHost)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .layoutPriority(1)
                        Text("·")
                        if let updated = subscription.lastUpdated {
                            let time = updated.formatted(date: .abbreviated, time: .shortened)
                            Text(L10n.tr("更新于 \(time)", "Updated \(time)"))
                                .fixedSize()
                        } else {
                            Text(L10n.tr("尚未更新"))
                                .fixedSize()
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    if let error = subscription.lastUpdateError {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .lineLimit(2)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else if let added = subscription.addedCount, let removed = subscription.removedCount {
                        Text(
                            added == 0 && removed == 0
                                ? L10n.tr("节点无变化")
                                : L10n.tr("新增 \(added) · 移除 \(removed)", "Added \(added) · Removed \(removed)")
                        )
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 8)

                HStack(spacing: 6) {
                    Button(action: onUpdate) {
                        HStack(spacing: 5) {
                            if isUpdating {
                                ProgressView()
                                    .controlSize(.mini)
                                    .scaleEffect(0.75)
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                            Text(isUpdating ? L10n.tr("更新中") : L10n.tr("更新"))
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .disabled(isUpdating)

                    Menu {
                        Button(L10n.tr("查看所属节点"), action: onOpenNodes)
                        Divider()
                        Button(L10n.tr("编辑订阅…"), action: onEdit)
                            .disabled(isUpdating)
                        Button(L10n.tr("复制订阅链接"), action: onCopyURL)
                        Divider()
                        Button(L10n.tr("删除订阅及节点"), role: .destructive, action: onDelete)
                            .disabled(isUpdating)
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel(L10n.tr("更多订阅操作"))
                    .help(L10n.tr("更多订阅操作"))
                }
            }

            if let usage = subscription.usageInfo, usage.totalBytes > 0 {
                let fraction = usage.usageFraction
                let percent = Int((fraction * 100).rounded())
                let remainingBytes = max(Int64(0), usage.totalBytes - usage.usedBytes)
                let barTint: Color = fraction >= 0.90 ? .red : fraction >= 0.75 ? .orange : .tiziAccent
                VStack(alignment: .leading, spacing: 5) {
                    ProgressView(value: fraction)
                        .progressViewStyle(.linear)
                        .tint(barTint)

                    HStack(spacing: 8) {
                        Text(
                            L10n.tr(
                                "已用 \(Formatters.bytes(usage.usedBytes)) / \(Formatters.bytes(usage.totalBytes))（\(percent)%）",
                                "Used \(Formatters.bytes(usage.usedBytes)) / \(Formatters.bytes(usage.totalBytes)) (\(percent)%)"
                            )
                        )
                        Spacer(minLength: 8)
                        HStack(spacing: 6) {
                            Text(L10n.tr("剩余 \(Formatters.bytes(remainingBytes))", "Remaining \(Formatters.bytes(remainingBytes))"))
                            if let days = usage.remainingDays {
                                Text("·")
                                Text(days > 0 ? L10n.tr("\(days) 天", "\(days)d") : L10n.tr("已到期"))
                                    .foregroundStyle(days <= 5 ? Color.orange : Color.secondary)
                            }
                        }
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                .padding(.leading, 52)
            }
        }
        .padding(18)
        .tiziInsetGroup()
    }
}
