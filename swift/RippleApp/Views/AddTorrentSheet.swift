import AppKit
import RippleCore
import SwiftUI

struct AddTorrentSheetRequest: Identifiable, Equatable {
    enum Source: Equatable {
        case empty
        case magnet(String)
        case torrentFile(URL)
    }

    let id: UUID
    let source: Source

    init(id: UUID = UUID(), source: Source) {
        self.id = id
        self.source = source
    }
}

struct AddTorrentSheet: View {
    @Environment(\.dismiss) private var dismiss

    let store: TorrentStore
    let initialRequest: AddTorrentSheetRequest
    let remainingQueueCount: Int

    @State private var magnetOrURL: String = ""
    @State private var selectedFileURL: URL?
    @State private var destinationPath: String = ""
    @State private var startPaused: Bool = false

    @State private var preview: TorrentPreview?
    @State private var selectedPreviewFileIDs: Set<UInt32> = []
    @State private var previewExpandedDirectories: Set<String> = []
    @State private var isLoadingPreview: Bool = false

    @State private var showAdvanced: Bool = false
    @State private var downloadLimitKbpsText: String = ""
    @State private var uploadLimitKbpsText: String = ""
    @State private var peerLimitText: String = ""
    @State private var onlyFilesRegex: String = ""
    @State private var customTrackersText: String = ""
    @State private var overwriteExisting: Bool = true
    @State private var validationMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 8) {
                    Text("Add Download Task")
                        .font(.title3.weight(.semibold))
                    Spacer()
                    if remainingQueueCount > 0 {
                        Text(RippleL10n.format("%lld more queued", Int64(remainingQueueCount)))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.quaternary.opacity(0.6), in: Capsule())
                    }
                }

                if let file = selectedFileURL {
                    HStack(spacing: 8) {
                        Image(systemName: "doc.fill")
                            .foregroundStyle(Color.accentColor)
                        Text(file.lastPathComponent)
                            .font(.callout.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 8)
                        Button("Use Magnet / URL") {
                            selectedFileURL = nil
                            clearPreview()
                            validationMessage = nil
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                        Button("Browse .torrent…") {
                            chooseTorrentFile()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(10)
                    .background(
                        .quaternary.opacity(0.35),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Magnet Link / .torrent URL / InfoHash")
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Button("Paste from Clipboard") {
                                if let text = NSPasteboard.general.string(forType: .string) {
                                    magnetOrURL = text.trimmingCharacters(in: .whitespacesAndNewlines)
                                    selectedFileURL = nil
                                    clearPreview()
                                    validationMessage = nil
                                }
                            }
                            .buttonStyle(.borderless)
                            .font(.caption)
                        }

                        MultilineTextEditor(
                            text: $magnetOrURL,
                            fontSize: NSFont.systemFontSize,
                            height: 76
                        )
                        .onChange(of: magnetOrURL) { _, newValue in
                            validationMessage = nil
                            if !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                selectedFileURL = nil
                                clearPreview()
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        Text("Local Torrent:")
                            .font(.subheadline.weight(.medium))

                        Text("Not Selected")
                            .font(.callout)
                            .foregroundStyle(.tertiary)

                        Spacer()

                        if MagnetLinkHelper.isSupportedDownloadInput(magnetOrURL) {
                            Button {
                                loadMagnetPreview()
                            } label: {
                                if isLoadingPreview {
                                    HStack(spacing: 6) {
                                        ProgressView().controlSize(.small)
                                        Text("Resolving…")
                                    }
                                } else {
                                    Label("Preview & Select Files", systemImage: "list.bullet.indent")
                                }
                            }
                            .buttonStyle(.bordered)
                            .disabled(isLoadingPreview)
                        }

                        Button("Browse .torrent…") {
                            chooseTorrentFile()
                        }
                        .buttonStyle(.bordered)
                    }
                }

                if isLoadingPreview && preview == nil {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("Reading torrent file list…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                if let preview {
                    previewSection(preview)
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    Text("Save Directory")
                        .font(.subheadline.weight(.medium))

                    HStack {
                        TextField("Download path", text: $destinationPath)
                            .textFieldStyle(.roundedBorder)
                        Button("Change…") {
                            chooseDestinationFolder()
                        }
                        .buttonStyle(.bordered)
                    }

                    if isUsingCustomDestination {
                        if let preview, preview.files.count > 1 {
                            Text(
                                RippleL10n.format(
                                    "Multi-file torrents automatically use a \"%@\" subfolder; if the selected folder already contains these files or shares the same name, Ripple will verify and resume in place.",
                                    preview.name
                                )
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        } else {
                            Text("Matches default folder behavior: multi-file torrents automatically create a named subfolder, and any existing partial files will be verified and resumed.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Toggle("Start paused after adding", isOn: $startPaused)
                }

                DisclosureGroup("Per-Task Advanced Options (This Task Only)", isExpanded: $showAdvanced) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Download Limit (KB/s)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                TextField("Unlimited", text: $downloadLimitKbpsText)
                                    .textFieldStyle(.roundedBorder)
                                    .onChange(of: downloadLimitKbpsText) { _, _ in validationMessage = nil }
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text("Upload Limit (KB/s)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                TextField("Unlimited", text: $uploadLimitKbpsText)
                                    .textFieldStyle(.roundedBorder)
                                    .onChange(of: uploadLimitKbpsText) { _, _ in validationMessage = nil }
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text("Max Peers")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                TextField(
                                    RippleL10n.format("Default %lld", Int64(store.settings.defaultPeerLimit)),
                                    text: $peerLimitText
                                )
                                .textFieldStyle(.roundedBorder)
                                .onChange(of: peerLimitText) { _, _ in validationMessage = nil }
                            }
                        }

                        if preview == nil {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("File Filter Regex (optional, e.g. \\.mkv$|\\.mp4$)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                TextField("Leave empty to download all files", text: $onlyFilesRegex)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.callout.monospaced())
                                    .onChange(of: onlyFilesRegex) { _, _ in validationMessage = nil }
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Additional Trackers (one URL per line)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            MultilineTextEditor(
                                text: $customTrackersText,
                                fontSize: NSFont.smallSystemFontSize,
                                height: 64
                            )
                            .onChange(of: customTrackersText) { _, _ in validationMessage = nil }

                            if store.settings.enableTrackers, let remoteURL = store.settings.effectiveTrackerListURL {
                                Text(
                                    RippleL10n.format(
                                        "Trackers from %@ will also be fetched and appended automatically.",
                                        remoteURL.host ?? remoteURL.absoluteString
                                    )
                                )
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                            }
                        }

                        Toggle("Allow overwriting / reusing existing files (for resume or seeding)", isOn: $overwriteExisting)
                            .font(.callout)
                    }
                    .padding(.top, 8)
                }

                if let validationMessage {
                    Label(validationMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) {
                        dismiss()
                    }
                    .keyboardShortcut(.cancelAction)

                    Button("Start Download") {
                        submit()
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSubmit || isLoadingPreview)
                }
            }
            .padding(20)
        }
        .frame(width: 540)
        .frame(minHeight: 380, maxHeight: 680)
        .onAppear {
            destinationPath = store.defaultDownloadDirectory.path
            startPaused = store.settings.startPausedByDefault
            switch initialRequest.source {
            case .empty:
                magnetOrURL = ""
                selectedFileURL = nil
            case .magnet(let raw):
                magnetOrURL = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                selectedFileURL = nil
            case .torrentFile(let url):
                magnetOrURL = ""
                selectedFileURL = url
                loadFilePreview(url)
            }
        }
    }

    @ViewBuilder
    private func previewSection(_ preview: TorrentPreview) -> some View {
        let selectedBytes = preview.files
            .filter { selectedPreviewFileIDs.contains($0.index) }
            .reduce(UInt64(0)) { $0 + $1.length }
        let treeRoots = FileTreeBuilder.build(
            from: preview.files,
            selectedIndices: selectedPreviewFileIDs
        )

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(preview.name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(
                        RippleL10n.format(
                            "Selected %lld/%lld files · %@ / %@",
                            Int64(selectedPreviewFileIDs.count),
                            Int64(preview.files.count),
                            RippleFormatters.bytes(selectedBytes),
                            RippleFormatters.bytes(preview.totalBytes)
                        )
                    )
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }

                Spacer()

                if !preview.files.isEmpty {
                    let allSelected = selectedPreviewFileIDs.count == preview.files.count
                    let noneSelected = selectedPreviewFileIDs.isEmpty

                    HStack(spacing: 6) {
                        Button("Select All") {
                            selectedPreviewFileIDs = Set(preview.files.map(\.index))
                            validationMessage = nil
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(allSelected)

                        Button("Select None") {
                            selectedPreviewFileIDs.removeAll()
                            validationMessage = nil
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(noneSelected)

                        if preview.files.count > 1 {
                            Button("Invert") {
                                let allIDs = Set(preview.files.map(\.index))
                                selectedPreviewFileIDs = allIDs.subtracting(selectedPreviewFileIDs)
                                validationMessage = nil
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                }
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(treeRoots) { node in
                        FileTreeRowView(
                            node: node,
                            depth: 0,
                            showProgress: false,
                            expandedDirectories: $previewExpandedDirectories,
                            onToggleNodes: { indices, included in
                                if included {
                                    selectedPreviewFileIDs.formUnion(indices)
                                } else {
                                    selectedPreviewFileIDs.subtract(indices)
                                }
                                validationMessage = nil
                            }
                        )
                    }
                }
                .padding(8)
            }
            .frame(maxHeight: selectedFileURL != nil ? 240 : 190)
            .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private var canSubmit: Bool {
        selectedFileURL != nil || !magnetOrURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var isUsingCustomDestination: Bool {
        let trimmed = destinationPath.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed != store.defaultDownloadDirectory.path
    }

    private func clearPreview() {
        preview = nil
        selectedPreviewFileIDs = []
        previewExpandedDirectories = []
    }

    private func applyPreview(_ loaded: TorrentPreview) {
        preview = loaded
        selectedPreviewFileIDs = Set(loaded.files.map(\.index))
        let roots = FileTreeBuilder.build(from: loaded.files, selectedIndices: selectedPreviewFileIDs)
        previewExpandedDirectories = Set(roots.filter(\.isDirectory).map(\.id))
    }

    private func chooseTorrentFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "torrent")].compactMap { $0 }
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            selectedFileURL = url
            magnetOrURL = ""
            validationMessage = nil
            loadFilePreview(url)
        }
    }

    private func loadFilePreview(_ url: URL) {
        clearPreview()
        isLoadingPreview = true
        Task {
            defer { isLoadingPreview = false }
            do {
                let loaded = try await store.previewTorrentFile(url)
                applyPreview(loaded)
            } catch {
                validationMessage = RippleL10n.format(
                    "Failed to preview torrent file: %@",
                    error.localizedDescription
                )
            }
        }
    }

    private func loadMagnetPreview() {
        validationMessage = nil
        let trackers = parsedCustomTrackers()
        for tracker in trackers {
            guard let url = URL(string: tracker), url.scheme != nil, url.host != nil else {
                validationMessage = RippleL10n.format("Invalid tracker URL: %@", tracker)
                return
            }
        }

        clearPreview()
        isLoadingPreview = true
        let raw = magnetOrURL
        Task {
            defer { isLoadingPreview = false }
            do {
                let loaded = try await store.previewMagnet(raw, customTrackers: trackers)
                applyPreview(loaded)
            } catch {
                validationMessage = RippleL10n.format(
                    "Failed to resolve magnet metadata: %@",
                    error.localizedDescription
                )
            }
        }
    }

    private func chooseDestinationFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            destinationPath = url.path
        }
    }

    private func parsedCustomTrackers() -> [String] {
        customTrackersText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func submit() {
        validationMessage = nil

        if selectedFileURL == nil {
            guard MagnetLinkHelper.isSupportedDownloadInput(magnetOrURL) else {
                validationMessage = RippleL10n.string(
                    "Enter a valid magnet:? link, 40-char InfoHash, or http(s):// torrent URL."
                )
                return
            }
        }

        if let preview, !preview.files.isEmpty, selectedPreviewFileIDs.isEmpty {
            validationMessage = RippleL10n.string("Please select at least one file to download.")
            return
        }

        let downBps: UInt64?
        switch parseOptionalLimitBps(downloadLimitKbpsText, label: RippleL10n.string("Download limit")) {
        case .success(let value):
            downBps = value
        case .failure(let err):
            validationMessage = err.message
            return
        }

        let upBps: UInt64?
        switch parseOptionalLimitBps(uploadLimitKbpsText, label: RippleL10n.string("Upload limit")) {
        case .success(let value):
            upBps = value
        case .failure(let err):
            validationMessage = err.message
            return
        }

        let peerLimit: UInt32?
        let trimmedPeerLimit = peerLimitText.trimmingCharacters(in: .whitespaces)
        if trimmedPeerLimit.isEmpty {
            peerLimit = nil
        } else if let parsed = UInt32(trimmedPeerLimit), (1...2048).contains(parsed) {
            peerLimit = parsed
        } else {
            validationMessage = RippleL10n.string("Max peers must be an integer between 1 and 2048.")
            return
        }

        let regex = onlyFilesRegex.trimmingCharacters(in: .whitespacesAndNewlines)
        if preview == nil && !regex.isEmpty {
            do {
                _ = try NSRegularExpression(pattern: regex)
            } catch {
                validationMessage = RippleL10n.format(
                    "Invalid file filter regex: %@",
                    error.localizedDescription
                )
                return
            }
        }

        let customTrackers = parsedCustomTrackers()
        for tracker in customTrackers {
            guard let url = URL(string: tracker), url.scheme != nil, url.host != nil else {
                validationMessage = RippleL10n.format("Invalid tracker URL: %@", tracker)
                return
            }
        }

        let output = destinationPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let customOutput: String? = (output.isEmpty || output == store.defaultDownloadDirectory.path)
            ? nil
            : output

        let explicitOnlyFiles: [UInt32]?
        if let preview, !preview.files.isEmpty, selectedPreviewFileIDs.count < preview.files.count {
            explicitOnlyFiles = selectedPreviewFileIDs.sorted()
        } else {
            explicitOnlyFiles = nil
        }

        let options = AddTaskOptions(
            outputFolder: customOutput,
            startPaused: startPaused,
            overwrite: overwriteExisting,
            downloadLimitBps: downBps,
            uploadLimitBps: upBps,
            peerLimit: peerLimit,
            onlyFiles: explicitOnlyFiles,
            onlyFilesRegex: explicitOnlyFiles == nil && !regex.isEmpty ? regex : nil,
            customTrackers: customTrackers
        )

        if let fileURL = selectedFileURL {
            store.addTorrentFile(fileURL, options: options)
        } else {
            store.addMagnet(magnetOrURL, options: options)
        }
        dismiss()
    }

    private struct ValidationError: Error {
        let message: String
    }

    private func parseOptionalLimitBps(_ text: String, label: String) -> Result<UInt64?, ValidationError> {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            return .success(nil)
        }
        guard let kbps = UInt64(trimmed), kbps > 0 else {
            return .failure(
                ValidationError(
                    message: RippleL10n.format("%@ must be an integer greater than 0 (KB/s).", label)
                )
            )
        }
        return .success(kbps * 1024)
    }
}
