import SwiftUI

extension View {
    /// A long list in the popover of a setting's button, sized by `inPopover`.
    /// An iPhone has no room for that popover: there it is a sheet with a
    /// title and Done, half as high as the screen, so that the preview above
    /// stays in sight.
    func settingChooser(_ title: String, inPopover: (Self) -> some View) -> some View {
        #if os(iOS)
            Group {
                if UIDevice.current.userInterfaceIdiom == .phone {
                    ChooserSheet(title: title, content: self)
                } else {
                    inPopover(self).presentationCompactAdaptation(.popover)
                }
            }
        #else
            inPopover(self)
        #endif
    }
}

#if os(iOS)
    private struct ChooserSheet<Content: View>: View {
        let title: String
        let content: Content
        @Environment(\.dismiss) private var dismiss

        var body: some View {
            NavigationStack {
                content
                    .navigationTitle(title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(.init("Done", bundle: .module)) { dismiss() }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
        }
    }
#endif
