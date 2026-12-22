//
//  LibrariesView.swift
//  Rayon
//
//  Settings › About › Libraries: what the app ships, each with its
//  repository and license, pushed over About; a library pushes its license's
//  full text. In Debug, `RAYON_PREVIEW_LIBRARIES=[name]` opens it (and that
//  library's license), for screenshots without input.
//

import RayonModule
import RayonTerminal
import SwiftUI

/// Where About's Libraries row goes.
struct LibrariesPage: Hashable {}

struct LibrariesView: View {
    #if os(macOS)
        @Binding var search: String

        init(search: Binding<String> = .constant("")) {
            _search = search
        }
    #else
        @State private var search = ""
        @State private var shown: LibraryNotice?
    #endif

    /// The library `RAYON_PREVIEW_LIBRARIES` names.
    static var previewLibrary: LibraryNotice? {
        #if DEBUG
            LibraryNotice.bundled.first { $0.name == ProcessInfo.processInfo.environment["RAYON_PREVIEW_LIBRARIES"] }
        #else
            nil
        #endif
    }

    private var libraries: [LibraryNotice] {
        let words = search.lowercased().split(whereSeparator: \.isWhitespace)
        return LibraryNotice.bundled.filter { library in
            let text = "\(library.name) \(library.repository ?? "") \(library.license ?? "")".lowercased()
            return words.allSatisfy { text.contains($0) }
        }
    }

    var body: some View {
        #if os(macOS)
            Form {
                ForEach(libraries) { library in
                    NavigationLink(value: library) {
                        LibraryRow(library: library)
                    }
                }
            }
            .settingsForm()
            .overlay { emptySearch }
            .background(RXWindowBackground().ignoresSafeArea())
            .navigationTitle("Libraries")
            .navigationDestination(for: LibraryNotice.self) { LibraryLicenseView(library: $0) }
        #else
            List(libraries) { library in
                NavigationLink(value: library) {
                    LibraryRow(library: library)
                }
            }
            .overlay { emptySearch }
            .searchable(text: $search, prompt: "Search libraries")
            .navigationTitle("Libraries")
            .navigationDestination(for: LibraryNotice.self) { LibraryLicenseView(library: $0) }
            .navigationDestination(item: $shown) { LibraryLicenseView(library: $0) }
            .task { shown = Self.previewLibrary }
        #endif
    }

    @ViewBuilder private var emptySearch: some View {
        if libraries.isEmpty, !search.isEmpty {
            ContentUnavailableView.search(text: search)
        }
    }
}

/// The name and version, the repository as a link, the license as a badge.
private struct LibraryRow: View {
    let library: LibraryNotice

    var body: some View {
        HStack {
            names
            Spacer(minLength: 8)
            Text(library.license ?? String(localized: "No license file"))
                .foregroundStyle(.secondary)
        }
    }

    private var names: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(library.name)
                if let version = library.version {
                    Text(version)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            if let url = library.url, let repository = library.repository {
                // Borderless, so on iOS a tap on it opens the page instead
                // of pushing the row.
                Link(destination: url) {
                    Text(repository)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .font(.callout)
                .buttonStyle(.borderless)
                .tint(.rxAccent)
                .help(url.absoluteString)
            }
        }
    }
}

/// The library, its repository and license over the license's full text,
/// monospaced and selectable via native TextKit tiling.
private struct LibraryLicenseView: View {
    let library: LibraryNotice

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(library.name)
                    .font(.title2.weight(.semibold))
                if let url = library.url, let repository = library.repository {
                    Link(destination: url) {
                        Label(repository, systemImage: "arrow.up.right.square")
                            .foregroundStyle(.rxAccent)
                    }
                    .help(url.absoluteString)
                }
                Text([library.version, library.license ?? String(localized: "No license file")].compactMap(\.self).joined(separator: " · "))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            Divider()
            ReadOnlyDocumentTextView(
                text: library.text,
                monospaced: true,
                accessibilityTitle: library.name
            )
        }
        #if os(macOS)
            .background(RXWindowBackground().ignoresSafeArea())
            // Over anything but a list the toolbar would always have its own.
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        #else
            .background(RXBackdrop().ignoresSafeArea())
        #endif
            .navigationTitle(library.name)
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}
