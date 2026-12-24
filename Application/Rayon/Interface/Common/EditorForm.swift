//
//  EditorForm.swift
//  Rayon
//
//  Native modal sheet chrome for editors, pickers,
//  prompts and document sheets across macOS and iOS.
//

import RayonDesign
import SwiftUI

extension View {
    /// Unified chrome for `.formStyle(.grouped)` modal sheets.
    /// On macOS, fits the sheet tightly to the form's measured content height
    /// up to `maxHeight` on translucent sheet material (no blank voids, mid-row
    /// clipping, or opaque bottom-corner borders). On iOS, wraps in an inline
    /// `NavigationStack`.
    func editorSheet(
        _ title: LocalizedStringResource,
        width: CGFloat = 500,
        minHeight: CGFloat = 88,
        maxHeight: CGFloat = 460
    ) -> some View {
        modifier(EditorSheetModifier(
            title: title,
            width: width,
            minHeight: minHeight,
            maxHeight: maxHeight,
            actions: Optional<EditorSheetActions<EmptyView>>.none
        ))
    }

    /// Unified chrome and action bar for `.formStyle(.grouped)` modal sheets.
    /// On macOS, renders a single edge-to-edge `.safeAreaInset(edge: .bottom)`
    /// action bar (avoiding AppKit's nested `.toolbar` capsule border) and caps
    /// total sheet height at `maxHeight` so sheets fit inside `940×600` windows.
    /// On iOS, wraps in an inline `NavigationStack` with navigation bar actions.
    func editorSheet(
        _ title: LocalizedStringResource,
        width: CGFloat = 500,
        minHeight: CGFloat = 140,
        maxHeight: CGFloat = 460,
        confirmTitle: LocalizedStringResource,
        canConfirm: Bool = true,
        confirmShortcut: KeyboardShortcut = .defaultAction,
        onCancel: @escaping () -> Void,
        onConfirm: @escaping () -> Void
    ) -> some View {
        editorSheet(
            title,
            width: width,
            minHeight: minHeight,
            maxHeight: maxHeight,
            confirmTitle: confirmTitle,
            canConfirm: canConfirm,
            confirmShortcut: confirmShortcut,
            onCancel: onCancel,
            onConfirm: onConfirm
        ) {
            EmptyView()
        }
    }

    func editorSheet<ExtraActions: View>(
        _ title: LocalizedStringResource,
        width: CGFloat = 500,
        minHeight: CGFloat = 140,
        maxHeight: CGFloat = 460,
        confirmTitle: LocalizedStringResource,
        canConfirm: Bool = true,
        confirmShortcut: KeyboardShortcut = .defaultAction,
        onCancel: @escaping () -> Void,
        onConfirm: @escaping () -> Void,
        @ViewBuilder extraActions: () -> ExtraActions
    ) -> some View {
        modifier(EditorSheetModifier(
            title: title,
            width: width,
            minHeight: minHeight,
            maxHeight: maxHeight,
            actions: EditorSheetActions(
                confirmTitle: confirmTitle,
                canConfirm: canConfirm,
                confirmShortcut: confirmShortcut,
                onCancel: onCancel,
                onConfirm: onConfirm,
                extraActions: extraActions()
            )
        ))
    }

    /// Unified chrome for non-`Form` modal sheets (tables, lists, documents,
    /// and multi-pane tools) using the same header and native `.toolbar`
    /// cancellation/confirmation bar.
    func modalSheet(
        _ title: LocalizedStringResource,
        subtitle: String? = nil,
        width: CGFloat = 540,
        height: CGFloat? = nil
    ) -> some View {
        modifier(ModalSheetModifier(title: title, subtitle: subtitle, width: width, height: height))
    }
}

private struct EditorSheetActions<ExtraActions: View> {
    let confirmTitle: LocalizedStringResource
    let canConfirm: Bool
    let confirmShortcut: KeyboardShortcut
    let onCancel: () -> Void
    let onConfirm: () -> Void
    let extraActions: ExtraActions
}

private struct EditorSheetModifier<ExtraActions: View>: ViewModifier {
    let title: LocalizedStringResource
    let width: CGFloat
    let minHeight: CGFloat
    let maxHeight: CGFloat
    let actions: EditorSheetActions<ExtraActions>?
    #if os(macOS)
        private struct ScrollMetrics: Equatable {
            let totalHeight: CGFloat
            let isScrolled: Bool
        }

        @State private var measuredHeight: CGFloat = 240
        @State private var isScrolled = false
    #endif

    func body(content: Content) -> some View {
        #if os(macOS)
            content
                .scrollContentBackground(.hidden)
                .safeAreaInset(edge: .top, spacing: 0) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20)
                        .padding(.top, 18)
                        .padding(.bottom, 6)
                        .background {
                            if isScrolled {
                                Rectangle().fill(.bar)
                            }
                        }
                        .overlay(alignment: .bottom) {
                            if isScrolled {
                                Hairline()
                            }
                        }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if let actions {
                        VStack(spacing: 0) {
                            Hairline()
                            HStack(spacing: RX.Space.s2) {
                                Button("Cancel", role: .cancel, action: actions.onCancel)
                                    .keyboardShortcut(.cancelAction)
                                Spacer()
                                actions.extraActions
                                Button(actions.confirmTitle, action: actions.onConfirm)
                                    .buttonStyle(.borderedProminent)
                                    .keyboardShortcut(actions.confirmShortcut)
                                    // As a default button has it: one with
                                    // another shortcut stays colored.
                                    .tint(actions.canConfirm ? nil : .gray.opacity(0.35))
                                    .disabled(!actions.canConfirm)
                            }
                            .padding(.horizontal, 20)
                            .padding(.vertical, 12)
                        }
                        .background(.bar)
                    }
                }
                .onScrollGeometryChange(for: ScrollMetrics.self) { geometry in
                    ScrollMetrics(
                        totalHeight: geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom,
                        isScrolled: geometry.contentOffset.y + geometry.contentInsets.top > 1
                    )
                } action: { _, metrics in
                    if metrics.totalHeight > 1 {
                        measuredHeight = metrics.totalHeight
                    }
                    if isScrolled != metrics.isScrolled {
                        isScrolled = metrics.isScrolled
                    }
                }
                .frame(width: width, height: min(max(measuredHeight, minHeight), maxHeight))
        #else
            NavigationStack {
                content
                    .scrollContentBackground(.hidden)
                    .background(RXBackdrop().ignoresSafeArea())
                    .navigationTitle(Text(title))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        if let actions {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Cancel", action: actions.onCancel)
                            }
                            if ExtraActions.self != EmptyView.self {
                                ToolbarItem(placement: .automatic) {
                                    actions.extraActions
                                }
                            }
                            ToolbarItem(placement: .confirmationAction) {
                                Button(actions.confirmTitle, action: actions.onConfirm)
                                    .keyboardShortcut(actions.confirmShortcut)
                                    .disabled(!actions.canConfirm)
                            }
                        }
                    }
            }
            // A sheet does not take the page's: its switches were green,
            // and its buttons black.
            .tint(.rxAccent)
        #endif
    }
}

private struct ModalSheetModifier: ViewModifier {
    let title: LocalizedStringResource
    let subtitle: String?
    let width: CGFloat
    let height: CGFloat?

    func body(content: Content) -> some View {
        #if os(macOS)
            VStack(alignment: .leading, spacing: RX.Space.s3) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                content
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 14)
            .frame(width: width, height: height)
        #else
            NavigationStack {
                VStack(spacing: 0) {
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, RX.Space.s4)
                            .padding(.top, RX.Space.s2)
                    }
                    content
                        .scrollContentBackground(.hidden)
                }
                .background(RXBackdrop().ignoresSafeArea())
                .navigationTitle(Text(title))
                .navigationBarTitleDisplayMode(.inline)
            }
            .tint(.rxAccent)
        #endif
    }
}
