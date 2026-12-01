import SwiftUI

struct DownloadsScreen: View {
    private enum LibraryState {
        case loading, failed
        case loaded([DownloadLibrary.Entry])
    }

    let browser: Browser
    let latestDownload: UUID?
    @Environment(\.dismiss) private var dismiss
    @State private var state = LibraryState.loading
    @State private var query = ""

    var body: some View {
        NavigationStack {
            Group {
                switch state {
                case .loading:
                    ProgressView()
                case .failed:
                    VStack(spacing: 12) {
                        Text(NSLocalizedString("Could not read downloaded files.", comment: ""))
                        Button(NSLocalizedString("Try again", comment: "")) { Task { await load() } }
                            .buttonStyle(.bordered)
                    }
                    .padding()
                case .loaded(let files):
                    fileList(files)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(NSLocalizedString("Downloads", comment: ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(NSLocalizedString("Done", comment: "")) { dismiss() }
                }
            }
        }
        .task(id: latestDownload) { await load() }
    }

    private func fileList(_ files: [DownloadLibrary.Entry]) -> some View {
        let visible = DownloadLibrary.matching(query, in: files)
        return List(visible) { file in
            Button {
                browser.openDownloadedFile(DownloadedFile(url: file.url), browsing: visible.map(\.url))
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "doc")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(file.name).font(.body)
                        if let date = file.date {
                            Text(date, style: .date)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 8)
                    if let size = file.size {
                        Text(Int64(size), format: .byteCount(style: .file))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .foregroundStyle(.primary)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("downloads.file.\(file.name)")
        }
        .refreshable { await load() }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: Text(NSLocalizedString("Search filenames", comment: "")))
        .overlay {
            if visible.isEmpty {
                Text(files.isEmpty
                     ? NSLocalizedString("No downloaded files yet.", comment: "")
                     : NSLocalizedString("No matching files.", comment: ""))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding()
                    .allowsHitTesting(false)
            }
        }
    }

    @MainActor
    private func load() async {
        do {
            let folder = try browser.downloadsDirectory()
            let entries = try await Task.detached(priority: .userInitiated) {
                try DownloadLibrary.entries(in: folder)
            }.value
            guard !Task.isCancelled else { return }
            state = .loaded(entries)
        } catch {
            guard !Task.isCancelled else { return }
            state = .failed
        }
    }
}
