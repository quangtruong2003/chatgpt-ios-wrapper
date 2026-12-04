import SwiftUI

struct DownloadsScreen: View {
    private enum LibraryState: Equatable {
        case loading, failed
        case loaded([DownloadLibrary.Entry])
    }

    let browser: Browser
    let latestDownload: UUID?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var state = LibraryState.loading
    @State private var query = ""
    @State private var deleteFailed = false

    var body: some View {
        NavigationStack {
            Group {
                switch state {
                case .loading:
                    ProgressView()
                        .transition(.opacity)
                case .failed:
                    VStack(spacing: 12) {
                        Text(NSLocalizedString("Could not read downloaded files.", comment: ""))
                        Button(NSLocalizedString("Try again", comment: "")) { Task { await load() } }
                            .buttonStyle(.bordered)
                    }
                    .padding()
                    .transition(.opacity)
                case .loaded(let files):
                    fileList(files)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.easeOut(duration: reduceMotion ? 0.12 : 0.18), value: state)
            .navigationTitle(NSLocalizedString("Downloads", comment: ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(NSLocalizedString("Done", comment: "")) { dismiss() }
                }
            }
            .alert(NSLocalizedString("Could not delete file.", comment: ""), isPresented: $deleteFailed) {
                Button(NSLocalizedString("OK", comment: ""), role: .cancel) {}
            }
        }
        .task(id: latestDownload) { await load() }
    }

    private func fileList(_ files: [DownloadLibrary.Entry]) -> some View {
        let visible = DownloadLibrary.matching(query, in: files)
        return List {
            ForEach(visible) { file in
                Button {
                    browser.openDownloadedFile(DownloadedFile(url: file.url), browsing: visible.map(\.url))
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: file.symbolName)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 34, height: 34)
                            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(file.name)
                                .font(.body)
                                .lineLimit(2)
                            if let date = file.date {
                                Text(date, style: .date)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 8)
                        if let size = file.size {
                            Text(Int64(size), format: .byteCount(style: .file))
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .foregroundStyle(.primary)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("downloads.file.\(file.name)")
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button(role: .destructive) {
                        delete(file, from: files)
                    } label: {
                        Label(NSLocalizedString("Delete", comment: ""), systemImage: "trash")
                    }
                    Button {
                        browser.shareDownloadedFile(DownloadedFile(url: file.url))
                    } label: {
                        Label(NSLocalizedString("Share", comment: ""), systemImage: "square.and.arrow.up")
                    }
                    .tint(.blue)
                }
                .contextMenu {
                    Button {
                        browser.openDownloadedFile(DownloadedFile(url: file.url), browsing: visible.map(\.url))
                    } label: {
                        Label(NSLocalizedString("Open", comment: ""), systemImage: "eye")
                    }
                    Button {
                        browser.shareDownloadedFile(DownloadedFile(url: file.url))
                    } label: {
                        Label(NSLocalizedString("Share", comment: ""), systemImage: "square.and.arrow.up")
                    }
                    Divider()
                    Button(role: .destructive) {
                        delete(file, from: files)
                    } label: {
                        Label(NSLocalizedString("Delete", comment: ""), systemImage: "trash")
                    }
                }
            }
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
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.14), value: visible.isEmpty)
    }

    @MainActor
    private func delete(_ entry: DownloadLibrary.Entry, from files: [DownloadLibrary.Entry]) {
        do {
            try browser.deleteDownloadedFile(entry.url)
            let remaining = files.filter { $0.url != entry.url }
            withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.28, dampingFraction: 0.92)) {
                state = .loaded(remaining)
            }
        } catch {
            deleteFailed = true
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
