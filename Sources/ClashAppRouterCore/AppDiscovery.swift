import AppKit
import Foundation

public enum AppDiscovery {
    public static func scanInstalledApps() -> [DiscoveredApp] {
        let fm = FileManager.default
        let roots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        ]

        var found: [DiscoveredApp] = []
        var seenPaths = Set<String>()

        for root in roots {
            guard fm.fileExists(atPath: root.path) else { continue }
            collectAppBundles(in: root, depth: 0, maxDepth: 2, seen: &seenPaths, into: &found)
        }

        return found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public static func runningGUIApps() -> [DiscoveredApp] {
        var found: [DiscoveredApp] = []
        var seen = Set<String>()

        for app in NSWorkspace.shared.runningApplications {
            guard app.activationPolicy == .regular,
                  let bundleURL = app.bundleURL else { continue }
            let path = bundleURL.path
            guard !seen.contains(path) else { continue }
            seen.insert(path)
            let name = app.localizedName ?? bundleURL.deletingPathExtension().lastPathComponent
            found.append(
                DiscoveredApp(
                    name: name,
                    path: path,
                    bundleIdentifier: app.bundleIdentifier,
                    matchMode: .appBundle,
                    sourceDescription: "正在运行"
                )
            )
        }

        return found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public static func appsFromConnections(_ connections: [MihomoConnection]) -> [DiscoveredApp] {
        var found: [DiscoveredApp] = []
        var seen = Set<String>()

        for conn in connections {
            let path = conn.processPath.trimmingCharacters(in: .whitespacesAndNewlines)
            let proc = conn.process.trimmingCharacters(in: .whitespacesAndNewlines)

            if let appRoot = extractAppBundlePath(from: path) {
                if !seen.contains(appRoot) {
                    seen.insert(appRoot)
                    let info = readBundleMetadata(at: URL(fileURLWithPath: appRoot))
                    found.append(
                        DiscoveredApp(
                            name: info.name,
                            path: appRoot,
                            bundleIdentifier: info.bundleID,
                            matchMode: .appBundle,
                            sourceDescription: "活跃连接 (.app)"
                        )
                    )
                }
            } else if !path.isEmpty {
                if !seen.contains(path) {
                    seen.insert(path)
                    let name = proc.isEmpty ? URL(fileURLWithPath: path).lastPathComponent : proc
                    found.append(
                        DiscoveredApp(
                            name: name,
                            path: path,
                            bundleIdentifier: nil,
                            matchMode: .exactBinary,
                            sourceDescription: "活跃进程 (二进制)"
                        )
                    )
                }
            } else if !proc.isEmpty {
                if !seen.contains(proc) {
                    seen.insert(proc)
                    found.append(
                        DiscoveredApp(
                            name: proc,
                            path: proc,
                            bundleIdentifier: nil,
                            matchMode: .processName,
                            sourceDescription: "活跃进程名"
                        )
                    )
                }
            }
        }

        return found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public static func extractAppBundlePath(from processPath: String) -> String? {
        guard !processPath.isEmpty else { return nil }
        let components = (processPath as NSString).pathComponents
        var current = ""
        for comp in components {
            if comp == "/" {
                current = "/"
                continue
            }
            current = current == "/" ? "/\(comp)" : "\(current)/\(comp)"
            if comp.hasSuffix(".app") {
                return current
            }
        }
        return nil
    }

    private static func collectAppBundles(
        in directory: URL,
        depth: Int,
        maxDepth: Int,
        seen: inout Set<String>,
        into output: inout [DiscoveredApp]
    ) {
        guard depth <= maxDepth else { return }
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        for item in items {
            if item.pathExtension == "app" {
                let path = item.path
                guard !seen.contains(path) else { continue }
                seen.insert(path)
                let meta = readBundleMetadata(at: item)
                output.append(
                    DiscoveredApp(
                        name: meta.name,
                        path: path,
                        bundleIdentifier: meta.bundleID,
                        matchMode: .appBundle,
                        sourceDescription: directory.path
                    )
                )
            } else if depth < maxDepth {
                let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDir {
                    collectAppBundles(in: item, depth: depth + 1, maxDepth: maxDepth, seen: &seen, into: &output)
                }
            }
        }
    }

    public static func readBundleMetadata(at appURL: URL) -> (name: String, bundleID: String?) {
        let fallbackName = appURL.deletingPathExtension().lastPathComponent
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return (fallbackName, nil)
        }
        let name = (plist["CFBundleDisplayName"] as? String)
            ?? (plist["CFBundleName"] as? String)
            ?? fallbackName
        let bundleID = plist["CFBundleIdentifier"] as? String
        return (name, bundleID)
    }
}
