import ClashAppRouterCore
import SwiftUI

struct NodePickerSheet: View {
    @ObservedObject var controller: RouterController
    let initialSelection: String
    let onSelect: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var searchText: String = ""
    @State private var selectedSubscriptionFilter: String = "__ALL__"
    @State private var selectedRegion: ProxyRegion = .all
    @State private var hideInfoNodes: Bool = true

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("选择代理节点 / 地区分组")
                        .font(.title3.weight(.semibold))
                    Text("支持直接跨订阅选择任意节点，ClashAppRouter 会自动合并注入配置")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    Task { await controller.testAllLeafNodeDelays() }
                } label: {
                    Label(controller.isTestingDelays ? "测速中..." : "全部测速", systemImage: "speedometer")
                }
                .buttonStyle(.bordered)
                .disabled(controller.isTestingDelays)

                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)

            Divider()

            VStack(spacing: 10) {
                // Subscription filter bar
                if !controller.subscriptions.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            subFilterPill(id: "__ALL__", title: "全部订阅 (\(controller.subscriptions.count))", isActive: false)
                            ForEach(controller.subscriptions) { sub in
                                subFilterPill(
                                    id: sub.name,
                                    title: sub.isActiveInClash ? "\(sub.name) · 当前" : "\(sub.name) (\(sub.nonInfoNodeCount))",
                                    isActive: sub.isActiveInClash
                                )
                            }
                        }
                    }
                }

                HStack {
                    TextField("搜索国家、城市、订阅或节点名称...", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                    Toggle("隐藏流量/到期提示", isOn: $hideInfoNodes)
                        .toggleStyle(.checkbox)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(availableRegions) { region in
                            Button {
                                selectedRegion = region
                            } label: {
                                Text(region.rawValue)
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(
                                        selectedRegion == region
                                            ? Color.accentColor
                                            : Color.secondary.opacity(0.12),
                                        in: Capsule()
                                    )
                                    .foregroundStyle(selectedRegion == region ? Color.white : Color.primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            List(filteredNodes) { node in
                HStack(spacing: 10) {
                    Button {
                        onSelect(node.name)
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(node.name)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(.primary)
                                    if let subName = node.subscriptionName {
                                        Text(subName)
                                            .font(.system(size: 10, weight: .medium))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(
                                                (node.isFromExternalSubscription ? Color.purple : Color.accentColor).opacity(0.12),
                                                in: Capsule()
                                            )
                                            .foregroundStyle(node.isFromExternalSubscription ? Color.purple : Color.accentColor)
                                    }
                                }
                                HStack(spacing: 6) {
                                    Text(node.type)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    if let now = node.now {
                                        Text("当前: \(now)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    if node.isFromExternalSubscription {
                                        Text("跨订阅节点 · 选择后自动注入")
                                            .font(.caption2)
                                            .foregroundStyle(.purple.opacity(0.85))
                                    }
                                }
                            }
                            Spacer()
                            if node.name == initialSelection {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    DelayBadge(delayMs: node.delayMs)

                    if !node.isSpecial && !node.isGroup && !node.isInfoNode && !node.isFromExternalSubscription {
                        if controller.testingNodeNames.contains(node.name) {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Button {
                                Task { await controller.testDelay(for: node.name) }
                            } label: {
                                Image(systemName: "bolt.horizontal")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                            .disabled(controller.isTestingDelays)
                            .instantTooltip("测试此节点延迟")
                        }
                    }
                }
                .padding(.vertical, 3)
            }
            .listStyle(.inset)
        }
        .frame(width: 720, height: 600)
    }

    private func subFilterPill(id: String, title: String, isActive: Bool) -> some View {
        let selected = selectedSubscriptionFilter == id
        return Button {
            selectedSubscriptionFilter = id
        } label: {
            HStack(spacing: 5) {
                if isActive {
                    Circle().fill(selected ? Color.white : Color.green).frame(width: 6, height: 6)
                }
                Text(title)
                    .font(.caption.weight(.medium))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                selected ? Color.accentColor : Color.secondary.opacity(0.12),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .foregroundStyle(selected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }

    private var subscriptionFilteredNodes: [ProxyNode] {
        controller.selectableProxies.filter { node in
            if hideInfoNodes && node.isInfoNode { return false }
            if selectedSubscriptionFilter != "__ALL__" {
                if node.isSpecial || node.isGroup {
                    let activeName = controller.subscriptions.first(where: \.isActiveInClash)?.name
                    if selectedSubscriptionFilter != activeName { return false }
                } else if node.subscriptionName != selectedSubscriptionFilter {
                    return false
                }
            }
            return true
        }
    }

    private var availableRegions: [ProxyRegion] {
        let nodes = subscriptionFilteredNodes
        return ProxyRegion.allCases.filter { region in
            region == .all || nodes.contains { $0.region == region }
        }
    }

    private var filteredNodes: [ProxyNode] {
        subscriptionFilteredNodes.filter { node in
            if selectedRegion != .all && node.region != selectedRegion { return false }
            if !searchText.isEmpty {
                let q = searchText
                let matchName = node.name.localizedCaseInsensitiveContains(q)
                let matchSub = node.subscriptionName?.localizedCaseInsensitiveContains(q) ?? false
                if !matchName && !matchSub { return false }
            }
            return true
        }
    }
}
