//
//  View+iOS.swift
//  Rayon
//
//  Created by Lakr Aream on 2022/3/2.
//

#if os(iOS)
    import RayonModule
    import SwiftUI

    /// Shared modal wrapper: a NavigationStack hosting the content with a
    /// trailing close button. Replaces the per-context DefaultPresent copies.
    struct DefaultModalPresenter<Content: View>: View {
        @Environment(\.dismiss) private var dismiss
        @ViewBuilder var content: () -> Content

        var body: some View {
            NavigationStack {
                content()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { dismiss() }
                        }
                    }
            }
            .tint(.rxAccent)
            .rxSolidBars()
        }
    }
#endif
