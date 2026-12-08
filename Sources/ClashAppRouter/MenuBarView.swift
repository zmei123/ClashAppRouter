import ClashAppRouterCore
import SwiftUI

struct MenuBarView: View {
    @ObservedObject var controller: RouterController
    let onOpenMainWindow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerSection
            Divider()

            if !controller.killSwitchedRules.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.shield.fill")
                        .foregroundStyle(.red)
                    Text("\(controller.killSwitchedRules.count) 个应用触发断网保护，请重选节点")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.red)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            }

            if controller.rules.isEmpty {
                VStack(spacing: 8) {
                    Text("尚未添加任何分流应用")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("打开主窗口添加应用") {
                        onOpenMainWindow()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
            } else {
                let rowHeight: CGFloat = 78
                let contentHeight = min(CGFloat(controller.rules.count) * rowHeight, 320)
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(controller.rules) { rule in
                            menuRuleRow(rule)
                        }
                    }
                }
                .frame(height: contentHeight)
            }

            Divider()

            HStack(spacing: 8) {
                Button {
                    onOpenMainWindow()
                } label: {
                    Label("打开主窗口", systemImage: "macwindow")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    Task { await controller.refreshActiveSubscription() }
                } label: {
                    Label("刷新订阅", systemImage: "arrow.clockwise")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button("退出") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .font(.caption)
            }
        }
        .padding(14)
        .frame(width: 370)
        .background(Color(NSColor.windowBackgroundColor))
    }

    private var headerSection: some View {
        HStack(spacing: 10) {
            BrandLogoBadge(size: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("ClashAppRouter")
                        .font(.system(size: 13.5, weight: .bold))
                    Circle()
                        .fill(controller.isConnected ? Color(red: 0.12, green: 0.74, blue: 0.40) : Color.red)
                        .frame(width: 7, height: 7)
                    if controller.isApplying {
                        ProgressView().controlSize(.mini)
                    }
                }
                Text(
                    controller.isConnected
                        ? "\(controller.activeClient.displayName) · \(controller.activeProfileName) (\(controller.subscriptions.count) 订阅)"
                        : "未连接 \(controller.activeClient.displayName)"
                )
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer()
        }
    }

    private func menuRuleRow(_ rule: AppRouteRule) -> some View {
        let status = controller.statusByRuleId[rule.id] ?? (rule.isEnabled ? .notSynced : .disabled)
        let activeConns = controller.activeConnectionCount(for: rule)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                AppIconView(path: rule.matchValue, matchMode: rule.matchMode, size: 24)

                Text(rule.displayName)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)

                if activeConns > 0 {
                    Text("\(activeConns)")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                        .fixedSize(horizontal: true, vertical: false)
                }

                Spacer(minLength: 4)

                StatusSwitch(
                    isOn: Binding(
                        get: { rule.isEnabled },
                        set: { val in
                            Task { await controller.toggleRule(id: rule.id, enabled: val) }
                        }
                    ),
                    scale: 0.88
                )
            }

            HStack(spacing: 6) {
                if status.isKillSwitched {
                    Text("断网保护中 (原节点失效)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.red)
                        .lineLimit(1)
                } else {
                    Text(rule.targetProxy)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Menu {
                    ForEach(quickMenuRegions, id: \.0) { label, items in
                        if !items.isEmpty {
                            Menu(label) {
                                ForEach(items) { node in
                                    Button {
                                        Task {
                                            await controller.updateRuleProxy(id: rule.id, newProxy: node.name)
                                        }
                                    } label: {
                                        HStack {
                                            Text(node.name)
                                            if rule.targetProxy == node.name {
                                                Image(systemName: "checkmark")
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    Divider()
                    Button("DIRECT (直连)") {
                        Task { await controller.updateRuleProxy(id: rule.id, newProxy: "DIRECT") }
                    }
                    Button("REJECT (阻断联网)") {
                        Task { await controller.updateRuleProxy(id: rule.id, newProxy: "REJECT") }
                    }
                } label: {
                    Text("切节点")
                        .font(.system(size: 11, weight: .medium))
                }
                .menuStyle(.borderedButton)
                .controlSize(.small)
                .fixedSize()
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(NSColor.controlBackgroundColor))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(status.isKillSwitched ? Color.red.opacity(0.5) : Color.primary.opacity(0.07), lineWidth: 1)
                )
        )
    }

    private var quickMenuRegions: [(String, [ProxyNode])] {
        let candidates = controller.selectableProxies.filter { !$0.isSpecial && !$0.isInfoNode }
        let orderedRegions: [ProxyRegion] = [.groups, .us, .jp, .sg, .hk, .tw, .uk, .kr, .de, .ca, .fr, .au, .other]
        return orderedRegions.map { region in
            (region.rawValue, candidates.filter { $0.region == region })
        }
    }
}
