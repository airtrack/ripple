import AppKit
import RippleCore
import SwiftUI
@preconcurrency import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    var onTerminate: (() -> Void)?
    var onReopenMainWindow: (() -> Void)?
    var onSelectTorrentFromNotification: ((UInt32) -> Void)?
    var dockMenuProvider: (() -> NSMenu)?
    var onOpenURLs: (([URL]) -> Void)? {
        didSet {
            flushPendingURLsIfReady()
        }
    }

    private var pendingURLs: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        if SystemDownloadNotifier.isAvailableInCurrentBundle {
            UNUserNotificationCenter.current().delegate = self
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            onReopenMainWindow?()
        }
        return true
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        dockMenuProvider?()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard !urls.isEmpty else { return }
        if let onOpenURLs {
            onOpenURLs(urls)
        } else {
            pendingURLs.append(contentsOf: urls)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        onTerminate?()
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let torrentID = response.notification.request.content.userInfo["torrentID"] as? Int
        await MainActor.run {
            self.onReopenMainWindow?()
            if let torrentID, torrentID >= 0 {
                self.onSelectTorrentFromNotification?(UInt32(torrentID))
            }
        }
    }

    private func flushPendingURLsIfReady() {
        guard let onOpenURLs, !pendingURLs.isEmpty else { return }
        let queued = pendingURLs
        pendingURLs.removeAll()
        onOpenURLs(queued)
    }
}

@MainActor
private final class DockMenuActionHandler: NSObject {
    let onOpenMain: () -> Void
    let onResumeAll: () -> Void
    let onPauseAll: () -> Void

    init(
        onOpenMain: @escaping () -> Void,
        onResumeAll: @escaping () -> Void,
        onPauseAll: @escaping () -> Void
    ) {
        self.onOpenMain = onOpenMain
        self.onResumeAll = onResumeAll
        self.onPauseAll = onPauseAll
    }

    @objc func openMainWindow() { onOpenMain() }
    @objc func resumeAllTasks() { onResumeAll() }
    @objc func pauseAllTasks() { onPauseAll() }
}

@main
struct RippleApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow

    @State private var store: TorrentStore?
    @State private var startupError: String?
    @State private var addRequestQueue: [AddTorrentSheetRequest] = []
    @State private var dockRenderer = DockTileRenderer()
    @State private var dockActionHandler: DockMenuActionHandler?
    @State private var pendingRemovalTrigger: [TorrentSummary] = []

    init() {
        do {
            let liveStore = try TorrentStore.makeLiveStore()
            _store = State(initialValue: liveStore)
        } catch {
            _startupError = State(initialValue: error.localizedDescription)
        }
    }

    var body: some Scene {
        Window("Ripple", id: "main") {
            Group {
                if let store {
                    ContentView(
                        store: store,
                        addRequestQueue: $addRequestQueue,
                        pendingRemovalTrigger: $pendingRemovalTrigger
                    )
                    .handlesExternalEvents(
                        preferring: Set(arrayLiteral: "*"),
                        allowing: Set(arrayLiteral: "*")
                    )
                    .onAppear {
                        configureRuntimeIntegrations(store: store)
                        store.startPolling()
                    }
                } else {
                    ContentUnavailableView {
                        Label("Unable to Start Ripple Engine", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(
                            startupError
                                ?? RippleL10n.string(
                                    "An unknown error occurred while initializing the BitTorrent session."
                                )
                        )
                    }
                    .frame(minWidth: 480, minHeight: 320)
                }
            }
        }
        .handlesExternalEvents(matching: Set(arrayLiteral: "main"))
        .defaultSize(width: 1180, height: 740)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add Magnet Link…") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                    let magnet = clipboardMagnetIfPresent()
                    addRequestQueue.append(
                        AddTorrentSheetRequest(source: magnet.isEmpty ? .empty : .magnet(magnet))
                    )
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("Open .torrent File…") {
                    openTorrentFilePanel()
                }
                .keyboardShortcut("o", modifiers: .command)
            }

            CommandGroup(after: .sidebar) {
                if let store {
                    Button("Search Tasks") {
                        openWindow(id: "main")
                        NSApp.activate(ignoringOtherApps: true)
                        store.requestSearchFocus()
                    }
                    .keyboardShortcut("f", modifiers: .command)

                    Divider()

                    Button(
                        store.isInspectorPresented
                            ? RippleL10n.string("Hide Inspector")
                            : RippleL10n.string("Show Inspector")
                    ) {
                        withAnimation(.snappy) {
                            store.isInspectorPresented.toggle()
                        }
                    }
                    .keyboardShortcut("i", modifiers: [.command, .option])
                }
            }

            CommandMenu("Transfers") {
                if let store {
                    Button("Pause / Resume Selected") {
                        store.togglePauseResumeSelected()
                    }
                    .disabled(store.selectedTorrentIDs.isEmpty)

                    Button("Export .torrent…") {
                        if let selected = store.selectedSummary {
                            store.presentExportTorrentPanel(for: selected)
                        }
                    }
                    .disabled(store.selectedTorrentIDs.count != 1)

                    Button("Remove Selected…") {
                        let targets = store.selectedSummaries
                        if !targets.isEmpty {
                            openWindow(id: "main")
                            NSApp.activate(ignoringOtherApps: true)
                            pendingRemovalTrigger = targets
                        }
                    }
                    .keyboardShortcut(.delete, modifiers: .command)
                    .disabled(store.selectedTorrentIDs.isEmpty)

                    Divider()

                    Button("Resume All") {
                        store.resumeAll()
                    }
                    Button("Pause All") {
                        store.pauseAll()
                    }
                    .keyboardShortcut(".", modifiers: .command)
                }
            }
        }

        Settings {
            if let store {
                SettingsView(store: store)
            } else {
                Text("Engine Not Started")
                    .padding()
            }
        }
    }

    private func configureRuntimeIntegrations(store: TorrentStore) {
        store.onDockStatusChanged = { [dockRenderer] status in
            dockRenderer.update(with: status)
        }
        dockRenderer.update(with: store.currentDockStatus)

        let handler = DockMenuActionHandler(
            onOpenMain: {
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            },
            onResumeAll: { [weak store] in
                store?.resumeAll()
            },
            onPauseAll: { [weak store] in
                store?.pauseAll()
            }
        )
        dockActionHandler = handler

        appDelegate.onReopenMainWindow = {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        appDelegate.onSelectTorrentFromNotification = { [weak store] torrentID in
            store?.selectedFilter = .all
            store?.selectedTorrentID = torrentID
        }
        appDelegate.dockMenuProvider = { [weak store, weak handler] in
            let menu = NSMenu()
            if let store {
                let down = RippleFormatters.speed(store.overview.downloadSpeedBps)
                let up = RippleFormatters.speed(store.overview.uploadSpeedBps)
                let statusItem = NSMenuItem(title: "↓ \(down)   ↑ \(up)", action: nil, keyEquivalent: "")
                statusItem.isEnabled = false
                menu.addItem(statusItem)

                let countItem = NSMenuItem(
                    title: RippleL10n.format(
                        "Active: %lld / Total: %lld",
                        Int64(store.activeTransferCount),
                        Int64(store.torrents.count)
                    ),
                    action: nil,
                    keyEquivalent: ""
                )
                countItem.isEnabled = false
                menu.addItem(countItem)
                menu.addItem(.separator())
            }

            if let handler {
                let openItem = NSMenuItem(
                    title: RippleL10n.string("Open Main Window"),
                    action: #selector(DockMenuActionHandler.openMainWindow),
                    keyEquivalent: ""
                )
                openItem.target = handler
                menu.addItem(openItem)

                let resumeItem = NSMenuItem(
                    title: RippleL10n.string("Resume All"),
                    action: #selector(DockMenuActionHandler.resumeAllTasks),
                    keyEquivalent: ""
                )
                resumeItem.target = handler
                menu.addItem(resumeItem)

                let pauseItem = NSMenuItem(
                    title: RippleL10n.string("Pause All"),
                    action: #selector(DockMenuActionHandler.pauseAllTasks),
                    keyEquivalent: ""
                )
                pauseItem.target = handler
                menu.addItem(pauseItem)
            }
            return menu
        }
        appDelegate.onTerminate = { [weak store, dockRenderer] in
            dockRenderer.reset()
            store?.shutdown()
        }
        appDelegate.onOpenURLs = { urls in
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
            for url in urls {
                handleIncomingURL(url)
            }
        }
    }

    private func handleIncomingURL(_ url: URL) {
        if url.scheme?.lowercased() == "magnet" {
            addRequestQueue.append(AddTorrentSheetRequest(source: .magnet(url.absoluteString)))
        } else if url.isFileURL && url.pathExtension.lowercased() == "torrent" {
            addRequestQueue.append(AddTorrentSheetRequest(source: .torrentFile(url)))
        }
    }

    private func openTorrentFilePanel() {
        guard store != nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "torrent")].compactMap { $0 }
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
            for url in panel.urls {
                addRequestQueue.append(AddTorrentSheetRequest(source: .torrentFile(url)))
            }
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
