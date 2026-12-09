import AppKit

class FileDropView: NSView {
    var dropped: (([URL]) -> Void)?

    func setupDrop() { registerForDraggedTypes([.fileURL]) }

    private func acceptedURLs(_ urls: [URL]) -> [URL] {
        urls.filter { url in
            guard url.isFileURL else { return false }
            return url.pathExtension.lowercased() == "pxb" || url.hasDirectoryPath ||
                (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
    }

    private func fileURLs(_ sender: NSDraggingInfo) -> [URL] {
        let items = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                          options: [.urlReadingFileURLsOnly: true])
        return items as? [URL] ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        dropped != nil && !acceptedURLs(fileURLs(sender)).isEmpty ? .copy : []
    }

    @discardableResult func acceptFiles(_ urls: [URL]) -> Bool {
        let accepted = acceptedURLs(urls)
        guard !accepted.isEmpty, let dropped else { return false }
        dropped(accepted)
        return true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        acceptFiles(fileURLs(sender))
    }
}
