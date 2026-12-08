import ClashAppRouterCore
import SwiftUI

struct MainWindowView: View {
    @ObservedObject var controller: RouterController

    enum SidebarSection: String, CaseIterable, Identifiable {
        case rules = "应用分流"
        case subscriptions = "订阅与节点"
        case connections = "实时连接"
        case settings = "设置与还原"

        var id: String { rawValue }
        var icon: String {
            switch self {
            case .rules: return "app.badge.checkmark"
            case .subscriptions: return "globe.asia.australia.fill"
            case .connections: return "waveform.path.ecg"
            case .settings: return "slider.horizontal.3"
            }
        }
    }

    @State private var selectedSection: SidebarSection = .rules
    @State private var showAddAppSheet: Bool = false
    @State private var editingRuleForNodePicker: AppRouteRule?
    @State private var connectionSearch: String = ""
    @State private var onlyManagedConnections: Bool = false
    @State private var showRestoreConfirm: Bool = false
    @State private var hoveredRuleID: String?
    @State private var selectedSubUID: String?
    @State private var nodeSearch: String = ""

    var body: some View {
        HStack(spacing: 0) {
            sidebarView
            Divider()
            detailCanvas
        }
        .background(Color(NSColor.windowBackgroundColor))
        .sheet(isPresented: $showAddAppSheet) {
            AddAppSheet(controller: controller)
        }
        .sheet(item: $editingRuleForNodePicker) { rule in
            NodePickerSheet(
                controller: controller,
                initialSelection: rule.targetProxy
            ) { chosen in
                Task {
                    await controller.updateRuleProxy(id: rule.id, newProxy: chosen)
                }
            }
        }
        .confirmationDialog(
            "确定要还原 Clash Verge 原始配置吗？",
            isPresented: $showRestoreConfirm,
            titleVisibility: .visible
        ) {
            Button("还原并暂停所有应用规则", role: .destructive) {
                Task { await controller.restoreOriginalClashConfig() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("这会移除注入到 clash-verge.yaml 和 profiles/Script.js 中的所有 ClashAppRouter 区块并重载 Clash，你的应用规则列表仍会保留在本地。")
        }
    }

    // MARK: - Sidebar

    private var sidebarView: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                BrandLogoBadge(size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text("ClashAppRouter")
                        .font(.system(size: 13.5, weight: .bold))
                        .lineLimit(1)
                    Text("按应用独立分流")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 16)

            VStack(spacing: 3) {
                ForEach(SidebarSection.allCases) { section in
                    sidebarItem(section)
                }
            }
            .padding(.horizontal, 10)

            Spacer()

            // Bottom Clash Client & Active Subscription Status Card
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(controller.isConnected ? Color(red: 0.12, green: 0.74, blue: 0.40) : Color.red)
                        .frame(width: 7, height: 7)
                    Text(controller.activeClient.displayName)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Spacer()
                    Text(controller.tunEnabled ? "TUN" : "无 TUN")
                        .font(.system(size: 10, weight: .semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            (controller.tunEnabled ? Color.green : Color.orange).opacity(0.15),
                            in: Capsule()
                        )
                        .foregroundStyle(controller.tunEnabled ? Color(red: 0.08, green: 0.56, blue: 0.28) : .orange)
                        .fixedSize(horizontal: true, vertical: false)
                }

                Text(
                    controller.isConnected
                        ? "\(controller.isMetaKernel ? "Mihomo" : "Clash 旧内核") \(controller.mihomoVersion)"
                        : "未连接到控制接口"
                )
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)

                Divider()

                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("当前激活订阅")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                        Text(controller.activeProfileName)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                    }
                    Spacer()
                    let activeSub = controller.subscriptions.first(where: \.isActiveInClash)
                    let isRefreshing = activeSub.map { controller.refreshingSubscriptionUIDs.contains($0.uid) } ?? false
                    Button {
                        Task { await controller.refreshActiveSubscription() }
                    } label: {
                        if isRefreshing {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .buttonStyle(.plain)
                    .frame(width: 26, height: 26)
                    .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .disabled(isRefreshing)
                    .instantTooltip("在线刷新当前 Clash 订阅并同步最新节点", edge: .top)
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color(NSColor.windowBackgroundColor))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.03), radius: 4, y: 1)
            )
            .padding(.horizontal, 12)
            .padding(.bottom, 14)
        }
        .frame(width: 214)
        .background(Color(NSColor.controlBackgroundColor).opacity(0.65))
    }

    private func sidebarItem(_ section: SidebarSection) -> some View {
        let isSelected = selectedSection == section
        let badgeCount: Int? = {
            switch section {
            case .rules: return controller.rules.isEmpty ? nil : controller.rules.count
            case .subscriptions: return controller.subscriptions.isEmpty ? nil : controller.subscriptions.count
            case .connections: return controller.connections.isEmpty ? nil : controller.connections.count
            case .settings: return nil
            }
        }()

        return Button {
            selectedSection = section
        } label: {
            HStack(spacing: 9) {
                Image(systemName: section.icon)
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 18)
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                Text(section.rawValue)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                Spacer()
                if let count = badgeCount {
                    Text("\(count)")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 1)
                        .background(
                            isSelected ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.12),
                            in: Capsule()
                        )
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Detail Canvas

    private var detailCanvas: some View {
        VStack(spacing: 0) {
            if let err = controller.lastError {
                bannerView(text: err, isError: true)
            } else if let msg = controller.lastBannerMessage {
                bannerView(text: msg, isError: false)
            }

            if !controller.killSwitchedRules.isEmpty {
                killSwitchAlertBar
            }

            if controller.isConnected && !controller.isMetaKernel {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(.orange)
                    Text("检测到当前为非 Meta 旧版 Clash 内核，已自动降级为 PROCESS-NAME 规则兼容模式（建议升级 Clash Verge Rev / Mihomo Party / ClashX Meta 以获得完整子进程覆盖）。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.09))
            }

            Group {
                switch selectedSection {
                case .rules:
                    rulesTabView
                case .subscriptions:
                    subscriptionsTabView
                case .connections:
                    connectionsTabView
                case .settings:
                    settingsTabView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(NSColor.windowBackgroundColor))
    }

    private var killSwitchAlertBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.shield.fill")
                .foregroundStyle(.red)
            Text("断网保护生效中：\(controller.killSwitchedRules.map(\.displayName).joined(separator: "、")) 原绑定节点已失效，当前已阻断联网 (REJECT) 防止串 IP。")
                .font(.caption.weight(.medium))
                .foregroundStyle(.red)
            Spacer()
            if let firstAffected = controller.killSwitchedRules.first {
                Button("立即重选节点") {
                    selectedSection = .rules
                    editingRuleForNodePicker = firstAffected
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(Color.red.opacity(0.09))
    }

    private func bannerView(text: String, isError: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: isError ? "xmark.octagon.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? .red : Color.accentColor)
            Text(text)
                .font(.caption.weight(.medium))
                .foregroundStyle(isError ? .red : .primary)
            Spacer()
            Button {
                if isError { controller.lastError = nil } else { controller.lastBannerMessage = nil }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background((isError ? Color.red : Color.accentColor).opacity(0.08))
    }

    // MARK: - 1. App Rules View

    private var rulesTabView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("应用分流规则")
                        .font(.system(size: 18, weight: .bold))
                    Text("每个应用独立绑定专属地区节点，电脑其余流量照常按 Clash 规则走")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()

                if controller.isApplying {
                    ProgressView().controlSize(.small)
                }

                toolbarSecondaryButton(
                    title: controller.isTestingDelays ? "测速中" : "节点测速",
                    icon: "speedometer",
                    disabled: controller.isTestingDelays || !controller.isConnected,
                    tooltip: "批量测试当前订阅所有节点的延迟"
                ) {
                    Task { await controller.testAllLeafNodeDelays() }
                }

                toolbarSecondaryButton(
                    title: "重新同步",
                    icon: "arrow.triangle.2.circlepath",
                    disabled: controller.isApplying || !controller.isConnected,
                    tooltip: "强制将规则重新写入 Clash Verge 配置并热重载"
                ) {
                    Task { await controller.persistAndSyncAllRules() }
                }

                Button {
                    showAddAppSheet = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .bold))
                        Text("添加应用")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.accentColor)
                    )
                }
                .buttonStyle(.plain)
                .instantTooltip("为新的 macOS 应用或 CLI 工具绑定专属节点", edge: .bottom)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)

            Divider()

            if controller.rules.isEmpty {
                VStack(spacing: 14) {
                    BrandLogoBadge(size: 54)
                    Text("还没有托管任何 AI 应用")
                        .font(.title3.weight(.semibold))
                    Text("点击右上角「添加应用」，为 Claude、Cursor、Antigravity 或命令行工具单独指定国家/地区节点，支持从 Clash 中任意订阅跨订阅选节点。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 460)
                    Button("添加第一个应用") {
                        showAddAppSheet = true
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(controller.rules) { rule in
                            ruleCard(rule)
                                .zIndex(hoveredRuleID == rule.id ? 50 : 1)
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 26)
                    .padding(.bottom, 22)
                }
            }
        }
    }

    private func toolbarSecondaryButton(
        title: String,
        icon: String,
        disabled: Bool,
        tooltip: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .medium))
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
            }
            .foregroundStyle(disabled ? Color.secondary : Color.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(NSColor.controlBackgroundColor))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(Color.primary.opacity(0.10), lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .instantTooltip(tooltip, edge: .bottom)
    }

    private func ruleCard(_ rule: AppRouteRule) -> some View {
        let status = controller.statusByRuleId[rule.id] ?? (rule.isEnabled ? .notSynced : .disabled)
        let activeConns = controller.activeConnectionCount(for: rule)
        let boundNode = controller.selectableProxies.first(where: { $0.name == rule.targetProxy })
            ?? controller.proxies[rule.targetProxy]
        let isHovered = hoveredRuleID == rule.id

        return VStack(alignment: .leading, spacing: 11) {
            // Row 1: App identity + status badges + right action controls
            HStack(spacing: 12) {
                AppIconView(path: rule.matchValue, matchMode: rule.matchMode, size: 38)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(rule.displayName)
                            .font(.system(size: 15, weight: .semibold))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)

                        RuleStatusBadge(status: status)

                        if activeConns > 0 {
                            Text("活跃连接 \(activeConns)")
                                .font(.system(size: 11, weight: .medium).monospacedDigit())
                                .lineLimit(1)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.11), in: Capsule())
                                .foregroundStyle(Color.accentColor)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }

                    Text(rule.matchValue)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 10)

                // Right action icons + master switch
                HStack(spacing: 6) {
                    iconActionButton(
                        systemImage: rule.killSwitchOnMissing ? "shield.lefthalf.filled" : "shield.slash",
                        tint: rule.killSwitchOnMissing ? Color.accentColor : Color.secondary,
                        isActive: rule.killSwitchOnMissing,
                        tooltip: rule.killSwitchOnMissing
                            ? "断网保护（已开启）：原节点失效时自动阻断该应用联网 (REJECT) 防止串 IP，点击关闭"
                            : "断网保护（已关闭）：原节点失效时不会自动断网，点击开启"
                    ) {
                        Task { await controller.updateRuleKillSwitch(id: rule.id, enabled: !rule.killSwitchOnMissing) }
                    }

                    iconActionButton(
                        systemImage: "scissors",
                        tint: .primary,
                        isActive: false,
                        tooltip: "断开旧连接：立即关闭该应用当前所有活跃连接，强制以新节点重连"
                    ) {
                        Task { await controller.closeConnectionsForRule(id: rule.id) }
                    }

                    iconActionButton(
                        systemImage: "trash",
                        tint: .red,
                        isActive: false,
                        tooltip: "删除该应用的分流规则"
                    ) {
                        Task { await controller.removeRule(id: rule.id) }
                    }

                    StatusSwitch(
                        isOn: Binding(
                            get: { rule.isEnabled },
                            set: { val in
                                Task { await controller.toggleRule(id: rule.id, enabled: val) }
                            }
                        ),
                        scale: 0.95
                    )
                    .padding(.leading, 4)
                    .instantTooltip(rule.isEnabled ? "分流已启用（点击暂停，恢复走 Clash 默认规则）" : "分流已暂停（点击启用独立分流）")
                }
                .fixedSize(horizontal: true, vertical: false)
            }

            // Row 2: Dedicated full-width Proxy Route Bar (node name always clearly readable)
            HStack(spacing: 10) {
                Button {
                    editingRuleForNodePicker = rule
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.triangle.branch")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.accentColor)

                        if let subName = boundNode?.subscriptionName {
                            Text(subName)
                                .font(.system(size: 10.5, weight: .semibold))
                                .lineLimit(1)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(
                                    (boundNode?.isFromExternalSubscription == true ? Color.purple : Color.accentColor).opacity(0.11),
                                    in: Capsule()
                                )
                                .foregroundStyle(boundNode?.isFromExternalSubscription == true ? .purple : Color.accentColor)
                                .fixedSize(horizontal: true, vertical: false)
                        }

                        Text(rule.targetProxy)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Spacer(minLength: 8)

                        Text("切换节点")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color(NSColor.windowBackgroundColor))
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .stroke(Color.primary.opacity(0.09), lineWidth: 1)
                            )
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .instantTooltip("点击切换代理节点（支持查看和跨订阅选择所有节点）", edge: .bottom)

                if let ms = boundNode?.delayMs {
                    Button {
                        Task { await controller.testDelay(for: rule.targetProxy) }
                    } label: {
                        DelayBadge(delayMs: ms)
                    }
                    .buttonStyle(.plain)
                    .instantTooltip("当前节点延迟，点击重新测速", edge: .bottom)
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color(NSColor.controlBackgroundColor))
                .shadow(color: .black.opacity(isHovered ? 0.07 : 0.025), radius: isHovered ? 10 : 4, y: 2)
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke(
                            status.isKillSwitched
                                ? Color.red.opacity(0.65)
                                : (isHovered ? Color.accentColor.opacity(0.38) : Color.primary.opacity(0.08)),
                            lineWidth: 1
                        )
                )
        )
        .onHover { hovering in
            if hovering {
                hoveredRuleID = rule.id
            } else if hoveredRuleID == rule.id {
                hoveredRuleID = nil
            }
        }
    }

    private func iconActionButton(
        systemImage: String,
        tint: Color,
        isActive: Bool,
        tooltip: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 30, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isActive ? tint.opacity(0.12) : Color.primary.opacity(0.045))
                )
        }
        .buttonStyle(.plain)
        .instantTooltip(tooltip, edge: .top)
    }

    // MARK: - 2. Subscriptions & Nodes View

    private var subscriptionsTabView: some View {
        let activeSub = controller.subscriptions.first(where: { $0.uid == selectedSubUID })
            ?? controller.subscriptions.first

        return VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Clash 订阅与节点库")
                        .font(.system(size: 18, weight: .bold))
                    Text("已自动读取 \(controller.activeClient.displayName) 中的全部 \(controller.subscriptions.count) 个订阅，可在任意应用规则中跨订阅选用节点")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                toolbarSecondaryButton(
                    title: "重新读取本地",
                    icon: "folder.badge.gearshape",
                    disabled: false,
                    tooltip: "重新扫描 Clash Verge 的 profiles.yaml 与订阅文件"
                ) {
                    Task { await controller.refreshAll() }
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)

            Divider()

            if controller.subscriptions.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "tray")
                        .font(.system(size: 36))
                        .foregroundStyle(.secondary)
                    Text("未读取到任何 Clash 订阅")
                        .font(.headline)
                    Text("请确认 Clash Verge Rev 数据目录路径正确。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 0) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(controller.subscriptions) { sub in
                                subscriptionCard(sub, isSelected: activeSub?.uid == sub.uid)
                            }
                        }
                        .padding(.horizontal, 22)
                        .padding(.vertical, 14)
                    }

                    Divider()

                    if let sub = activeSub {
                        let filtered = sub.nodes.filter { entry in
                            !entry.isInfoNode && (
                                nodeSearch.isEmpty || entry.name.localizedCaseInsensitiveContains(nodeSearch)
                            )
                        }

                        VStack(spacing: 0) {
                            HStack(spacing: 10) {
                                Text("\(sub.name) 的节点 (\(filtered.count))")
                                    .font(.headline)
                                if !sub.isActiveInClash {
                                    Text("跨订阅可用 · 绑定到应用时将自动注入")
                                        .font(.caption)
                                        .lineLimit(1)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Color.purple.opacity(0.12), in: Capsule())
                                        .foregroundStyle(.purple)
                                        .fixedSize(horizontal: true, vertical: false)
                                }
                                Spacer()
                                TextField("搜索此订阅节点...", text: $nodeSearch)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 220)
                            }
                            .padding(.horizontal, 22)
                            .padding(.vertical, 10)

                            List(filtered) { entry in
                                let liveNode = controller.proxies[entry.name]
                                HStack(spacing: 10) {
                                    Text(entry.region.rawValue)
                                        .font(.caption)
                                        .frame(width: 82, alignment: .leading)
                                    Text(entry.name)
                                        .font(.system(size: 13, weight: .medium))
                                    Spacer()
                                    Text(entry.type.uppercased())
                                        .font(.caption2)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                                        .foregroundStyle(.secondary)
                                    DelayBadge(delayMs: liveNode?.delayMs)
                                }
                                .padding(.vertical, 2)
                            }
                            .listStyle(.inset)
                        }
                    }
                }
            }
        }
    }

    private func subscriptionCard(_ sub: ClashSubscription, isSelected: Bool) -> some View {
        let isRefreshing = controller.refreshingSubscriptionUIDs.contains(sub.uid)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(sub.name)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                if sub.isActiveInClash {
                    Text("当前激活")
                        .font(.system(size: 10, weight: .semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.green.opacity(0.16), in: Capsule())
                        .foregroundStyle(Color(red: 0.08, green: 0.56, blue: 0.28))
                        .fixedSize(horizontal: true, vertical: false)
                }
                Spacer()
                if sub.url != nil {
                    Button {
                        Task { await controller.refreshRemoteSubscription(sub) }
                    } label: {
                        if isRefreshing {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .buttonStyle(.plain)
                    .frame(width: 26, height: 26)
                    .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .disabled(isRefreshing)
                    .instantTooltip("在线拉取「\(sub.name)」最新订阅节点", edge: .bottom)
                }
            }

            HStack {
                Text("\(sub.nonInfoNodeCount) 个节点")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if let traffic = sub.formattedTrafficSummary {
                    Text(traffic)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if sub.totalBytes > 0 {
                ProgressView(value: sub.usageFraction)
                    .tint(sub.usageFraction > 0.85 ? .orange : Color.accentColor)
            }
        }
        .padding(14)
        .frame(width: 264)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(NSColor.controlBackgroundColor))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(isSelected ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: isSelected ? 1.5 : 1)
                )
        )
        .contentShape(Rectangle())
        .onTapGesture {
            selectedSubUID = sub.uid
        }
    }

    // MARK: - 3. Live Connections View

    private var connectionsTabView: some View {
        let filtered = controller.connections.filter { conn in
            if onlyManagedConnections {
                let matched = controller.rules.contains { $0.isEnabled && $0.matches(process: conn.process, processPath: conn.processPath) }
                if !matched { return false }
            }
            if !connectionSearch.isEmpty {
                let q = connectionSearch
                return conn.process.localizedCaseInsensitiveContains(q)
                    || conn.processPath.localizedCaseInsensitiveContains(q)
                    || conn.displayDestination.localizedCaseInsensitiveContains(q)
                    || conn.effectiveProxyChain.localizedCaseInsensitiveContains(q)
            }
            return true
        }

        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("实时连接监控")
                        .font(.system(size: 18, weight: .bold))
                    Text("实时核验每个软件当前命中的规则与实际出口链路")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                TextField("搜索进程、域名、出口节点...", text: $connectionSearch)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
                Toggle("仅看托管应用", isOn: $onlyManagedConnections)
                    .toggleStyle(.checkbox)
                Text("共 \(filtered.count) 条")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)

            Divider()

            List(filtered) { conn in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(conn.process.isEmpty ? "(未知进程)" : conn.process)
                                .font(.subheadline.weight(.medium))
                            Text(conn.network.uppercased())
                                .font(.caption2)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                            Text(conn.displayDestination)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if !conn.processPath.isEmpty {
                            Text(conn.processPath)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 2) {
                        Text(conn.effectiveProxyChain)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(conn.chains.contains("REJECT") ? .red : (conn.chains.contains("DIRECT") ? .secondary : Color.accentColor))
                        Text("规则: \(conn.rule) \(conn.rulePayload)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Button {
                        Task { await controller.closeConnection(id: conn.id) }
                    } label: {
                        Image(systemName: "xmark.circle")
                    }
                    .buttonStyle(.borderless)
                    .instantTooltip("断开此连接")
                }
                .padding(.vertical, 2)
            }
            .listStyle(.inset)
        }
    }

    // MARK: - 4. Settings View

    private var settingsTabView: some View {
        Form {
            Section("Clash 客户端兼容与切换") {
                Picker(
                    "适配模式",
                    selection: Binding(
                        get: { controller.settings.clientKind },
                        set: { kind in
                            Task { await controller.switchClientKind(kind) }
                        }
                    )
                ) {
                    ForEach(ClashClientKind.allCases) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }

                HStack {
                    Text("当前生效客户端")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(controller.activeClient.displayName) · \(controller.activeClient.endpoint.displayDescription)")
                        .font(.caption.monospaced())
                        .lineLimit(1)
                }

                if !controller.detectedClients.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("本机已检测到的 Clash 客户端 (\(controller.detectedClients.count))")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("重新扫描") {
                                Task { await controller.rescanClients() }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        ForEach(controller.detectedClients) { item in
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(item.isRunning ? Color.green : Color.secondary.opacity(0.4))
                                    .frame(width: 7, height: 7)
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 6) {
                                        Text(item.displayName)
                                            .font(.subheadline.weight(.medium))
                                        if item.isRunning {
                                            Text("运行中")
                                                .font(.caption2)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(Color.green.opacity(0.14), in: Capsule())
                                                .foregroundStyle(Color(red: 0.08, green: 0.56, blue: 0.28))
                                        }
                                        if item.id == controller.activeClient.id {
                                            Text("当前使用")
                                                .font(.caption2)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(Color.accentColor.opacity(0.14), in: Capsule())
                                                .foregroundStyle(Color.accentColor)
                                        }
                                    }
                                    Text(item.endpoint.displayDescription)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if item.id != controller.activeClient.id {
                                    Button("切换到此客户端") {
                                        Task { await controller.switchClientKind(item.kind) }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }

                if controller.settings.clientKind == .custom {
                    Picker(
                        "控制接口类型",
                        selection: Binding(
                            get: { controller.settings.customEndpointMode },
                            set: { mode in
                                var s = controller.settings
                                s.customEndpointMode = mode
                                Task { await controller.updateSettings(s, triggerSync: false); await controller.rescanClients() }
                            }
                        )
                    ) {
                        ForEach(CustomEndpointMode.allCases) { m in
                            Text(m.displayTitle).tag(m)
                        }
                    }

                    if controller.settings.customEndpointMode == .http {
                        TextField(
                            "External Controller 地址 (如 http://127.0.0.1:9090)",
                            text: Binding(
                                get: { controller.settings.customHTTPBaseURL },
                                set: { val in
                                    var s = controller.settings
                                    s.customHTTPBaseURL = val
                                    Task { await controller.updateSettings(s, triggerSync: false) }
                                }
                            )
                        )
                        SecureField(
                            "Secret (未设置可留空)",
                            text: Binding(
                                get: { controller.settings.customSecret },
                                set: { val in
                                    var s = controller.settings
                                    s.customSecret = val
                                    Task { await controller.updateSettings(s, triggerSync: false) }
                                }
                            )
                        )
                    } else {
                        TextField(
                            "Unix Socket 路径",
                            text: Binding(
                                get: { controller.settings.mihomoSocketPath },
                                set: { val in
                                    var s = controller.settings
                                    s.mihomoSocketPath = val
                                    Task { await controller.updateSettings(s, triggerSync: false) }
                                }
                            )
                        )
                    }

                    TextField(
                        "活跃配置 YAML 路径",
                        text: Binding(
                            get: { controller.settings.customActiveConfigPath },
                            set: { val in
                                var s = controller.settings
                                s.customActiveConfigPath = val
                                Task { await controller.updateSettings(s, triggerSync: false) }
                            }
                        )
                    )
                    TextField(
                        "订阅目录路径 (可选)",
                        text: Binding(
                            get: { controller.settings.customProfilesDir },
                            set: { val in
                                var s = controller.settings
                                s.customProfilesDir = val
                                Task { await controller.updateSettings(s, triggerSync: false) }
                            }
                        )
                    )
                    Button("应用自定义连接并检测") {
                        Task { await controller.rescanClients() }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }

            Section("分流与防串号策略") {
                Toggle(
                    "新规则默认开启断网保护 (节点消失自动切为 REJECT)",
                    isOn: Binding(
                        get: { controller.settings.defaultKillSwitchOnMissing },
                        set: { val in
                            var s = controller.settings
                            s.defaultKillSwitchOnMissing = val
                            Task { await controller.updateSettings(s) }
                        }
                    )
                )
                Toggle(
                    "切换节点时自动断开该应用旧连接",
                    isOn: Binding(
                        get: { controller.settings.closeOldConnectionsOnSwitch },
                        set: { val in
                            var s = controller.settings
                            s.closeOldConnectionsOnSwitch = val
                            Task { await controller.updateSettings(s) }
                        }
                    )
                )
                Toggle(
                    "本机回环与局域网地址直连保护 (避免 OAuth 回调 / 内网被劫持)",
                    isOn: Binding(
                        get: { controller.settings.bypassLocalAndLAN },
                        set: { val in
                            var s = controller.settings
                            s.bypassLocalAndLAN = val
                            Task { await controller.updateSettings(s) }
                        }
                    )
                )
            }

            Section("当前生效路径") {
                LabeledContent("配置文件", value: controller.activeClient.activeConfigPath)
                LabeledContent("控制接口", value: controller.activeClient.endpoint.displayDescription)
                if let script = controller.activeClient.scriptJSPath {
                    LabeledContent("持久化覆写脚本", value: script)
                }
                LabeledContent("本地规则文件", value: controller.store.storeFileURL.path)
            }

            Section("恢复") {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("还原 \(controller.activeClient.displayName) 原始配置")
                            .font(.subheadline.weight(.medium))
                        Text("移除所有注入到配置文件中的分流区块，并重载内核。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("一键还原", role: .destructive) {
                        showRestoreConfirm = true
                    }
                    .disabled(controller.isApplying)
                }
            }
        }
        .formStyle(.grouped)
    }
}
