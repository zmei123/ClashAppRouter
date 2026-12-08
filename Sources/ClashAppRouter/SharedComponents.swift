import AppKit
import ClashAppRouterCore
import SwiftUI

struct BrandLogoBadge: View {
    var size: CGFloat = 28

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.08, green: 0.14, blue: 0.36),
                            Color(red: 0.14, green: 0.38, blue: 0.88),
                            Color(red: 0.04, green: 0.70, blue: 0.84)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                        .stroke(Color.white.opacity(0.28), lineWidth: 0.8)
                )
                .shadow(color: Color(red: 0.12, green: 0.42, blue: 0.90).opacity(0.28), radius: 5, y: 2)

            Image(systemName: "point.3.filled.connected.trianglepath.dotted")
                .font(.system(size: size * 0.46, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
    }
}

struct InstantTooltipModifier: ViewModifier {
    let text: String
    var edge: Edge = .top

    @State private var isHovering = false

    func body(content: Content) -> some View {
        content
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.12)) {
                    isHovering = hovering
                }
            }
            .overlay(alignment: edge == .top ? .top : .bottom) {
                if isHovering && !text.isEmpty {
                    Text(text)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minWidth: 90, maxWidth: 240)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color(red: 0.10, green: 0.11, blue: 0.15).opacity(0.95))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .stroke(Color.white.opacity(0.16), lineWidth: 0.7)
                                )
                                .shadow(color: .black.opacity(0.26), radius: 8, y: 3)
                        )
                        .offset(y: edge == .top ? -38 : 36)
                        .allowsHitTesting(false)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                        .zIndex(999)
                }
            }
    }
}

extension View {
    func instantTooltip(_ text: String, edge: Edge = .top) -> some View {
        modifier(InstantTooltipModifier(text: text, edge: edge))
    }
}

struct AppIconView: View {
    let path: String
    let matchMode: AppMatchMode
    var size: CGFloat = 34

    var body: some View {
        Group {
            if matchMode != .processName, FileManager.default.fileExists(atPath: path) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                    .resizable()
                    .interpolation(.high)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                        .fill(Color.accentColor.opacity(0.12))
                    Image(systemName: matchMode == .processName ? "terminal.fill" : "app.fill")
                        .font(.system(size: size * 0.44, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
    }
}

struct DelayBadge: View {
    let delayMs: Int?

    var body: some View {
        if let delayMs {
            HStack(spacing: 4) {
                Circle()
                    .fill(delayMs < 0 ? Color.red : badgeColor(delayMs))
                    .frame(width: 6, height: 6)
                Text(delayMs < 0 ? "超时" : "\(delayMs) ms")
                    .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                    .lineLimit(1)
                    .foregroundStyle(delayMs < 0 ? .red : badgeColor(delayMs))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background((delayMs < 0 ? Color.red : badgeColor(delayMs)).opacity(0.12), in: Capsule())
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func badgeColor(_ ms: Int) -> Color {
        if ms < 180 { return Color(red: 0.08, green: 0.65, blue: 0.36) }
        if ms < 450 { return .orange }
        return .red
    }
}

struct StatusSwitch: View {
    @Binding var isOn: Bool
    var scale: CGFloat = 1.0

    var body: some View {
        let width: CGFloat = 38 * scale
        let height: CGFloat = 22 * scale
        let knob: CGFloat = 18 * scale
        let padding: CGFloat = 2 * scale

        Button {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.8)) {
                isOn.toggle()
            }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? Color(red: 0.19, green: 0.78, blue: 0.35) : Color.primary.opacity(0.16))
                    .frame(width: width, height: height)
                    .overlay(
                        Capsule()
                            .stroke(Color.black.opacity(0.06), lineWidth: 0.5)
                    )

                Circle()
                    .fill(Color.white)
                    .frame(width: knob, height: knob)
                    .shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
                    .padding(padding)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(isOn ? "已开启" : "已关闭")
    }
}

struct RuleStatusBadge: View {
    let status: RuleRuntimeStatus

    var body: some View {
        Group {
            switch status {
            case .active:
                HStack(spacing: 4) {
                    Circle().fill(Color(red: 0.10, green: 0.72, blue: 0.38)).frame(width: 6, height: 6)
                    Text("生效中")
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                        .foregroundStyle(Color(red: 0.08, green: 0.56, blue: 0.28))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color(red: 0.10, green: 0.72, blue: 0.38).opacity(0.12), in: Capsule())
            case .killSwitched:
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.shield.fill")
                        .font(.system(size: 10))
                    Text("断网保护 (REJECT)")
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.red.opacity(0.14), in: Capsule())
                .foregroundStyle(.red)
            case .disabled:
                HStack(spacing: 4) {
                    Circle().fill(Color.secondary.opacity(0.5)).frame(width: 6, height: 6)
                    Text("已暂停")
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.secondary.opacity(0.10), in: Capsule())
            case .notSynced:
                HStack(spacing: 4) {
                    Circle().fill(Color.orange).frame(width: 6, height: 6)
                    Text("待同步")
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                        .foregroundStyle(.orange)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.orange.opacity(0.12), in: Capsule())
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}
