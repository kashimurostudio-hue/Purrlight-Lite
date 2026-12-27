import AppKit
import SwiftUI
import Observation
import QuickLookUI
import QuickLookThumbnailing

/// Balanced security-scope ownership, including while an undo or preview is alive.
private final class ShelfAccessLease {
    let url: URL
    private let active: Bool
    init(_ url: URL) { self.url = url; active = url.startAccessingSecurityScopedResource() }
    deinit { if active { url.stopAccessingSecurityScopedResource() } }
}

/// Session-only references. Removing an entry never changes its original file.
@MainActor @Observable
final class FileShelf {
    struct Item: Identifiable {
        let id = UUID()
        let url: URL
        let scoped: Bool
        let info: ShelfFileInfo
    }
    private(set) var items: [Item] = []
    var selection = Set<UUID>()
    var moveOnDrag = true
    var dragOperation: NSDragOperation { moveOnDrag ? .move : .copy }
    @ObservationIgnored var onItemsChange: (() -> Void)?
    var message: String?
    private struct MoveRecord {
        let original: URL
        let destination: URL
        let identity: NSObject?
        let originalAccess: ShelfAccessLease
        let destinationAccess: ShelfAccessLease
    }
    private var undoRecords: [MoveRecord] = []
    var canUndoMove: Bool { !undoRecords.isEmpty }
    var operationSummary: String?
    private static func identity(_ url: URL) -> NSObject? {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        return (try? fresh.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier) as? NSObject
    }

    /// The history lasts for this app session and covers only our Move To action.
    @discardableResult func undoLastMove() -> Int {
        var pending: [MoveRecord] = []
        var restored: [URL] = []
        for record in undoRecords.reversed() {
            guard let identity = record.identity,
                  let current = Self.identity(record.destination), identity.isEqual(current) else {
                pending.append(record)
                continue
            }
            do {
                // moveItem refuses an existing target; never replace or delete it.
                try FileManager.default.moveItem(at: record.destination, to: record.original)
                restored.append(record.original)
            } catch { pending.append(record) }
        }
        let count = restored.count
        _ = add(restored)
        undoRecords = pending.reversed()
        let restoredURLs = Set(restored)
        selection = Set(items.filter { restoredURLs.contains($0.url) }.map(\.id))
        operationSummary = L10n.format("Restored: %d", count)
        message = pending.isEmpty ? nil : "Some files couldn’t be restored. The original location may be occupied, access may be missing, or the moved file may have changed. Nothing was overwritten."
        return count
    }

    func shutdown() { clear(); undoRecords = [] }

    var selectedSize: ShelfSizeSummary { ShelfSizeSummary(items.filter { selection.contains($0.id) }.map(\.info)) }

    var selectedURLs: [URL] { items.filter { selection.contains($0.id) }.map(\.url) }

    @discardableResult func add(_ urls: [URL]) -> Int {
        var known = Set(items.map(\.url))
        var additions: [Item] = []
        var rejected = false
        for input in urls {
            guard input.isFileURL else { rejected = true; continue }
            let url = input.standardizedFileURL
            guard !known.contains(url) else { continue }
            let scoped = url.startAccessingSecurityScopedResource()
            guard FileManager.default.isReadableFile(atPath: url.path) else {
                if scoped { url.stopAccessingSecurityScopedResource() }
                rejected = true
                continue
            }
            known.insert(url)
            additions.append(Item(url: url, scoped: scoped, info: ShelfFileInfo.read(url)))
        }
        message = rejected ? "Some files couldn’t be added. Check that they still exist and are accessible." : nil
        if !additions.isEmpty {
            items.append(contentsOf: additions)
            onItemsChange?()
        }
        return additions.count
    }

    func remove(_ ids: Set<UUID>) {
        for item in items where ids.contains(item.id) {
            if item.scoped { item.url.stopAccessingSecurityScopedResource() }
        }
        items.removeAll { ids.contains($0.id) }
        selection.subtract(ids)
        onItemsChange?()
    }
    func clear() { remove(Set(items.map(\.id))); message = nil; operationSummary = nil }

    /// Foundation performs the move (including cross-volume handling).
    /// We never perform an independent delete and never overwrite a target.
    @discardableResult func move(_ ids: Set<UUID>, to directory: URL) -> Int {
        let destinationAccess = ShelfAccessLease(directory)
        var moved = Set<UUID>()
        var records: [MoveRecord] = []
        for item in items where ids.contains(item.id) {
            let destination = directory.appendingPathComponent(item.url.lastPathComponent)
            guard item.url.standardizedFileURL != destination.standardizedFileURL else { continue }
            let originalAccess = ShelfAccessLease(item.url)
            do {
                try FileManager.default.moveItem(at: item.url, to: destination)
                records.append(MoveRecord(original: item.url, destination: destination,
                                          identity: Self.identity(destination), originalAccess: originalAccess,
                                          destinationAccess: destinationAccess))
                moved.insert(item.id)
            } catch { }
        }
        if !records.isEmpty { undoRecords = records }
        remove(moved)
        operationSummary = L10n.format("Moved: %d", moved.count)
        message = moved.count == ids.count ? nil : "Some files weren’t moved. Check access and whether the destination already contains files with the same names. Originals were kept for failed moves."
        return moved.count
    }

    func chooseMoveDestination(for window: NSWindow?) {
        let ids = selection
        guard !ids.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = L10n.text("Move Here")
        let completion: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.move(ids, to: url)
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: completion) }
        else { panel.begin(completionHandler: completion) }
    }

    /// Finder owns the file operation. A callback is not permission to delete files.
    func finishDrag(ids: Set<UUID>, operation: NSDragOperation) {
        guard operation == .move else { return }
        let gone = Set(items.filter { ids.contains($0.id) && !FileManager.default.fileExists(atPath: $0.url.path) }.map(\.id))
        remove(gone)
    }

    func chooseFiles(for window: NSWindow?) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.prompt = L10n.text("Add to Shelf")
        let completion: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            if response == .OK { self?.add(panel.urls) }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: completion) }
        else { panel.begin(completionHandler: completion) }
    }
}

struct FileShelfView: View {
    let shelf: FileShelf
    let addFiles: () -> Void
    var moveFiles: () -> Void = {}
    @AppStorage(WindowPalette.key) private var palette = WindowPalette.graphite
    @AppStorage(AppLanguage.preferenceKey) private var language = AppLanguage.english.rawValue
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "tray.2.fill").font(.title2).foregroundStyle(palette.accent).frame(width: 42, height: 42).background(palette.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 12)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("File Shelf").font(.system(size: 20, weight: .semibold, design: .rounded))
                    Text("Collect here. Drag anywhere.").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: addFiles) { Image(systemName: "plus") }
                    .help(Text("Add files or folders…"))
                    .accessibilityLabel(Text("Add files or folders…"))
            }
            HStack {
                Picker("Drag action", selection: Binding(get: { shelf.moveOnDrag }, set: { shelf.moveOnDrag = $0 })) {
                    Text("Move").tag(true)
                    Text("Copy").tag(false)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 220, height: 28)
                Spacer()
                Button("Move To…", action: moveFiles).disabled(shelf.selection.isEmpty)
            }
            ZStack {
                ShelfTable(shelf: shelf)
                if shelf.items.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "arrow.down.doc").font(.system(size: 32, weight: .ultraLight)).accessibilityHidden(true)
                        Text("Drop files and folders here").font(.headline)
                        Text("Or use + to choose them in Finder.").font(.caption).foregroundStyle(.secondary)
                    }
                    .allowsHitTesting(false)
                }
            }
            .background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.12)))
            .frame(minHeight: 170)
            HStack {
                Text("\(shelf.items.count) items").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Button("Remove Selected") { shelf.remove(shelf.selection) }.disabled(shelf.selection.isEmpty)
                Button("Clear Shelf") { shelf.clear() }.disabled(shelf.items.isEmpty)
            }
            if !shelf.selection.isEmpty {
                Text(verbatim: L10n.format("Selected: %d · %@", shelf.selection.count, shelf.selectedSize.label))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .help(Text("File sizes are read when added. Folder contents are not counted."))
            }
            HStack {
                Button("Undo Last Move") { shelf.undoLastMove() }
                    .disabled(!shelf.canUndoMove)
                    .help(Text("Undo the last Move To operation. Finder drags are not included."))
                Spacer()
                Text(verbatim: shelf.operationSummary ?? L10n.text("Space to preview · Right-click for actions"))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Text("Use Move for Finder folders, Copy for attachments. Move To… lets you choose a destination directly. Clearing the shelf never deletes originals.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let message = shelf.message {
                Text(LocalizedStringKey(message)).font(.caption).foregroundStyle(.orange)
            }
        }
        .padding(20)
        .background(palette.background)
        .preferredColorScheme(.dark)
        .tint(.gray)
        .environment(\.locale, (AppLanguage(rawValue: language) ?? .english).locale)
        .frame(minWidth: 500, idealWidth: 500, minHeight: 520, idealHeight: 520)
    }
}

/// Native file URL pasteboard writers preserve Finder/app interoperability and
/// support dragging a multi-selection. Finder performs moves; this app never deletes
/// a source file in response to an outgoing drag callback.
private struct ShelfTable: NSViewRepresentable {
    let shelf: FileShelf
    func makeCoordinator() -> Coordinator { Coordinator(shelf) }
    func makeNSView(context: Context) -> NSScrollView {
        let table = Table()
        table.shelf = shelf
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("file")))
        table.headerView = nil
        table.rowHeight = 54
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.allowsMultipleSelection = true
        table.backgroundColor = .clear
        table.style = .fullWidth
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.registerForDraggedTypes([.fileURL])
        table.setDraggingSourceOperationMask(shelf.dragOperation, forLocal: false)
        table.setDraggingSourceOperationMask(shelf.dragOperation, forLocal: true)
        table.setAccessibilityLabel(L10n.text("File Shelf"))
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        return scroll
    }
    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        coordinator.cancelRemovedThumbnails(keeping: [])
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let table = scroll.documentView as? Table else { return }
        table.setDraggingSourceOperationMask(shelf.dragOperation, forLocal: false)
        table.setDraggingSourceOperationMask(shelf.dragOperation, forLocal: true)
        let ids = shelf.items.map(\.id)
        table.setAccessibilityLabel(L10n.text("File Shelf"))
        if context.coordinator.ids != ids || context.coordinator.language != AppLanguage.current {
            context.coordinator.language = AppLanguage.current
            context.coordinator.cancelRemovedThumbnails(keeping: Set(ids))
            context.coordinator.ids = ids
            context.coordinator.updating = true
            table.reloadData()
            table.selectRowIndexes(IndexSet(shelf.items.indices.filter { shelf.selection.contains(shelf.items[$0].id) }), byExtendingSelection: false)
            context.coordinator.updating = false
            table.refreshPreview()
        }
    }
    final class Table: NSTableView, QLPreviewPanelDataSource, QLPreviewPanelDelegate, NSMenuItemValidation {
        weak var shelf: FileShelf?
        private var previewURLs: [URL] = []
        private var previewAccess: [ShelfAccessLease] = []
        private weak var controlledPanel: QLPreviewPanel?

        override func menu(for event: NSEvent) -> NSMenu? {
            let clicked = row(at: convert(event.locationInWindow, from: nil))
            guard clicked >= 0 else { return nil }
            window?.makeFirstResponder(self)
            if !selectedRowIndexes.contains(clicked) { selectRowIndexes(IndexSet(integer: clicked), byExtendingSelection: false) }
            let menu = NSMenu()
            for (title, action) in [("Preview", #selector(previewFiles(_:))),
                                    ("Show in Finder", #selector(revealFiles(_:))),
                                    ("Copy Path", #selector(copyPaths(_:))),
                                    ("Remove from Shelf", #selector(removeFiles(_:)))] {
                let item = NSMenuItem(title: L10n.text(title), action: action, keyEquivalent: "")
                item.target = self
                menu.addItem(item)
            }
            menu.addItem(.separator())
            let undo = NSMenuItem(title: L10n.text("Undo Last Move"), action: #selector(undoShelfMove(_:)), keyEquivalent: "")
            undo.target = self
            menu.addItem(undo)
            return menu
        }
        func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
            menuItem.action == #selector(undoShelfMove(_:)) ? shelf?.canUndoMove == true : !(shelf?.selection.isEmpty ?? true)
        }
        @objc func revealFiles(_ sender: Any?) {
            guard let urls = shelf?.selectedURLs, !urls.isEmpty else { return }
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
        @objc func copyPaths(_ sender: Any?) {
            guard let urls = shelf?.selectedURLs, !urls.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(urls.map(\.path).joined(separator: "\n"), forType: .string)
        }
        @objc func removeFiles(_ sender: Any?) {
            if let shelf { shelf.remove(shelf.selection) }
        }
        @objc func undoShelfMove(_ sender: Any?) { shelf?.undoLastMove() }
        @objc func previewFiles(_ sender: Any?) {
            guard let shelf, !shelf.selectedURLs.isEmpty else { return }
            guard let panel = QLPreviewPanel.shared() else { return }
            if panel.isVisible, controlledPanel === panel { panel.orderOut(nil); return }
            // A context-menu action can arrive before menu tracking restores the
            // key window. Let that finish before Quick Look searches responders.
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window,
                      !(self.shelf?.selectedURLs.isEmpty ?? true) else { return }
                NSApp.activate()
                window.makeKeyAndOrderFront(nil)
                window.makeMain()
                window.makeFirstResponder(self)
                panel.updateController()
                panel.makeKeyAndOrderFront(nil)
                // Changing first responder alone does not notify Quick Look.
                panel.updateController()
                self.refreshPreview()
            }
        }
        override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
            !(shelf?.selectedURLs.isEmpty ?? true)
        }
        override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
            controlledPanel = panel
            previewURLs = shelf?.selectedURLs ?? []
            previewAccess = previewURLs.map(ShelfAccessLease.init)
            panel.dataSource = self
            panel.delegate = self
            panel.reloadData()
        }
        override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
            panel.dataSource = nil
            panel.delegate = nil
            controlledPanel = nil
            previewURLs = []
            previewAccess = []
        }
        func refreshPreview() {
            guard let panel = controlledPanel else { return }
            let urls = shelf?.selectedURLs ?? []
            if urls.isEmpty { panel.orderOut(nil); return }
            previewURLs = urls
            previewAccess = urls.map(ShelfAccessLease.init)
            panel.reloadData()
        }
        func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { previewURLs.count }
        func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
            previewURLs.indices.contains(index) ? previewURLs[index] as NSURL : nil
        }
        func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
            if event.type == .keyDown, event.keyCode == 49 || event.keyCode == 53 {
                panel.orderOut(nil)
                window?.makeKeyAndOrderFront(nil)
                return true
            }
            return false
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
               event.charactersIgnoringModifiers == "z", window?.firstResponder === self {
                shelf?.undoLastMove()
                return true
            }
            if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
               event.charactersIgnoringModifiers == "a", window?.firstResponder === self {
                selectAll(nil)
                return true
            }
            return super.performKeyEquivalent(with: event)
        }
        override func keyDown(with event: NSEvent) {
            if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "a" {
                selectAll(nil)
            } else if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "z" {
                shelf?.undoLastMove()
            } else if event.keyCode == 49 {
                previewFiles(nil)
            } else if event.keyCode == 51 || event.keyCode == 117 {
                if let shelf { shelf.remove(shelf.selection) }
            } else { super.keyDown(with: event) }
        }
    }
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        let shelf: FileShelf
        var ids: [UUID] = []
        var language = AppLanguage.current
        var updating = false
        var draggedIDs = Set<UUID>()
        private var thumbnailRequests: [UUID: QLThumbnailGenerator.Request] = [:]
        private let thumbnails = NSCache<NSUUID, NSImage>()
        func cancelRemovedThumbnails(keeping ids: Set<UUID>) {
            for id in Array(thumbnailRequests.keys) where !ids.contains(id) {
                if let request = thumbnailRequests.removeValue(forKey: id) { QLThumbnailGenerator.shared.cancel(request) }
            }
            if ids.isEmpty { thumbnails.removeAllObjects() }
        }
        private func loadThumbnail(for item: FileShelf.Item, into icon: NSImageView) {
            guard item.info.isPreviewable else { return }
            thumbnails.countLimit = 100
            if let cached = thumbnails.object(forKey: item.id as NSUUID) { icon.image = cached; return }
            if let previous = thumbnailRequests.removeValue(forKey: item.id) { QLThumbnailGenerator.shared.cancel(previous) }
            let request = QLThumbnailGenerator.Request(fileAt: item.url, size: NSSize(width: 40, height: 40), scale: 2, representationTypes: .thumbnail)
            thumbnailRequests[item.id] = request
            let access = ShelfAccessLease(item.url)
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self, weak icon, access] representation, _ in
                DispatchQueue.main.async {
                    _ = access // Keep scoped access until asynchronous generation finishes.
                    guard let self, self.thumbnailRequests[item.id] === request else { return }
                    self.thumbnailRequests.removeValue(forKey: item.id)
                    guard self.shelf.items.contains(where: { $0.id == item.id }), let image = representation?.nsImage else { return }
                    self.thumbnails.setObject(image, forKey: item.id as NSUUID)
                    icon?.image = image
                }
            }
        }
        init(_ shelf: FileShelf) { self.shelf = shelf }
        func numberOfRows(in tableView: NSTableView) -> Int { shelf.items.count }
        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard shelf.items.indices.contains(row) else { return nil }
            let item = shelf.items[row]
            let url = item.url
            let icon = NSImageView(image: NSWorkspace.shared.icon(forFile: url.path))
            icon.translatesAutoresizingMaskIntoConstraints = false
            icon.widthAnchor.constraint(equalToConstant: 40).isActive = true
            icon.heightAnchor.constraint(equalToConstant: 40).isActive = true
            icon.imageScaling = .scaleProportionallyUpOrDown
            loadThumbnail(for: item, into: icon)
            let name = NSTextField(labelWithString: url.lastPathComponent)
            name.font = .systemFont(ofSize: 13, weight: .medium)
            name.lineBreakMode = .byTruncatingMiddle
            let path = NSTextField(labelWithString: url.deletingLastPathComponent().path)
            path.font = .systemFont(ofSize: 10)
            path.textColor = .secondaryLabelColor
            path.lineBreakMode = .byTruncatingMiddle
            let labels = NSStackView(views: [name, path])
            labels.orientation = .vertical
            labels.alignment = .leading
            labels.spacing = 2
            let size = NSTextField(labelWithString: item.info.label)
            size.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
            size.textColor = .secondaryLabelColor
            size.setContentCompressionResistancePriority(.required, for: .horizontal)
            let stack = NSStackView(views: [icon, labels, size])
            stack.spacing = 10
            stack.edgeInsets = NSEdgeInsets(top: 4, left: 10, bottom: 4, right: 10)
            stack.toolTip = url.path
            return stack
        }
        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !updating, let table = notification.object as? NSTableView else { return }
            shelf.selection = Set(table.selectedRowIndexes.compactMap { shelf.items.indices.contains($0) ? shelf.items[$0].id : nil })
            (table as? Table)?.refreshPreview()
        }
        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) {
            draggedIDs = Set(rowIndexes.compactMap { shelf.items.indices.contains($0) ? shelf.items[$0].id : nil })
        }
        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            shelf.finishDrag(ids: draggedIDs, operation: operation)
            draggedIDs = []
        }
        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            guard shelf.items.indices.contains(row) else { return nil }
            return shelf.items[row].url as NSURL
        }
        func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
            guard (info.draggingSource as? NSTableView) !== tableView,
                  info.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) else { return [] }
            tableView.setDropRow(-1, dropOperation: .on)
            return .copy
        }
        func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
            guard let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] else { return false }
            return shelf.add(urls) > 0
        }
    }
}

/// Keep the shelf in Quick Look's main-window responder chain while its preview
/// is key. A utility NSPanel otherwise cannot become the main window.
final class FileShelfPanel: NSPanel {
    override var canBecomeMain: Bool { true }
    override var canBecomeKey: Bool { true }
}
