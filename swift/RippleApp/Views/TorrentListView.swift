import AppKit
import RippleCore
import SwiftUI
import UniformTypeIdentifiers

struct TorrentListView: View {
    @Bindable var store: TorrentStore
    @Binding var columnVisibility: NavigationSplitViewVisibility
    let onAddTapped: () -> Void
    let onOpenTorrentFile: () -> Void
    let onEnqueueAddRequests: ([AddTorrentSheetRequest]) -> Void
    let onRequestDelete: ([TorrentSummary]) -> Void

    @State private var isDropTargeted = false

    var body: some View {
        ZStack(alignment: .bottom) {
            contentArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            floatingControlBar
                .padding(.horizontal, 18)
                .padding(.bottom, 16)

            if isDropTargeted {
                dropOverlay
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .animation(.snappy(duration: 0.2), value: isDropTargeted)
        .animation(.snappy(duration: 0.18), value: visibleSelectedSummaries.isEmpty)
        .onDrop(of: [.fileURL, .url, .plainText], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
        }
        .navigationTitle(store.sidebarDestination.title)
        .navigationSubtitle(subtitleText)
        .toolbar {
            ToolbarItem(placement: .principal) {
                ZStack {
                    if store.isSearching {
                        toolbarSearchField
                    } else {
                        Color.clear
                            .frame(width: 1, height: 30)
                            .allowsHitTesting(false)
                    }
                }
                .frame(height: 30)
            }
            .sharedBackgroundVisibility(.hidden)
        }
    }

    @ViewBuilder
    private var contentArea: some View {
        let items = store.filteredTorrents
        let hasPending = !store.pendingAdditions.isEmpty
        let hasSearchQuery = store.isSearching
            && !store.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        if store.torrents.isEmpty && !hasPending {
            ContentUnavailableView {
                Label("No Download Tasks", systemImage: "water.waves")
            } description: {
                Text("Paste a magnet link or drop a .torrent file into the window to start.")
            } actions: {
                HStack(spacing: 10) {
                    Button("Add Magnet Link", action: onAddTapped)
                        .buttonStyle(.borderedProminent)
                    Button("Open .torrent File", action: onOpenTorrentFile)
                        .buttonStyle(.bordered)
                }
            }
            .padding(.bottom, 76)
        } else if items.isEmpty && !hasPending {
            if hasSearchQuery {
                ContentUnavailableView.search(text: store.searchText)
                    .padding(.bottom, 76)
            } else {
                ContentUnavailableView {
                    Label(
                        RippleL10n.format("No Tasks in \"%@\"", store.selectedFilter.title),
                        systemImage: store.selectedFilter.symbolName
                    )
                } description: {
                    Text("No download tasks match the current filter.")
                } actions: {
                    if store.selectedFilter != .all {
                        Button("View All Tasks") {
                            store.selectedFilter = .all
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.bottom, 76)
            }
        } else {
            List(selection: $store.selectedTorrentIDs) {
                if hasPending {
                    Section("Resolving Magnet Metadata") {
                        ForEach(store.pendingAdditions) { pending in
                            HStack(spacing: 12) {
                                ProgressView()
                                    .controlSize(.small)
                                    .frame(width: 28, height: 28)

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(pending.label)
                                        .font(.body.weight(.medium))
                                        .lineLimit(1)
                                    Text("Fetching torrent metadata via DHT / Trackers (timeout 90s)…")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                Spacer()
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                ForEach(items) { torrent in
                    let isBatchContext = store.selectedTorrentIDs.count > 1
                        && store.selectedTorrentIDs.contains(torrent.id)
                    let batchTargets = isBatchContext ? store.selectedSummaries : [torrent]

                    TorrentRowView(
                        torrent: torrent,
                        batchCount: isBatchContext ? batchTargets.count : 1,
                        onTogglePauseResume: { store.togglePauseResume(torrent) },
                        onBatchResume: { store.resumeTorrents(Set(batchTargets.map(\.id))) },
                        onBatchPause: { store.pauseTorrents(Set(batchTargets.map(\.id))) },
                        onOpenInFinder: { store.openInFinder(torrent) },
                        onExportTorrent: { store.presentExportTorrentPanel(for: torrent) },
                        onCopyMagnet: { store.copyMagnetLink(torrent) },
                        onCopyHash: { store.copyInfoHash(torrent) },
                        onDelete: { onRequestDelete(batchTargets) }
                    )
                    .tag(torrent.id)
                    .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                }
            }
            .listStyle(.inset)
            .onKeyPress(.space) {
                guard !store.selectedTorrentIDs.isEmpty else { return .ignored }
                store.togglePauseResumeSelected()
                return .handled
            }
            .onKeyPress(.escape) {
                guard !store.selectedTorrentIDs.isEmpty else { return .ignored }
                store.selectedTorrentIDs.removeAll()
                return .handled
            }
            .onDeleteCommand {
                let targets = store.selectedSummaries
                if !targets.isEmpty {
                    onRequestDelete(targets)
                }
            }
            .safeAreaInset(edge: .bottom) {
                Color.clear.frame(height: 84)
            }
        }
    }

    private var isSidebarVisible: Bool {
        columnVisibility != .detailOnly
    }

    private var visibleSelectedSummaries: [TorrentSummary] {
        guard !store.selectedTorrentIDs.isEmpty else { return [] }
        return store.filteredTorrents.filter { store.selectedTorrentIDs.contains($0.id) }
    }

    private var floatingControlBar: some View {
        GlassEffectContainer(spacing: 16) {
            HStack(spacing: 12) {
                Button {
                    withAnimation(.snappy) {
                        columnVisibility = isSidebarVisible ? .detailOnly : .all
                    }
                } label: {
                    FloatingBarIconSurface(
                        systemImage: "sidebar.leading",
                        tint: .primary.opacity(0.75),
                        isActive: isSidebarVisible
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    isSidebarVisible
                        ? RippleL10n.string("Hide Sidebar")
                        : RippleL10n.string("Show Sidebar")
                )
                .help(
                    isSidebarVisible
                        ? RippleL10n.string("Hide Sidebar")
                        : RippleL10n.string("Show Sidebar")
                )

                Divider()
                    .frame(height: 22)
                    .opacity(0.4)

                Spacer(minLength: 8)

                Group {
                    let targets = visibleSelectedSummaries
                    if targets.isEmpty {
                        defaultFloatingActions
                    } else {
                        selectedFloatingActions(targets: targets)
                    }
                }

                Spacer(minLength: 8)

                Divider()
                    .frame(height: 22)
                    .opacity(0.4)

                Button {
                    withAnimation(.snappy) {
                        store.isInspectorPresented.toggle()
                    }
                } label: {
                    FloatingBarIconSurface(
                        systemImage: "sidebar.trailing",
                        tint: .primary.opacity(0.75),
                        isActive: store.isInspectorPresented
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    store.isInspectorPresented
                        ? RippleL10n.string("Hide Inspector")
                        : RippleL10n.string("Show Inspector")
                )
                .help(
                    store.isInspectorPresented
                        ? RippleL10n.string("Hide Inspector")
                        : RippleL10n.string("Show Inspector")
                )
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minWidth: 340, maxWidth: 480)
            .glassEffect(.regular, in: Capsule())
        }
    }

    private var defaultFloatingActions: some View {
        HStack(spacing: 18) {
            Button(action: onAddTapped) {
                FloatingBarIconSurface(systemImage: "plus")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(RippleL10n.string("Add"))
            .help("Add magnet link or URL (⌘N)")

            Menu {
                Picker("Sort By", selection: $store.sortOption) {
                    ForEach(TorrentSortOption.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                Divider()
                Toggle("Ascending", isOn: $store.sortAscending)
            } label: {
                FloatingBarIconSurface(systemImage: "arrow.up.arrow.down")
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(RippleL10n.string("Sort"))
            .help("Sort task list")

            Menu {
                Button("Resume All", systemImage: "play.fill") {
                    store.resumeAll()
                }
                Button("Pause All", systemImage: "pause.fill") {
                    store.pauseAll()
                }
                Divider()
                Button("Open .torrent File…", systemImage: "doc.badge.plus", action: onOpenTorrentFile)
            } label: {
                FloatingBarIconSurface(systemImage: "ellipsis.circle")
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(RippleL10n.string("More"))
            .help("More Actions")
        }
    }

    private func selectedFloatingActions(targets: [TorrentSummary]) -> some View {
        let anyActive = targets.contains {
            $0.status == .downloading || $0.status == .seeding || $0.status == .initializing
        }
        let count = Int64(targets.count)
        let pauseResumeLabel = anyActive ? RippleL10n.string("Pause") : RippleL10n.string("Resume")
        let pauseResumeHelp: String = {
            if targets.count > 1 {
                return anyActive
                    ? RippleL10n.format("Pause %lld selected tasks", count)
                    : RippleL10n.format("Resume %lld selected tasks", count)
            }
            return anyActive ? RippleL10n.string("Pause Task") : RippleL10n.string("Resume Task")
        }()

        return HStack(spacing: 18) {
            Button {
                let ids = Set(targets.map(\.id))
                if anyActive {
                    store.pauseTorrents(ids)
                } else {
                    store.resumeTorrents(ids)
                }
            } label: {
                FloatingBarIconSurface(systemImage: anyActive ? "pause.fill" : "play.fill")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(pauseResumeLabel)
            .help(pauseResumeHelp)

            Button {
                if let primary = targets.first(where: { $0.id == store.selectedTorrentID }) ?? targets.first {
                    store.openInFinder(primary)
                }
            } label: {
                FloatingBarIconSurface(systemImage: "folder")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(RippleL10n.string("Finder"))
            .help("Show in Finder")

            Button(role: .destructive) {
                onRequestDelete(targets)
            } label: {
                FloatingBarIconSurface(systemImage: "trash", tint: .red)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(RippleL10n.string("Delete"))
            .help(
                targets.count > 1
                    ? RippleL10n.format("Remove %lld selected tasks (⌘⌫)", count)
                    : RippleL10n.string("Remove Task…")
            )
        }
    }

    private var dropOverlay: some View {
        ZStack {
            Color.black.opacity(0.12)
                .ignoresSafeArea()

            VStack(spacing: 12) {
                Image(systemName: "arrow.down.doc.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(Color.accentColor)
                Text("Drop to Add Torrent or Magnet Link")
                    .font(.title3.weight(.semibold))
                Text("Supports .torrent files and magnet: links")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 36)
            .padding(.vertical, 28)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
    }

    private var toolbarSearchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)

            ToolbarSearchTextField(
                text: $store.searchText,
                placeholder: RippleL10n.string("Search name or InfoHash"),
                focusToken: store.searchFocusRequestID
            )
            .frame(maxWidth: .infinity)

            if !store.searchText.isEmpty {
                Button {
                    store.searchText = ""
                    store.requestSearchFocus()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear search")
            }
        }
        .padding(.horizontal, 10)
        .frame(width: 260, height: 30)
        .glassEffect(.regular, in: Capsule())
    }

    private var subtitleText: String {
        let total = store.torrents.count
        let pending = store.pendingAdditions.count
        let selected = store.selectedTorrentIDs.count
        let active = store.activeTransferCount
        if store.isSearching {
            let trimmed = store.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return RippleL10n.format("%lld matches", Int64(store.filteredTorrents.count))
            }
        }
        if total == 0 && pending == 0 {
            return RippleL10n.string("Ready")
        }
        var parts: [String] = [RippleL10n.format("%lld tasks", Int64(total))]
        if pending > 0 {
            parts.append(RippleL10n.format("%lld resolving", Int64(pending)))
        } else {
            parts.append(RippleL10n.format("%lld active", Int64(active)))
        }
        if selected > 1 {
            parts.append(RippleL10n.format("%lld selected", Int64(selected)))
        }
        return parts.joined(separator: " · ")
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var handled = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                handled = true
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    guard let url = Self.extractURL(from: item),
                          url.isFileURL,
                          url.pathExtension.lowercased() == "torrent" else {
                        return
                    }
                    Task { @MainActor in
                        onEnqueueAddRequests([AddTorrentSheetRequest(source: .torrentFile(url))])
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                handled = true
                provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
                    guard let url = Self.extractURL(from: item) else { return }
                    let scheme = url.scheme?.lowercased()
                    if url.isFileURL && url.pathExtension.lowercased() == "torrent" {
                        Task { @MainActor in
                            onEnqueueAddRequests([AddTorrentSheetRequest(source: .torrentFile(url))])
                        }
                    } else if scheme == "magnet" || ((scheme == "http" || scheme == "https") && url.pathExtension.lowercased() == "torrent") {
                        let raw = url.absoluteString
                        Task { @MainActor in
                            onEnqueueAddRequests([AddTorrentSheetRequest(source: .magnet(raw))])
                        }
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                handled = true
                provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                    let text: String?
                    if let string = item as? String {
                        text = string
                    } else if let data = item as? Data {
                        text = String(data: data, encoding: .utf8)
                    } else {
                        text = nil
                    }
                    guard let raw = text?.trimmingCharacters(in: .whitespacesAndNewlines),
                          MagnetLinkHelper.isSupportedDownloadInput(raw) else {
                        return
                    }
                    Task { @MainActor in
                        onEnqueueAddRequests([AddTorrentSheetRequest(source: .magnet(raw))])
                    }
                }
            }
        }
        return handled
    }

    nonisolated private static func extractURL(from item: NSSecureCoding?) -> URL? {
        if let url = item as? URL {
            return url
        }
        if let data = item as? Data {
            return URL(dataRepresentation: data, relativeTo: nil)
                ?? String(data: data, encoding: .utf8).flatMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
        if let text = item as? String {
            return URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }
}

private struct FloatingBarIconSurface: View {
    let systemImage: String
    var tint: Color = .primary
    var isActive: Bool = false

    @State private var isHovered = false

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 18, weight: .medium))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(isActive ? Color.accentColor : tint)
            .frame(width: 40, height: 40)
            .background(
                Circle()
                    .fill(hoverFill)
            )
            .contentShape(Circle())
            .onHover { hovering in
                isHovered = hovering
            }
    }

    private var hoverFill: Color {
        if isHovered {
            return Color.primary.opacity(0.09)
        }
        if isActive {
            return Color.accentColor.opacity(0.14)
        }
        return .clear
    }
}

private struct ToolbarSearchTextField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let focusToken: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> FocusableToolbarTextField {
        let field = FocusableToolbarTextField()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.textColor = .labelColor
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.placeholderString = placeholder
        field.stringValue = text
        field.delegate = context.coordinator
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.requestFocusIfNeeded(token: focusToken)
        return field
    }

    func updateNSView(_ nsView: FocusableToolbarTextField, context: Context) {
        context.coordinator.parent = self
        if nsView.placeholderString != placeholder {
            nsView.placeholderString = placeholder
        }
        let hasMarkedText = (nsView.currentEditor() as? NSTextView)?.hasMarkedText() ?? false
        if !hasMarkedText && nsView.stringValue != text {
            nsView.stringValue = text
        }
        nsView.requestFocusIfNeeded(token: focusToken)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: ToolbarSearchTextField

        init(parent: ToolbarSearchTextField) {
            self.parent = parent
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            if parent.text != field.stringValue {
                parent.text = field.stringValue
            }
        }

        func control(
            _ control: NSControl,
            textView: NSTextView,
            doCommandBy commandSelector: Selector
        ) -> Bool {
            if commandSelector == #selector(NSResponder.cancelOperation(_:)),
               let field = control as? NSTextField,
               !field.stringValue.isEmpty {
                field.stringValue = ""
                parent.text = ""
                return true
            }
            return false
        }
    }
}

@MainActor
private final class FocusableToolbarTextField: NSTextField {
    var pendingFocusToken: Int = 0
    private var handledFocusToken: Int = -1
    private var focusTask: Task<Void, Never>?

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: super.intrinsicContentSize.height)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            focusTask?.cancel()
            focusTask = nil
        } else if handledFocusToken != pendingFocusToken {
            scheduleFocus(for: pendingFocusToken)
        }
    }

    func requestFocusIfNeeded(token: Int) {
        pendingFocusToken = token
        guard handledFocusToken != token else { return }
        scheduleFocus(for: token)
    }

    private func scheduleFocus(for token: Int) {
        focusTask?.cancel()
        attemptFocus(for: token)

        // Clicking "Search" in the sidebar updates selection during mouseDown while
        // NSOutlineView finishes tracking on mouseUp, which can reclaim first responder.
        // Re-assert focus on the next main-actor turn and once more shortly after.
        focusTask = Task { @MainActor [weak self] in
            await Task.yield()
            guard !Task.isCancelled else { return }
            self?.attemptFocus(for: token)

            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            self?.attemptFocus(for: token)
        }
    }

    private func attemptFocus(for token: Int) {
        guard pendingFocusToken == token, let window else { return }
        handledFocusToken = token
        guard window.firstResponder !== currentEditor() else { return }
        if window.makeFirstResponder(self), let editor = currentEditor() {
            let length = (stringValue as NSString).length
            editor.selectedRange = NSRange(location: length, length: 0)
        }
    }
}
