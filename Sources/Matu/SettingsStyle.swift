import MatuCore
import SwiftUI

// The design's Settings look: each Section is a raised card with a line
// border, rows divided by a hairline, switches in the primary colour and
// small filled buttons. Why: the stock grouped form drew grey boxes, system
// switches and bordered buttons that matched nothing else in Matu.

/// Draws a Form as the design's cards, under the pane's heading.
struct RosFormStyle: FormStyle {
    /// The pane's name, drawn as the heading.
    let title: String

    func makeBody(configuration: Configuration) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(title).font(Ros.font(points: 17, semibold: true)).foregroundStyle(Color.ros(.text))
                ForEach(sections: configuration.content) { section in
                    VStack(alignment: .leading, spacing: 6) {
                        if !section.header.isEmpty {
                            Group { section.header }
                                .font(Ros.font(points: 11.5, semibold: true)).textCase(.uppercase)
                                .tracking(Theme.tracking * 11.5).foregroundStyle(Color.ros(.muted))
                                .padding(.leading, 2)
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(section.content) { row in
                                row
                                    .padding(.horizontal, 14).padding(.vertical, 10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                if row.id != section.content.last?.id {
                                    Rectangle().fill(Color.ros(.line)).frame(height: Theme.Stroke.hairline)
                                }
                            }
                        }
                        .background(Color.ros(.raised), in: RoundedRectangle(cornerRadius: Theme.Radius.medium))
                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.medium).strokeBorder(Color.ros(.line)))
                        if !section.footer.isEmpty {
                            Group { section.footer }
                                .font(Ros.font(points: 12)).foregroundStyle(Color.ros(.muted))
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 2)
                        }
                    }
                }
            }
            .font(Ros.font(points: 13.5))
            .foregroundStyle(Color.ros(.text))
            .padding(.horizontal, 28).padding(.vertical, 22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .labeledContentStyle(RosLabeledContentStyle())
        .toggleStyle(RosSwitchStyle())
        .buttonStyle(SmallButtonStyle(fill: .secondary))
    }
}

/// A row's title with the design's small muted line under it.
struct SettingLabel: View {
    let title: String
    var detail: String?

    init(_ title: String, _ detail: String? = nil) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(Ros.font(points: 13.5)).foregroundStyle(Color.ros(.text))
            if let detail {
                Text(detail).font(Ros.font(points: 12)).foregroundStyle(Color.ros(.muted))
                    .frame(maxWidth: 420, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Label on the left, the control or value on the right.
struct RosLabeledContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: 16) {
            configuration.label
            Spacer(minLength: 0)
            configuration.content.foregroundStyle(Color.ros(.muted))
        }
    }
}

/// The design's switch: 34 by 20, the edge colour off, primary on.
struct RosSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration) }

    private struct Styled: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            HStack(alignment: .center, spacing: 16) {
                configuration.label
                Spacer(minLength: 0)
                Button { configuration.isOn.toggle() } label: {
                    ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                        Capsule().fill(Color.ros(configuration.isOn ? .primary : .edge))
                        Circle().fill(Color.ros(.raised)).frame(width: 16, height: 16)
                            .shadow(color: Color.ros(.edge), radius: 1, y: 1)
                            .padding(2)
                    }
                    .frame(width: 34, height: 20)
                    .opacity(enabled ? 1 : 0.5)
                    .animation(.easeOut(duration: 0.12), value: configuration.isOn)
                }
                .buttonStyle(.plain)
                .accessibilityValue(configuration.isOn ? "On" : "Off")
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isToggle)
        }
    }
}

/// The design's small button (`.btn.sm`): 12.5-point medium text on a fill.
struct SmallButtonStyle: ButtonStyle {
    /// `.primary` for the one action a card asks for, `.secondary` otherwise.
    var fill: ColorRole = .secondary

    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration, fill: fill)
    }

    private struct Styled: View {
        let configuration: Configuration
        let fill: ColorRole
        @Environment(\.isEnabled) private var enabled
        @ViewState private var hover = false

        var body: some View {
            let ink: ColorRole = fill == .primary ? .onPrimary : .onSecondary
            let over: ColorRole = fill == .primary ? .primaryHover : .secondaryHover
            configuration.label
                .font(Ros.font(points: 12.5, semibold: true))
                .lineLimit(1)
                .foregroundStyle(Color.ros(enabled ? ink : .disabled))
                .padding(.horizontal, 10).padding(.vertical, 2)
                .frame(minHeight: 24)
                .background(Color.ros(enabled ? (hover || configuration.isPressed ? over : fill) : .band),
                            in: RoundedRectangle(cornerRadius: Theme.Radius.small))
                .fixedSize()
                .onHover { hover = $0 }
        }
    }
}

/// An accent text link (`.link` in the design).
struct LinkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Ros.font(points: 13))
            .foregroundStyle(Color.ros(.accent).opacity(configuration.isPressed ? 0.7 : 1))
            .fixedSize()
            .contentShape(Rectangle())
    }
}
