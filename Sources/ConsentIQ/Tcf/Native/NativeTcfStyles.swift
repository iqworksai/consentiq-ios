#if os(tvOS)
import SwiftUI

struct TcfTextBlock<Content: View>: View {
    let look: TcfLook
    let content: Content
    @Environment(\.isFocused) private var isFocused

    var body: some View {
        content
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(look.text.opacity(isFocused ? 0.16 : 0))
            )
            .overlay(alignment: .leading) {
                // A bar beside focused text, so the viewer sees where the remote is while reading.
                RoundedRectangle(cornerRadius: 3)
                    .fill(look.primary)
                    .frame(width: 6)
                    .padding(.vertical, 10)
                    .opacity(isFocused ? 1 : 0)
            }
    }
}

struct TcfFilledButtonStyle: ButtonStyle {
    let look: TcfLook

    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration, look: look)
    }

    private struct Styled: View {
        let configuration: Configuration
        let look: TcfLook
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .font(.headline)
                .foregroundStyle(look.onPrimary)
                .padding(.vertical, 22)
                .padding(.horizontal, 24)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(look.primary.opacity(configuration.isPressed ? 0.8 : 1))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(look.text, lineWidth: isFocused ? 4 : 0)
                )
                .scaleEffect(isFocused ? 1.06 : 1)
                .shadow(color: .black.opacity(isFocused ? 0.35 : 0), radius: 16, y: 8)
                .animation(.easeOut(duration: 0.15), value: isFocused)
        }
    }
}

struct TcfLinkButtonStyle: ButtonStyle {
    let look: TcfLook

    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration, look: look)
    }

    private struct Styled: View {
        let configuration: Configuration
        let look: TcfLook
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .font(.callout.weight(.semibold))
                .underline()
                .foregroundStyle(isFocused ? look.onPrimary : look.primary)
                .padding(.vertical, 10)
                .padding(.horizontal, 18)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(look.primary.opacity(isFocused ? 1 : 0))
                )
                .scaleEffect(isFocused ? 1.05 : 1)
                .animation(.easeOut(duration: 0.15), value: isFocused)
        }
    }
}

struct TcfRowButtonStyle: ButtonStyle {
    let look: TcfLook

    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration, look: look)
    }

    private struct Styled: View {
        let configuration: Configuration
        let look: TcfLook
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(look.text.opacity(isFocused ? 0.16 : 0.05))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(look.primary, lineWidth: isFocused ? 3 : 0)
                )
                .scaleEffect(isFocused ? 1.02 : 1)
                .animation(.easeOut(duration: 0.15), value: isFocused)
        }
    }
}

struct TcfSwitchButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration)
    }

    private struct Styled: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var isFocused
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .scaleEffect(isFocused ? 1.15 : 1)
                .opacity(isEnabled ? 1 : 0.6)
                .animation(.easeOut(duration: 0.15), value: isFocused)
        }
    }
}

struct TcfSwitch: View {
    let isOn: Bool
    let look: TcfLook
    @Environment(\.isFocused) private var isFocused

    var body: some View {
        ZStack(alignment: isOn ? .trailing : .leading) {
            Capsule()
                .fill(isOn ? look.primary : look.text.opacity(0.3))
                .frame(width: 96, height: 52)
            Circle()
                .fill(Color.white)
                .frame(width: 42, height: 42)
                .padding(5)
        }
        .overlay(Capsule().strokeBorder(look.text, lineWidth: isFocused ? 3 : 0))
        .animation(.easeOut(duration: 0.15), value: isOn)
    }
}
#endif
