import AppKit
import RippleCore
import SwiftUI

struct ContentView: View {
    @Bindable var store: TorrentStore
    @Binding var addRequestQueue: [AddTorrentSheetRequest]
    @Binding var pendingRemovalTrigger: [TorrentSummary]

    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var activeAddRequest: AddTorrentSheetRequest?
    @State private var pendingRemovals: [TorrentSummary] = []
    @State private var windowAppearanceGeneration = 0

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(store: store)
                .navigationSplitViewColumnWidth(min: 205, ideal: 235, max: 280)
                .toolbar(removing: .sidebarToggle)
        } detail: {
            TorrentListView(
                store: store,
                columnVisibility: $columnVisibility,
                onAddTapped: {
                    enqueueAddMagnetFromClipboard()
                },
                onOpenTorrentFile: openTorrentFilePanel,
                onEnqueueAddRequests: { requests in
                    addRequestQueue.append(contentsOf: requests)
                },
                onRequestDelete: { torrents in
                    pendingRemovals = torrents
                }
            )
        }
        .inspector(isPresented: $store.isInspectorPresented) {
            InspectorView(store: store)
                .ignoresSafeArea(.container, edges: .top)
                // Keep ideal == min so macOS SwiftUI never temporarily re-proposes a wider
                // ideal width to newly swapped inspector tabs when narrowed below ideal.
                .inspectorColumnWidth(min: 300, ideal: 300, max: 450)
        }
        // Keep the window titlebar background declaratively hidden so SwiftUI does not reset
        // `titlebarAppearsTransparent` to false when closing and reopening the reused main Window.
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .background(
            WindowTitlebarConfigurator(
                isInspectorPresented: store.isInspectorPresented,
                appearanceGeneration: windowAppearanceGeneration
            )
        )
        .sheet(item: $activeAddRequest, onDismiss: scheduleNextAddRequest) { request in
            AddTorrentSheet(
                store: store,
                initialRequest: request,
                remainingQueueCount: addRequestQueue.count
            )
        }
        .onAppear {
            windowAppearanceGeneration += 1
            presentNextAddRequestIfNeeded()
        }
        .onChange(of: addRequestQueue) { _, _ in
            presentNextAddRequestIfNeeded()
        }
        .onChange(of: pendingRemovalTrigger) { _, incoming in
            if !incoming.isEmpty {
                pendingRemovals = incoming
                pendingRemovalTrigger = []
            }
        }
        .confirmationDialog(
            pendingRemovals.count > 1
                ? RippleL10n.format("Remove %lld Download Tasks", Int64(pendingRemovals.count))
                : RippleL10n.string("Remove Download Task"),
            isPresented: Binding(
                get: { !pendingRemovals.isEmpty },
                set: { if !$0 { pendingRemovals = [] } }
            )
        ) {
            let ids = Set(pendingRemovals.map(\.id))
            Button("Remove from List Only") {
                store.removeTorrents(ids, deleteFiles: false)
                pendingRemovals = []
            }
            Button("Remove and Delete Local Files", role: .destructive) {
                store.removeTorrents(ids, deleteFiles: true)
                pendingRemovals = []
            }
            Button("Cancel", role: .cancel) {
                pendingRemovals = []
            }
        } message: {
            if pendingRemovals.count == 1, let first = pendingRemovals.first {
                Text(RippleL10n.format("Are you sure you want to remove \"%@\"?", first.name))
            } else {
                Text(
                    RippleL10n.format(
                        "Are you sure you want to remove the %lld selected download tasks?",
                        Int64(pendingRemovals.count)
                    )
                )
            }
        }
        .alert(
            "Notice",
            isPresented: Binding(
                get: { store.lastErrorMessage != nil },
                set: { if !$0 { store.dismissError() } }
            )
        ) {
            Button("OK", role: .cancel) {
                store.dismissError()
            }
        } message: {
            Text(store.lastErrorMessage ?? "")
        }
    }

    private func enqueueAddMagnetFromClipboard() {
        let magnet = clipboardMagnetIfPresent()
        addRequestQueue.append(
            AddTorrentSheetRequest(source: magnet.isEmpty ? .empty : .magnet(magnet))
        )
    }

    private func scheduleNextAddRequest() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(60))
            presentNextAddRequestIfNeeded()
        }
    }

    private func presentNextAddRequestIfNeeded() {
        guard activeAddRequest == nil, !addRequestQueue.isEmpty else { return }
        activeAddRequest = addRequestQueue.removeFirst()
    }

    private func openTorrentFilePanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "torrent")].compactMap { $0 }
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            let requests = panel.urls.map { AddTorrentSheetRequest(source: .torrentFile($0)) }
            addRequestQueue.append(contentsOf: requests)
        }
    }

    private func clipboardMagnetIfPresent() -> String {
        guard let text = NSPasteboard.general.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              text.lowercased().hasPrefix("magnet:?") else {
            return ""
        }
        return text
    }
}

private struct WindowTitlebarConfigurator: NSViewRepresentable {
    let isInspectorPresented: Bool
    let appearanceGeneration: Int

    func makeNSView(context: Context) -> TitlebarConfigProbeView {
        TitlebarConfigProbeView()
    }

    func updateNSView(_ nsView: TitlebarConfigProbeView, context: Context) {
        nsView.scheduleApplyWindowChrome()
    }
}

@MainActor
private final class TitlebarConfigProbeView: NSView {
    nonisolated(unsafe) private var windowObservers: [NSObjectProtocol] = []
    private weak var observedWindow: NSWindow?

    deinit {
        for observer in windowObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== observedWindow {
            removeWindowObservers()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        installWindowObserversIfNeeded()
        scheduleApplyWindowChrome()
    }

    func scheduleApplyWindowChrome() {
        applyWindowChrome()
        Task { @MainActor [weak self] in
            await Task.yield()
            self?.applyWindowChrome()
        }
    }

    private func installWindowObserversIfNeeded() {
        guard let window, window !== observedWindow else { return }
        removeWindowObservers()
        observedWindow = window

        let names: [Notification.Name] = [
            NSWindow.didBecomeKeyNotification,
            NSWindow.didBecomeMainNotification,
        ]
        windowObservers = names.map { name in
            NotificationCenter.default.addObserver(
                forName: name,
                object: window,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.scheduleApplyWindowChrome()
                }
            }
        }
    }

    private func removeWindowObservers() {
        for observer in windowObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        windowObservers.removeAll()
        observedWindow = nil
    }

    func applyWindowChrome() {
        guard let window else { return }
        if !window.titlebarAppearsTransparent {
            window.titlebarAppearsTransparent = true
        }
        if window.titlebarSeparatorStyle != .none {
            window.titlebarSeparatorStyle = .none
        }
        if let rootView = window.contentView {
            configureInspectorSplitItems(in: rootView)
        }
    }

    private func configureInspectorSplitItems(in view: NSView) {
        if let splitVC = view.nextResponder as? NSSplitViewController {
            for item in splitVC.splitViewItems where item.behavior == .inspector {
                if !item.allowsFullHeightLayout {
                    item.allowsFullHeightLayout = true
                }
                if item.titlebarSeparatorStyle != .none {
                    item.titlebarSeparatorStyle = .none
                }
            }
        }
        for subview in view.subviews {
            configureInspectorSplitItems(in: subview)
        }
    }
}
