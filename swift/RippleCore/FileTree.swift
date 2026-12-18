import Foundation

public enum FileSelectionState: Equatable, Sendable {
    case all
    case mixed
    case none
}

public struct FileTreeNode: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let path: String
    public let isDirectory: Bool
    public let fileIndex: UInt32?
    public let length: UInt64
    public let downloadedBytes: UInt64
    public let selectionState: FileSelectionState
    public let descendantFileIndices: [UInt32]
    public let pieceStart: UInt32
    public let pieceEnd: UInt32
    public let children: [FileTreeNode]

    public var progressFraction: Double {
        RippleFormatters.percentage(progress: downloadedBytes, total: length)
    }

    public var pieceRange: Range<UInt32> {
        pieceStart < pieceEnd ? pieceStart..<pieceEnd : 0..<0
    }

    public var pieceCount: UInt32 {
        pieceStart < pieceEnd ? (pieceEnd - pieceStart) : 0
    }
}

public enum FileTreeBuilder {
    private final class MutableFolder {
        let name: String
        let path: String
        var folders: [String: MutableFolder] = [:]
        var files: [FileTreeNode] = []

        init(name: String, path: String) {
            self.name = name
            self.path = path
        }
    }

    public static func build(from files: [TorrentFileInfo]) -> [FileTreeNode] {
        build(
            entries: files.map { file in
                (
                    index: file.index,
                    path: file.path,
                    name: file.name,
                    length: file.length,
                    downloadedBytes: file.downloadedBytes,
                    included: file.included,
                    pieceStart: file.pieceStart,
                    pieceEnd: file.pieceEnd
                )
            }
        )
    }

    public static func build(
        from previewFiles: [PreviewFileInfo],
        selectedIndices: Set<UInt32>
    ) -> [FileTreeNode] {
        build(
            entries: previewFiles.map { file in
                (
                    index: file.index,
                    path: file.path,
                    name: file.name,
                    length: file.length,
                    downloadedBytes: 0,
                    included: selectedIndices.contains(file.index),
                    pieceStart: UInt32(0),
                    pieceEnd: UInt32(0)
                )
            }
        )
    }

    private static func build(
        entries: [(
            index: UInt32,
            path: String,
            name: String,
            length: UInt64,
            downloadedBytes: UInt64,
            included: Bool,
            pieceStart: UInt32,
            pieceEnd: UInt32
        )]
    ) -> [FileTreeNode] {
        let root = MutableFolder(name: "", path: "")

        for entry in entries {
            let normalized = entry.path.replacingOccurrences(of: "\\", with: "/")
            let rawComponents = normalized
                .split(separator: "/", omittingEmptySubsequences: true)
                .map(String.init)

            let components = rawComponents.isEmpty ? [entry.name] : rawComponents
            var current = root

            if components.count > 1 {
                var currentPath = ""
                for dirName in components.dropLast() {
                    currentPath = currentPath.isEmpty ? dirName : "\(currentPath)/\(dirName)"
                    if let existing = current.folders[dirName] {
                        current = existing
                    } else {
                        let created = MutableFolder(name: dirName, path: currentPath)
                        current.folders[dirName] = created
                        current = created
                    }
                }
            }

            let fileName = components.last ?? entry.name
            let leaf = FileTreeNode(
                id: "file:\(entry.index)",
                name: fileName,
                path: entry.path,
                isDirectory: false,
                fileIndex: entry.index,
                length: entry.length,
                downloadedBytes: entry.downloadedBytes,
                selectionState: entry.included ? .all : .none,
                descendantFileIndices: [entry.index],
                pieceStart: entry.pieceStart,
                pieceEnd: entry.pieceEnd,
                children: []
            )
            current.files.append(leaf)
        }

        return finalizeChildren(of: root)
    }

    private static func finalizeChildren(of folder: MutableFolder) -> [FileTreeNode] {
        let sortedFolderNodes = folder.folders.values
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .map { childFolder -> FileTreeNode in
                let children = finalizeChildren(of: childFolder)
                let totalLength = children.reduce(0) { $0 + $1.length }
                let totalDownloaded = children.reduce(0) { $0 + $1.downloadedBytes }
                let indices = children.flatMap(\.descendantFileIndices)

                let allSelected = children.allSatisfy { $0.selectionState == .all }
                let noneSelected = children.allSatisfy { $0.selectionState == .none }
                let state: FileSelectionState = allSelected ? .all : (noneSelected ? .none : .mixed)

                return FileTreeNode(
                    id: "dir:\(childFolder.path)",
                    name: childFolder.name,
                    path: childFolder.path,
                    isDirectory: true,
                    fileIndex: nil,
                    length: totalLength,
                    downloadedBytes: totalDownloaded,
                    selectionState: state,
                    descendantFileIndices: indices,
                    pieceStart: 0,
                    pieceEnd: 0,
                    children: children
                )
            }

        let sortedFiles = folder.files.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }

        return sortedFolderNodes + sortedFiles
    }
}
