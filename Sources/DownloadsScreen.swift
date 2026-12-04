import SwiftUI

struct DownloadsScreen: View {
    private enum LibraryState: Equatable {
        case loading, failed
        case loaded([DownloadLibrary.Entry])
    }

    let browser: Browser
    @ObservedObject var status: BrowserStatus
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var state = LibraryState.loading
    @State private var query = ""
    @AppStorage("downloadsSortOrder") private var sortOrderRaw = DownloadLibrary.SortOrder.newest.rawValue
    @State private var confirmClearAll = false
    @State private var alertMessage: String?

    private var sortOrder: DownloadLibrary.SortOrder {
        DownloadLibrary.SortOrder(rawValue: sortOrderRaw) ?? .newest
    }

    private var sortOrderBinding: Binding<DownloadLibrary.SortOrder> {
        Binding(
            get: { DownloadLibrary.SortOrder(rawValue: sortOrderRaw) ?? .newest },
            set: { sortOrderRaw = $0.rawValue }
        )
    }

    private var loadedFiles: [DownloadLibrary.Entry] {
        if case .loaded(let files) = state { return files }
        return []
    }

    private func sortTitle(_ order: DownloadLibrary.SortOrder) -> String {
        switch order {
        case .newest: return NSLocalizedString("Newest", comment: "")
        case .name: return NSLocalizedString("Name", comment: "")
        case .largest: return NSLocalizedString("Largest", comment: "")
        }
    }

    private func summaryText(for entries: [DownloadLibrary.Entry]) -> String {
        let totalSize = ByteCountFormatter.string(fromByteCount: DownloadLibrary.totalBytes(of: entries), countStyle: .file)
        if entries.count == 1 {
            return String(format: NSLocalizedString("1 file · %@", comment: ""), totalSize)
        }
        return String(format: NSLocalizedString("%d files · %@", comment: ""), entries.count, totalSize)
    }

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
                ToolbarItem(placement: .navigationBarLeading) {
                    if !loadedFiles.isEmpty {
                        Menu {
                            Picker(NSLocalizedString("Sort by", comment: ""), selection: sortOrderBinding) {
                                ForEach(DownloadLibrary.SortOrder.allCases, id: \.self) { order in
                                    Text(sortTitle(order)).tag(order)
                                }
                            }
                            Divider()
                            Button(role: .destructive) {
                                confirmClearAll = true
                            } label: {
                                Label(NSLocalizedString("Clear all downloads", comment: ""), systemImage: "trash")
                            }
                        } label: {
                            Label(NSLocalizedString("More options", comment: ""), systemImage: "ellipsis.circle")
                        }
                        .accessibilityIdentifier("downloads.more")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(NSLocalizedString("Done", comment: "")) { dismiss() }
                }
            }
            .confirmationDialog(
                NSLocalizedString("Clear all downloads?", comment: ""),
                isPresented: $confirmClearAll,
                titleVisibility: .visible
            ) {
                Button(NSLocalizedString("Clear all downloads", comment: ""), role: .destructive) {
                    clearAll()
                }
                Button(NSLocalizedString("Cancel", comment: ""), role: .cancel) {}
            } message: {
                Text(summaryText(for: loadedFiles))
            }
            .alert(alertMessage ?? "", isPresented: Binding(
                get: { alertMessage != nil },
                set: { if !$0 { alertMessage = nil } }
            )) {
                Button(NSLocalizedString("OK", comment: ""), role: .cancel) {}
            }
        }
        .task(id: status.download?.id) { await load() }
    }

    private func fileList(_ files: [DownloadLibrary.Entry]) -> some View {
        let visible = DownloadLibrary.sorted(DownloadLibrary.matching(query, in: files), by: sortOrder)
        let showEmptyOverlay = visible.isEmpty && status.downloadCount == 0
        return List {
            if status.downloadCount > 0 {
                Section(NSLocalizedString("In progress", comment: "")) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(status.downloadCount > 1
                                 ? String(format: NSLocalizedString("Downloading %d files…", comment: ""), status.downloadCount)
                                 : (status.activeDownloadName ?? NSLocalizedString("Downloading file…", comment: "")))
                                .font(.body)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            if let fraction = status.downloadProgress {
                                ProgressView(value: fraction)
                            } else {
                                ProgressView()
                            }
                        }
                        Spacer(minLength: 8)
                        if let fraction = status.downloadProgress {
                            Text(fraction, format: .percent.precision(.fractionLength(0)))
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        if status.canCancelDownloads {
                            Button {
                                browser.cancelActiveDownloads()
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 22))
                                    .foregroundStyle(.secondary)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(NSLocalizedString("Cancel downloads", comment: "")))
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            if !visible.isEmpty {
                Section {
                    ForEach(visible) { file in
                        Button {
                            open(file, browsing: visible.map(\.url))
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
                                        Text(date.formatted(date: .abbreviated, time: .shortened))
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
                        .swipeActions(edge: .leading, allowsFullSwipe: false) {
                            if browser.canAttachToActiveChat, DownloadLibrary.canAttachToChat(file) {
                                Button {
                                    browser.attachDownloadedFile(file.url)
                                } label: {
                                    Label(NSLocalizedString("Attach to chat", comment: ""), systemImage: "paperclip")
                                }
                                .tint(.indigo)
                            }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                delete(file, from: files)
                            } label: {
                                Label(NSLocalizedString("Delete", comment: ""), systemImage: "trash")
                            }
                            Button {
                                share(file)
                            } label: {
                                Label(NSLocalizedString("Share", comment: ""), systemImage: "square.and.arrow.up")
                            }
                            .tint(.blue)
                        }
                        .contextMenu {
                            Button {
                                open(file, browsing: visible.map(\.url))
                            } label: {
                                Label(NSLocalizedString("Open", comment: ""), systemImage: "eye")
                            }
                            if browser.canAttachToActiveChat, DownloadLibrary.canAttachToChat(file) {
                                Button {
                                    browser.attachDownloadedFile(file.url)
                                } label: {
                                    Label(NSLocalizedString("Attach to chat", comment: ""), systemImage: "paperclip")
                                }
                            }
                            Button {
                                share(file)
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
                } footer: {
                    Text(summaryText(for: visible))
                        .font(.footnote.monospacedDigit())
                        .padding(.top, 4)
                }
            } else if status.downloadCount > 0 && !files.isEmpty {
                Section {
                    Text(NSLocalizedString("No matching files.", comment: ""))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 12)
                }
            }
        }
        .refreshable { await load() }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: Text(NSLocalizedString("Search filenames", comment: "")))
        .overlay {
            if showEmptyOverlay {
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
        .animation(.easeOut(duration: 0.14), value: showEmptyOverlay)
    }

    @MainActor
    private func open(_ entry: DownloadLibrary.Entry, browsing: [URL]) {
        if !browser.openDownloadedFile(DownloadedFile(url: entry.url), browsing: browsing) {
            alertMessage = NSLocalizedString("Downloaded file is no longer available.", comment: "")
            Task { await load() }
        }
    }

    @MainActor
    private func share(_ entry: DownloadLibrary.Entry) {
        if !browser.shareDownloadedFile(DownloadedFile(url: entry.url)) {
            alertMessage = NSLocalizedString("Downloaded file is no longer available.", comment: "")
            Task { await load() }
        }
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
            alertMessage = NSLocalizedString("Could not delete file.", comment: "")
        }
    }

    @MainActor
    private func clearAll() {
        do {
            try browser.deleteAllDownloadedFiles()
            query = ""
            withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.28, dampingFraction: 0.92)) {
                state = .loaded([])
            }
        } catch {
            alertMessage = NSLocalizedString("Could not delete file.", comment: "")
            Task { await load() }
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
