import SwiftUI
import Combine

struct DownloadsScreen: View {
    private enum StatePhase: Equatable {
        case loading, failed, loaded
    }

    private enum LibraryState: Equatable {
        case loading, failed
        case loaded([DownloadLibrary.Entry])

        var phase: StatePhase {
            switch self {
            case .loading: return .loading
            case .failed: return .failed
            case .loaded: return .loaded
            }
        }
    }

    private enum FileCategory: String, CaseIterable, Identifiable {
        case all
        case images
        case documents
        case archives

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: return NSLocalizedString("All", comment: "")
            case .images: return NSLocalizedString("Images", comment: "")
            case .documents: return NSLocalizedString("Documents", comment: "")
            case .archives: return NSLocalizedString("Archives", comment: "")
            }
        }

        static func category(for entry: DownloadLibrary.Entry) -> FileCategory {
            switch entry.symbolName {
            case "photo": return .images
            case "archivebox": return .archives
            default: return .documents
            }
        }
    }

    let browser: Browser
    let downloadState: BrowserDownloadState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Namespace private var filterNamespace

    @State private var state = LibraryState.loading
    @State private var query = ""
    @AppStorage("downloadsSortOrder") private var sortOrderRaw = DownloadLibrary.SortOrder.newest.rawValue
    @State private var selectedCategory: FileCategory = .all
    @State private var visibleFiles: [DownloadLibrary.Entry] = []
    @State private var hasActiveDownloads = false
    @State private var hasReceivedActiveDownloadState = false
    @State private var containerWidth: CGFloat = 0
    @State private var confirmClearAll = false
    @State private var isClearingAll = false
    @State private var loadGeneration: UInt64 = 0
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

    private func categories(for files: [DownloadLibrary.Entry]) -> [FileCategory] {
        guard files.count >= 3 else { return [] }
        let present = Set(files.map(FileCategory.category(for:)))
        guard present.count >= 2 else { return [] }
        return [.all] + FileCategory.allCases.filter { $0 != .all && present.contains($0) }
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

    private func computeVisible(from files: [DownloadLibrary.Entry],
                                category: FileCategory,
                                query: String,
                                order: DownloadLibrary.SortOrder) -> [DownloadLibrary.Entry] {
        let categoryFiltered = category == .all
            ? files
            : files.filter { FileCategory.category(for: $0) == category }
        return DownloadLibrary.sorted(DownloadLibrary.matching(query, in: categoryFiltered), by: order)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                switch state {
                case .loading:
                    DownloadsSkeletonList(reduceMotion: reduceMotion)
                        .transition(.opacity)
                case .failed:
                    VStack(spacing: 16) {
                        ZStack {
                            Circle()
                                .fill(Color.white.opacity(0.08))
                                .frame(width: 56, height: 56)
                            Image(systemName: "exclamationmark.triangle")
                                .font(.system(size: 24, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityHidden(true)
                        Text(NSLocalizedString("Could not read downloaded files.", comment: ""))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button {
                            state = .loading
                            Task { await load() }
                        } label: {
                            Text(NSLocalizedString("Try again", comment: ""))
                                .frame(minWidth: 120, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(24)
                    .transition(.opacity)
                case .loaded(let files):
                    fileList(files)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear {
                            if abs(containerWidth - proxy.size.width) > 0.5 {
                                containerWidth = proxy.size.width
                            }
                        }
                        .onChange(of: proxy.size.width) { newWidth in
                            if abs(containerWidth - newWidth) > 0.5 {
                                containerWidth = newWidth
                            }
                        }
                }
            }
            .animation(MotionTokens.SwiftUIMotion.standard(reduceMotion: reduceMotion), value: state.phase)
            .navigationTitle(NSLocalizedString("Downloads", comment: ""))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: Text(NSLocalizedString("Search filenames", comment: "")))
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if isClearingAll {
                        ProgressView()
                            .accessibilityIdentifier("downloads.clearing")
                    } else if !loadedFiles.isEmpty {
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
                            .disabled(isClearingAll)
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
                .disabled(isClearingAll)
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
        .task { await load() }
        .onReceive(downloadState.$downloadCount.map { $0 > 0 }.removeDuplicates()) { active in
            if !hasReceivedActiveDownloadState {
                hasReceivedActiveDownloadState = true
                hasActiveDownloads = active
                return
            }
            guard hasActiveDownloads != active else { return }
            withAnimation(
                active
                    ? MotionTokens.SwiftUIMotion.standard(reduceMotion: reduceMotion)
                    : MotionTokens.SwiftUIMotion.exit(reduceMotion: reduceMotion)
            ) {
                hasActiveDownloads = active
            }
        }
        .onReceive(downloadState.$download.map { $0?.id }.removeDuplicates().dropFirst()) { id in
            guard id != nil else { return }
            Task { await load() }
        }
        .onChange(of: query) { newQuery in
            visibleFiles = computeVisible(from: loadedFiles, category: selectedCategory, query: newQuery, order: sortOrder)
        }
        .onChange(of: sortOrderRaw) { raw in
            let nextOrder = DownloadLibrary.SortOrder(rawValue: raw) ?? .newest
            let nextVisible = computeVisible(from: loadedFiles, category: selectedCategory, query: query, order: nextOrder)
            withAnimation(MotionTokens.SwiftUIMotion.snappy(reduceMotion: reduceMotion)) {
                visibleFiles = nextVisible
            }
        }
    }

    private func fileList(_ files: [DownloadLibrary.Entry]) -> some View {
        let categories = self.categories(for: files)
        let visible = visibleFiles
        let showInlineActions = !dynamicTypeSize.isAccessibilitySize
        let isWide = !dynamicTypeSize.isAccessibilitySize
            && (containerWidth > 0 ? containerWidth >= 500 : horizontalSizeClass == .regular)
        return List {
            if hasActiveDownloads {
                DownloadsActiveSection(browser: browser, downloadState: downloadState)
            }

            if !categories.isEmpty {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(categories) { category in
                                let selected = selectedCategory == category
                                Button {
                                    guard selectedCategory != category else { return }
                                    let nextVisible = computeVisible(from: files, category: category, query: query, order: sortOrder)
                                    withAnimation(MotionTokens.SwiftUIMotion.snappy(reduceMotion: reduceMotion)) {
                                        selectedCategory = category
                                        visibleFiles = nextVisible
                                    }
                                } label: {
                                    Text(category.title)
                                        .font(.subheadline.weight(selected ? .semibold : .medium))
                                        .foregroundStyle(selected ? Color.black : Color.primary)
                                        .padding(.horizontal, 14)
                                        .frame(minHeight: 34)
                                        .background {
                                            if selected {
                                                if reduceMotion {
                                                    Capsule().fill(Color.white)
                                                } else {
                                                    Capsule()
                                                        .fill(Color.white)
                                                        .matchedGeometryEffect(id: "downloadsFilterPill", in: filterNamespace)
                                                }
                                            } else {
                                                Capsule()
                                                    .fill(Color.white.opacity(0.10))
                                            }
                                        }
                                        .frame(minHeight: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(selected ? .isSelected : [])
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            }

            if !visible.isEmpty {
                let chatCanAttach = browser.canAttachToActiveChat
                Section {
                    ForEach(visible) { file in
                        let canAttach = chatCanAttach && DownloadLibrary.canAttachToChat(file)
                        DownloadFileRow(
                            file: file,
                            canAttach: canAttach,
                            showInlineActions: showInlineActions,
                            isWide: isWide,
                            onOpen: { open(file, browsing: visible.map(\.url)) },
                            onAttach: { browser.attachDownloadedFile(file.url) },
                            onShare: { share(file) }
                        )
                        .listRowInsets(EdgeInsets(
                            top: 6,
                            leading: 14,
                            bottom: 6,
                            trailing: showInlineActions ? 4 : 14
                        ))
                        .swipeActions(edge: .leading, allowsFullSwipe: false) {
                            if canAttach {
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
                            if canAttach {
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
                } header: {
                    HStack(spacing: 8) {
                        Text(summaryText(for: visible))
                            .font(.footnote.monospacedDigit().weight(.medium))
                            .textCase(nil)
                        Spacer(minLength: 8)
                        Menu {
                            Picker(NSLocalizedString("Sort by", comment: ""), selection: sortOrderBinding) {
                                ForEach(DownloadLibrary.SortOrder.allCases, id: \.self) { order in
                                    Text(sortTitle(order)).tag(order)
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.up.arrow.down")
                                Text(sortTitle(sortOrder))
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .textCase(nil)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(0.08), in: Capsule())
                            .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                            .contentShape(Rectangle())
                        }
                    }
                }
            } else if !files.isEmpty || !hasActiveDownloads {
                let hasActiveFilter = selectedCategory != .all || !query.isEmpty
                DownloadsEmptySection(
                    isLibraryEmpty: files.isEmpty,
                    hasActiveFilter: hasActiveFilter,
                    onResetFilters: {
                        let nextVisible = computeVisible(from: files, category: .all, query: "", order: sortOrder)
                        withAnimation(MotionTokens.SwiftUIMotion.snappy(reduceMotion: reduceMotion)) {
                            selectedCategory = .all
                            query = ""
                            visibleFiles = nextVisible
                        }
                    }
                )
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { await load() }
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
            loadGeneration &+= 1
            let remaining = files.filter { $0.url != entry.url }
            let nextCategory = categories(for: remaining).contains(selectedCategory) ? selectedCategory : .all
            let nextVisible = computeVisible(from: remaining, category: nextCategory, query: query, order: sortOrder)
            withAnimation(MotionTokens.SwiftUIMotion.standard(reduceMotion: reduceMotion)) {
                selectedCategory = nextCategory
                state = .loaded(remaining)
                visibleFiles = nextVisible
            }
        } catch {
            alertMessage = NSLocalizedString("Could not delete file.", comment: "")
        }
    }

    @MainActor
    private func clearAll() {
        guard !isClearingAll else { return }
        isClearingAll = true
        loadGeneration &+= 1
        let generation = loadGeneration
        Task { @MainActor in
            defer { isClearingAll = false }
            do {
                try await browser.deleteAllDownloadedFilesAsync()
                if generation == loadGeneration {
                    loadGeneration &+= 1
                    withAnimation(MotionTokens.SwiftUIMotion.standard(reduceMotion: reduceMotion)) {
                        query = ""
                        selectedCategory = .all
                        state = .loaded([])
                        visibleFiles = []
                    }
                } else {
                    await load()
                }
            } catch {
                alertMessage = NSLocalizedString("Could not delete file.", comment: "")
                await load()
            }
        }
    }

    @MainActor
    private func load() async {
        loadGeneration &+= 1
        let generation = loadGeneration
        do {
            let folder = try browser.downloadsDirectory()
            let entries = try await Task.detached(priority: .userInitiated) {
                try DownloadLibrary.entries(in: folder)
            }.value
            guard !Task.isCancelled, generation == loadGeneration else { return }
            let nextCategory = categories(for: entries).contains(selectedCategory) ? selectedCategory : .all
            selectedCategory = nextCategory
            state = .loaded(entries)
            visibleFiles = computeVisible(from: entries, category: nextCategory, query: query, order: sortOrder)
        } catch {
            guard !Task.isCancelled, generation == loadGeneration else { return }
            state = .failed
        }
    }
}

/// Isolated observer for 10 Hz download progress updates so active downloads
/// never re-render or re-sort the completed file list below.
private struct DownloadsActiveSection: View {
    let browser: Browser
    @ObservedObject var downloadState: BrowserDownloadState

    var body: some View {
        Section(NSLocalizedString("In progress", comment: "")) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(downloadState.downloadCount > 1
                         ? String(format: NSLocalizedString("Downloading %d files…", comment: ""), downloadState.downloadCount)
                         : (downloadState.activeDownloadName ?? NSLocalizedString("Downloading file…", comment: "")))
                        .font(.body)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let fraction = downloadState.downloadProgress {
                        ProgressView(value: fraction)
                    } else {
                        ProgressView()
                    }
                }
                Spacer(minLength: 8)
                if let fraction = downloadState.downloadProgress {
                    Text(fraction, format: .percent.precision(.fractionLength(0)))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if downloadState.canCancelDownloads {
                    Button {
                        browser.cancelActiveDownloads()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text(NSLocalizedString("Cancel downloads", comment: "")))
                }
            }
            .padding(.vertical, 2)
        }
    }
}

private struct DownloadsEmptySection: View {
    let isLibraryEmpty: Bool
    let hasActiveFilter: Bool
    let onResetFilters: () -> Void

    var body: some View {
        Section {
            VStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Color.white.opacity(0.07))
                        .frame(width: 56, height: 56)
                    Image(systemName: isLibraryEmpty ? "arrow.down.circle" : "magnifyingglass")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .accessibilityHidden(true)
                Text(isLibraryEmpty
                     ? NSLocalizedString("No downloaded files yet.", comment: "")
                     : NSLocalizedString("No matching files.", comment: ""))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if !isLibraryEmpty && hasActiveFilter {
                    Button(action: onResetFilters) {
                        Text(NSLocalizedString("Show all files", comment: ""))
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .padding(.top, 2)
                    .accessibilityIdentifier("downloads.showAllFiles")
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.vertical, 36)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
    }
}

private struct DownloadFileRow: View {
    let file: DownloadLibrary.Entry
    let canAttach: Bool
    let showInlineActions: Bool
    let isWide: Bool
    let onOpen: () -> Void
    let onAttach: () -> Void
    let onShare: () -> Void

    private var badgeTint: Color {
        switch file.symbolName {
        case "photo": return .indigo
        case "doc.richtext": return .red
        case "tablecells": return .green
        case "archivebox": return .orange
        case "waveform": return .pink
        case "film": return .purple
        case "doc.text": return .blue
        default: return .gray
        }
    }

    private func extensionTagBadge(_ tag: String) -> some View {
        Text(tag)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .fixedSize(horizontal: true, vertical: false)
    }

    private func sizeText(_ size: Int) -> some View {
        Text(Int64(size), format: .byteCount(style: .file))
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: true, vertical: false)
    }

    private var metadataDot: some View {
        Text("·")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func dateText(_ date: Date, wide: Bool) -> some View {
        Text(wide
             ? date.formatted(date: .abbreviated, time: .shortened)
             : date.formatted(.dateTime.month(.abbreviated).day().hour().minute()))
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var metadataLine: some View {
        if isWide {
            if file.fileExtensionTag != nil || file.date != nil {
                HStack(spacing: 5) {
                    if let tag = file.fileExtensionTag {
                        extensionTagBadge(tag)
                    }
                    if let date = file.date {
                        dateText(date, wide: true)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }
        } else if let size = file.size, let date = file.date {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 5) {
                    if let tag = file.fileExtensionTag {
                        extensionTagBadge(tag)
                    }
                    sizeText(size)
                    metadataDot
                    dateText(date, wide: false)
                        .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        if let tag = file.fileExtensionTag {
                            extensionTagBadge(tag)
                        }
                        sizeText(size)
                    }
                    dateText(date, wide: false)
                        .lineLimit(2)
                        .truncationMode(.tail)
                }
            }
        } else if let date = file.date {
            if let tag = file.fileExtensionTag {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 5) {
                        extensionTagBadge(tag)
                        dateText(date, wide: false)
                            .lineLimit(1)
                    }
                    .fixedSize(horizontal: true, vertical: false)

                    VStack(alignment: .leading, spacing: 2) {
                        extensionTagBadge(tag)
                        dateText(date, wide: false)
                            .lineLimit(2)
                            .truncationMode(.tail)
                    }
                }
            } else {
                dateText(date, wide: false)
                    .lineLimit(2)
                    .truncationMode(.tail)
            }
        } else if file.fileExtensionTag != nil || file.size != nil {
            HStack(spacing: 5) {
                if let tag = file.fileExtensionTag {
                    extensionTagBadge(tag)
                }
                if let size = file.size {
                    sizeText(size)
                }
            }
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onOpen) {
                HStack(spacing: 12) {
                    Image(systemName: file.symbolName)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(badgeTint == .gray ? Color.secondary : badgeTint)
                        .frame(width: 38, height: 38)
                        .background(
                            badgeTint.opacity(0.16),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(badgeTint.opacity(0.24), lineWidth: 0.5)
                        )
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(file.name)
                            .font(.body.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .layoutPriority(1)

                        metadataLine
                    }
                    .layoutPriority(1)

                    Spacer(minLength: 6)

                    if isWide, let size = file.size {
                        Text(Int64(size), format: .byteCount(style: .file))
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: true, vertical: false)
                            .frame(minWidth: 64, alignment: .trailing)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("downloads.file.\(file.name)")

            if showInlineActions {
                HStack(spacing: 0) {
                    if canAttach {
                        Button(action: onAttach) {
                            Image(systemName: "paperclip")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.indigo)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text(NSLocalizedString("Attach to chat", comment: "")))
                    }
                    Button(action: onShare) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text(NSLocalizedString("Share", comment: "")))
                }
            }
        }
    }
}

private struct DownloadsSkeletonList: View {
    let reduceMotion: Bool
    @State private var pulse = false

    var body: some View {
        List {
            Section {
                ForEach(0..<4, id: \.self) { index in
                    HStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                            .frame(width: 38, height: 38)
                        VStack(alignment: .leading, spacing: 6) {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color.white.opacity(0.10))
                                .frame(width: index.isMultiple(of: 2) ? 180 : 140, height: 14)
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color.white.opacity(0.06))
                                .frame(width: 110, height: 10)
                        }
                        Spacer()
                    }
                    .frame(minHeight: 46)
                    .listRowInsets(EdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14))
                }
            } header: {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                        .frame(width: 96, height: 12)
                    Spacer(minLength: 8)
                    Capsule()
                        .fill(Color.white.opacity(0.08))
                        .frame(width: 72, height: 26)
                }
                .frame(minHeight: 44)
            }
        }
        .listStyle(.insetGrouped)
        .opacity(reduceMotion ? 0.85 : (pulse ? 0.55 : 0.92))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }
}
