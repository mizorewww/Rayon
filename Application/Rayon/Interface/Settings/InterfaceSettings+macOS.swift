//
//  InterfaceSettings+macOS.swift
//  Rayon
//
//  Settings › Interface on the Mac: how the window looks and where terminals
//  are listed.
//

#if os(macOS)
    import RayonDesign
    import RayonModule
    import SwiftUI

    /// System, Light and Dark as small windows, as System Settings shows them.
    struct AppearancePicker: View {
        @Binding var selection: Appearance

        var body: some View {
            HStack(spacing: RX.Space.s3) {
                ForEach(Appearance.allCases, id: \.self) { appearance in
                    let isSelected = appearance == selection
                    Button {
                        selection = appearance
                    } label: {
                        VStack(spacing: RX.Space.s1) {
                            thumbnail(appearance)
                                .frame(width: 66, height: 44)
                                .clipShape(RoundedRectangle(cornerRadius: RX.Radius.md, style: .continuous))
                                .padding(2)
                                .overlay {
                                    RoundedRectangle(cornerRadius: RX.Radius.md + 2, style: .continuous)
                                        .strokeBorder(isSelected ? Color.rxAccent : Color.rxHairline, lineWidth: isSelected ? 2 : 1)
                                }
                            Text(appearance.title)
                                .font(.caption.weight(isSelected ? .semibold : .regular))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(appearance.title)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }

        @ViewBuilder private func thumbnail(_ appearance: Appearance) -> some View {
            switch appearance {
            case .light: MiniatureWindow().environment(\.colorScheme, .light)
            case .dark: MiniatureWindow().environment(\.colorScheme, .dark)
            case .system:
                MiniatureWindow().environment(\.colorScheme, .light)
                    .overlay {
                        MiniatureWindow().environment(\.colorScheme, .dark)
                            .mask(alignment: .trailing) { Rectangle().frame(width: 35) }
                    }
            }
        }
    }

    /// The sidebar and a terminal, in the colors of its `colorScheme`.
    private struct MiniatureWindow: View {
        @Environment(\.colorScheme) private var colorScheme

        var body: some View {
            let ink: Color = colorScheme == .dark ? .white : .black
            HStack(spacing: 3) {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach([14, 10, 12], id: \.self) { width in
                        Capsule().fill(ink.opacity(0.35)).frame(width: width, height: 3)
                    }
                    Spacer(minLength: 0)
                }
                .frame(width: 16, alignment: .leading)
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(ink.opacity(0.10))
                    .overlay(alignment: .topLeading) {
                        Capsule().fill(Color.rxAccent).frame(width: 16, height: 3).padding(4)
                    }
            }
            .padding(5)
            .background(colorScheme == .dark ? Color(white: 0.16) : Color(white: 0.95))
        }
    }

    struct TerminalInterfaceSettings: View {
        @AppSetting(AppSettings.terminalTabPlacement, title: "Terminal tabs") private var placement
        @AppSetting(AppSettings.inactivePaneOpacity, title: "Inactive pane opacity") private var opacity

        var body: some View {
            Picker(selection: $placement) {
                ForEach(TerminalTabPlacement.allCases, id: \.self) { Text($0.title).tag($0) }
            } label: {
                Text("Terminal tabs")
                Text("With the sidebar hidden, they are always above the terminal.")
            }
            .pickerStyle(.segmented)
            LabeledContent {
                HStack {
                    Slider(value: $opacity, in: 0.3 ... 1, step: 0.05) { Text("Inactive pane opacity") }
                        .labelsHidden()
                        .frame(width: 180)
                    Text(opacity, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
            } label: {
                Text("Inactive pane opacity")
                Text("In a split, dims the panes you are not typing in.")
            }
        }
    }
#endif
