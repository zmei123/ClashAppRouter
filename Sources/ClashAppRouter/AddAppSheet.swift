import AppKit
import ClashAppRouterCore
import SwiftUI
import UniformTypeIdentifiers

struct AddAppSheet: View {
    @ObservedObject var controller: RouterController
    @Environment(\.dismiss) private var dismiss

    enum SourceTab: String, CaseIterable {
        case installed = "已安装应用"
        case running = "正在运行 / 活跃连接"
        case custom = "自定义 / CLI"
    }

    @State private var tab: SourceTab = .installed
    @State private var searchText: String = ""
    @State private var installedApps: [DiscoveredApp] = []
    @State private var runningAndActiveApps: [DiscoveredApp] = []
    @State private var selectedApp: DiscoveredApp?
    @State private var customDisplayName: String = ""
    @State private var customMatchMode: AppMatchMode = .processName
    @State private var customMatchValue: String = ""
    @State private var targetProxy: String = ""
    @State private var userExplicitlyChoseProxy: Bool = false
    @State private var killSwitchOnMissing: Bool = true
    @State private var showNodePicker: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("添加按应用分流规则")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding()

            Divider()

            Picker("", selection: $tab) {
                ForEach(SourceTab.allCases, id: \.self) { t in
                    Text(t.rawValue).tag(t)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.top, 12)

            Group {
                if tab == .custom {
                    customForm
                } else {
                    appListSection(items: tab == .installed ? installedApps : runningAndActiveApps)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            footerSection
                .padding()
        }
        .frame(width: 660, height: 560)
        .onAppear {
            loadApps()
            killSwitchOnMissing = controller.settings.defaultKillSwitchOnMissing
            syncDefaultTargetProxyIfNeeded()
        }
        .onChange(of: controller.selectableProxies) { _ in
            syncDefaultTargetProxyIfNeeded()
        }
        .sheet(isPresented: $showNodePicker) {
            NodePickerSheet(
                controller: controller,
                initialSelection: targetProxy
            ) { chosen in
                targetProxy = chosen
                userExplicitlyChoseProxy = true
            }
        }
    }

    private func appListSection(items: [DiscoveredApp]) -> some View {
        let filtered = items.filter { app in
            searchText.isEmpty
                || app.name.localizedCaseInsensitiveContains(searchText)
                || app.path.localizedCaseInsensitiveContains(searchText)
        }

        return VStack(spacing: 8) {
            TextField("搜索应用名或路径...", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal)
                .padding(.top, 10)

            List(filtered, selection: $selectedApp) { app in
                let alreadyExists = controller.existingRule(matchingMode: app.matchMode, value: app.path) != nil
                HStack(spacing: 10) {
                    AppIconView(path: app.path, matchMode: app.matchMode, size: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(app.name)
                                .font(.body.weight(.medium))
                            if alreadyExists {
                                Text("已添加（将更新）")
                                    .font(.caption2)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(Color.orange.opacity(0.16), in: Capsule())
                                    .foregroundStyle(.orange)
                            }
                        }
                        Text(app.path)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Text(app.sourceDescription)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    selectedApp = app
                }
                .padding(.vertical, 2)
                .listRowBackground(
                    selectedApp?.id == app.id
                        ? Color.accentColor.opacity(0.15)
                        : Color.clear
                )
            }
            .listStyle(.inset)
        }
    }

    private var customForm: some View {
        Form {
            Section("匹配方式") {
                Picker("模式", selection: $customMatchMode) {
                    ForEach(AppMatchMode.allCases, id: \.self) { mode in
                        Text(mode.displayTitle).tag(mode)
                    }
                }
                .pickerStyle(.radioGroup)
            }

            Section("进程 / 路径信息") {
                TextField("显示名称（如：Claude Code CLI）", text: $customDisplayName)
                HStack {
                    TextField(
                        customMatchMode == .processName ? "进程名（如：claude 或 node）" : "完整路径（如：/Applications/Claude.app）",
                        text: $customMatchValue
                    )
                    if customMatchMode != .processName {
                        Button("选择...") {
                            chooseFileOrApp()
                        }
                    }
                }
                if let validationMsg = customValidationError {
                    Text(validationMsg)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .padding(.top, 8)
    }

    private var footerSection: some View {
        VStack(spacing: 10) {
            HStack {
                Text("绑定出口节点:")
                    .font(.subheadline.weight(.medium))
                Button {
                    showNodePicker = true
                } label: {
                    HStack {
                        Text(targetProxy.isEmpty ? "请选择节点..." : targetProxy)
                            .foregroundStyle(targetProxy.isEmpty ? .secondary : .primary)
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption)
                    }
                    .frame(minWidth: 230, alignment: .leading)
                }
                .buttonStyle(.bordered)

                Spacer()

                Toggle("节点失效时断网保护 (REJECT)", isOn: $killSwitchOnMissing)
                    .toggleStyle(.checkbox)
            }

            HStack {
                if let dup = duplicateRulePreview {
                    Text("已存在「\(dup.displayName)」规则，保存后将覆盖更新为新节点")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else if let app = selectedApp, tab != .custom {
                    Text("已选: \(app.name)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(duplicateRulePreview != nil ? "更新并立即生效" : "添加并立即生效") {
                    submit()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canSubmit)
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var customValidationError: String? {
        let val = customMatchValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !val.isEmpty else { return nil }
        if val.contains(",") || val.contains("\n") || val.contains("\r") {
            return "路径或进程名不能包含逗号或换行符"
        }
        if customMatchMode == .appBundle && !val.hasSuffix(".app") {
            return "应用目录模式需选择以 .app 结尾的应用包路径"
        }
        if customMatchMode == .exactBinary && val.hasSuffix(".app") {
            return "精确可执行文件模式不能直接填 .app 目录，请选择内部二进制文件或改用「应用目录」模式"
        }
        return nil
    }

    private var duplicateRulePreview: AppRouteRule? {
        if tab == .custom {
            let val = customMatchValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !val.isEmpty else { return nil }
            return controller.existingRule(matchingMode: customMatchMode, value: val)
        }
        guard let app = selectedApp else { return nil }
        return controller.existingRule(matchingMode: app.matchMode, value: app.path)
    }

    private var canSubmit: Bool {
        guard !targetProxy.isEmpty else { return false }
        if tab == .custom {
            return !customDisplayName.trimmingCharacters(in: .whitespaces).isEmpty
                && !customMatchValue.trimmingCharacters(in: .whitespaces).isEmpty
                && customValidationError == nil
        }
        if let app = selectedApp {
            return !app.path.contains(",")
        }
        return false
    }

    private func syncDefaultTargetProxyIfNeeded() {
        guard !userExplicitlyChoseProxy, targetProxy.isEmpty else { return }
        if let first = controller.selectableProxies.first(where: { !$0.isSpecial && !$0.isInfoNode }) {
            targetProxy = first.name
        }
    }

    private func submit() {
        let rule: AppRouteRule
        if tab == .custom {
            let name = customDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
            let value = customMatchValue.trimmingCharacters(in: .whitespacesAndNewlines)
            rule = AppRouteRule(
                id: AppRouteRule.makeID(from: name),
                displayName: name,
                bundleIdentifier: nil,
                matchMode: customMatchMode,
                matchValue: value,
                targetProxy: targetProxy,
                isEnabled: true,
                killSwitchOnMissing: killSwitchOnMissing
            )
        } else if let app = selectedApp {
            rule = AppRouteRule(
                id: AppRouteRule.makeID(from: app.name),
                displayName: app.name,
                bundleIdentifier: app.bundleIdentifier,
                matchMode: app.matchMode,
                matchValue: app.path,
                targetProxy: targetProxy,
                isEnabled: true,
                killSwitchOnMissing: killSwitchOnMissing
            )
        } else {
            return
        }

        Task {
            await controller.addOrReplaceRule(rule)
            dismiss()
        }
    }

    private func loadApps() {
        installedApps = AppDiscovery.scanInstalledApps()
        var merged: [String: DiscoveredApp] = [:]
        for app in AppDiscovery.runningGUIApps() {
            merged[app.path] = app
        }
        for app in AppDiscovery.appsFromConnections(controller.connections) {
            if merged[app.path] == nil {
                merged[app.path] = app
            }
        }
        runningAndActiveApps = merged.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private func chooseFileOrApp() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        if customMatchMode == .appBundle {
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.treatsFilePackagesAsDirectories = false
            panel.allowedContentTypes = [.applicationBundle]
        } else {
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.treatsFilePackagesAsDirectories = true
        }
        if panel.runModal() == .OK, let url = panel.url {
            customMatchValue = url.path
            if customDisplayName.isEmpty {
                customDisplayName = url.deletingPathExtension().lastPathComponent
            }
        }
    }
}
