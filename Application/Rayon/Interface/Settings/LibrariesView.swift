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
import SwiftUI

/// Where About's Libraries row goes.
struct LibrariesPage: Hashable {}

struct LibrariesView: View {
    @State private var search = ""
    #if os(iOS)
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
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search libraries", text: $search)
                        .textFieldStyle(.plain)
                    if !search.isEmpty {
                        Button {
                            search = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.rxSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.rxHairline, lineWidth: 0.75)
                )
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 6)

                List(libraries) { library in
                    NavigationLink(value: library) {
                        LibraryRow(library: library)
                    }
                    .rxListRow()
                }
                .scrollContentBackground(.hidden)
                .overlay { emptySearch }
            }
            .background(RXWindowBackground().ignoresSafeArea())
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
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
                .help(url.absoluteString)
            }
        }
        .badge(Text(library.license ?? String(localized: "No license file")))
    }
}

/// The library, its repository and license over the license's full text,
/// monospaced and selectable.
private struct LibraryLicenseView: View {
    let library: LibraryNotice

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(library.name)
                        .font(.title2.weight(.semibold))
                    if let url = library.url, let repository = library.repository {
                        Link(destination: url) {
                            Label(repository, systemImage: "arrow.up.right.square")
                        }
                        .help(url.absoluteString)
                    }
                    Text([library.version, library.license ?? String(localized: "No license file")].compactMap(\.self).joined(separator: " · "))
                        .foregroundStyle(.secondary)
                }
                Divider()
                Text(library.text)
                    .font(Self.textFont)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .scrollContentBackground(.hidden)
        #if os(macOS)
            .background(RXWindowBackground().ignoresSafeArea())
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        #else
            .background(RXBackdrop().ignoresSafeArea())
        #endif
            .navigationTitle(library.name)
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    /// Small enough on the Mac that an 80-column license keeps its lines.
    #if os(macOS)
        private static let textFont = Font.subheadline.monospaced()
    #else
        private static let textFont = Font.footnote.monospaced()
    #endif
}
