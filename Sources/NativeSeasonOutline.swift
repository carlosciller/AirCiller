import AppKit
import SwiftUI

@MainActor func copyOriginalFilename(_ filename: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(filename, forType: .string)
}

@MainActor
struct NativeSeasonOutline: NSViewRepresentable {
    let streamCoordinator: StreamCoordinator

    func makeCoordinator() -> Coordinator { Coordinator(streamCoordinator) }

    func makeNSView(context: Context) -> NSScrollView {
        let outline = SeasonOutlineView()
        // Automatic sidebar styling resets outline row metrics when attached.
        // Set the native sidebar style first, then the two-line row metrics.
        outline.style = .sourceList
        outline.rowSizeStyle = .custom
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("Library"))
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.backgroundColor = .clear
        outline.rowHeight = 48
        outline.usesAutomaticRowHeights = false
        outline.indentationPerLevel = 16
        outline.selectionHighlightStyle = .regular
        outline.allowsEmptySelection = true
        outline.allowsMultipleSelection = false
        outline.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        outline.registerForDraggedTypes([Coordinator.dragType, .fileURL])
        outline.setDraggingSourceOperationMask(.move, forLocal: true)
        outline.dataSource = context.coordinator
        outline.delegate = context.coordinator
        outline.target = context.coordinator
        outline.doubleAction = #selector(Coordinator.activate)
        outline.activateRow = { [weak coordinator = context.coordinator] in coordinator?.activate() }
        outline.removeRow = { [weak coordinator = context.coordinator] in coordinator?.removeSelection() }
        outline.moveRow = { [weak coordinator = context.coordinator] offset in coordinator?.moveSelection(offset) }
        outline.menuForRow = { [weak coordinator = context.coordinator] row in coordinator?.menu(row) }
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = outline
        context.coordinator.refresh(outline)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let outline = scroll.documentView as? NSOutlineView else { return }
        context.coordinator.owner = streamCoordinator
        context.coordinator.refresh(outline)
    }

    @MainActor
    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate, NSTableViewDelegate {
        static let dragType = NSPasteboard.PasteboardType("local.carlosciller.AirCiller.season-row")
        var owner: StreamCoordinator
        private var roots: [Node] = []
        private var nodes: [String: Node] = [:]
        private weak var outline: NSOutlineView?
        private var syncing = false
        private var lastItems: [QueueMediaItem] = []
        private var lastRecent: [RecentMediaItem] = []
        private var lastAnalysis: LibraryProgress.Analysis?
        private var lastGroups: [SeasonFolder] = []
        private var lastCurrent: String?
        private var lastPlaying = false
        private var lastSelection: String?
        private var lastUnavailable: Set<String> = []

        init(_ owner: StreamCoordinator) { self.owner = owner }

        private var selectionID: String? {
            owner.focusedQueueItemID ?? owner.focusedQueueSeasonID.map { "season:" + $0 }
        }

        private var acceptsCommands: Bool {
            owner.libraryTab == .playlist && !owner.libraryNeedsRecovery
        }

        // AppKit may still show the previous selection until SwiftUI refreshes
        // the outline. Never move, play or remove that row in the meantime.
        private var selectedNode: Node? {
            guard acceptsCommands, let selectionID, let outline, outline.selectedRow >= 0,
                let node = outline.item(atRow: outline.selectedRow) as? Node,
                node === nodes[selectionID]
            else { return nil }
            return node
        }

        func refresh(_ outline: NSOutlineView) {
            let current = owner.isStreaming ? owner.selectedURL?.path : nil
            let playing = current != nil && owner.isPlaying
            let selection = selectionID
            let items = owner.queueItems
            // Legacy rows may need their time from Recents. The current row
            // shows playback state; its advancing clock must not interrupt a drag.
            let recent = current.map { id in owner.recentItems.filter { $0.id != id } } ?? owner.recentItems
            let analysis = owner.libraryAnalysis
            let reload =
                self.outline !== outline || lastGroups != owner.seasonFolders
                || lastRecent != recent || lastAnalysis != analysis
                || lastCurrent != current || lastPlaying != playing || lastUnavailable != owner.unavailableLibraryPaths
                || (lastItems != items && !updatePlayingPosition(items, current: current))
            guard reload || selection != lastSelection else { return }
            // Follow an edit at the edge, never snap back to a selection the
            // user has scrolled away from while browsing during playback.
            let previousRow = outline.selectedRow
            let follow =
                reload && selection == lastSelection && previousRow >= 0
                && outline.visibleRect.intersects(outline.rect(ofRow: previousRow))
            syncing = true
            defer { syncing = false }
            if reload {
                self.outline = outline
                lastItems = items
                lastRecent = recent
                lastAnalysis = analysis
                lastGroups = owner.seasonFolders
                lastCurrent = current
                lastPlaying = playing
                lastUnavailable = owner.unavailableLibraryPaths
                rebuildTree()
                outline.reloadData()
                for node in roots where node.group?.isExpanded == true { outline.expandItem(node) }
                for node in roots where node.group?.isExpanded == false { outline.collapseItem(node) }
            }
            lastSelection = selection
            let row = selection.flatMap { nodes[$0] }.map { outline.row(forItem: $0) } ?? -1
            guard row != outline.selectedRow else { return }
            if row >= 0 {
                outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                if follow && row != previousRow { outline.scrollRowToVisible(row) }
            } else {
                outline.deselectAll(nil)
            }
        }

        /// The active row shows Playing/Paused, not a time. Keep its saved
        /// position current without tearing down the outline during a drag.
        private func updatePlayingPosition(_ items: [QueueMediaItem], current: String?) -> Bool {
            guard let current, let node = nodes[current], items.count == lastItems.count,
                let index = items.firstIndex(where: { $0.id == current })
            else { return false }
            var updated = lastItems[index]
            updated.lastPosition = items[index].lastPosition
            updated.duration = items[index].duration
            guard updated == items[index],
                lastItems[..<index].elementsEqual(items[..<index]),
                lastItems[(index + 1)...].elementsEqual(items[(index + 1)...])
            else { return false }
            node.movie = updated
            lastItems = items
            return true
        }

        private func rebuildTree() {
            roots.removeAll(keepingCapacity: true)
            let groups = Dictionary(lastGroups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var used = Set<String>()
            for item in lastItems {
                let child = node(id: item.id)
                child.movie = item
                used.insert(child.id)
                guard let groupID = item.seasonID, let group = groups[groupID] else {
                    roots.append(child)
                    continue
                }
                let parent = node(id: "season:" + groupID)
                if used.insert(parent.id).inserted {
                    parent.group = group
                    parent.children.removeAll(keepingCapacity: true)
                    roots.append(parent)
                }
                parent.children.append(child)
            }
            nodes = nodes.filter { used.contains($0.key) }
        }

        private func node(id: String) -> Node {
            if let node = nodes[id] { return node }
            let node = Node(id)
            nodes[id] = node
            return node
        }

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            (item as? Node)?.children.count ?? roots.count
        }
        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            ((item as? Node)?.children ?? roots)[index]
        }
        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            (item as? Node)?.group != nil
        }

        func tableView(_ tableView: NSTableView, rowActionsForRow row: Int, edge: NSTableView.RowActionEdge)
            -> [NSTableViewRowAction]
        {
            guard edge == .trailing, acceptsCommands, let outline, tableView === outline,
                row >= 0, row < outline.numberOfRows,
                let node = outline.item(atRow: row) as? Node, node.movie != nil
            else { return [] }
            return [
                NSTableViewRowAction(style: .regular, title: L10n.text("Quitar")) { [weak self] _, index in
                    self?.removeMovie(at: index, matching: node)
                }
            ]
        }

        @discardableResult
        func removeMovie(at row: Int, matching item: Any) -> Bool {
            guard acceptsCommands, let outline, row >= 0, row < outline.numberOfRows,
                let node = item as? Node, nodes[node.id] === node,
                outline.item(atRow: row) as? Node === node, let movie = node.movie,
                owner.queueItems.contains(where: { $0.id == movie.id })
            else { return false }
            owner.removeQueueItem(movie)
            return true
        }

        func removeSelection() {
            guard let movie = selectedNode?.movie else { return }
            owner.removeQueueItem(movie)
        }

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            guard let node = item as? Node else { return nil }
            let cell = SeasonCell()
            if let group = node.group {
                cell.title.stringValue = group.title
                cell.title.toolTip = group.title
                cell.title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
                if !group.isExpanded, let current = lastCurrent, let active = nodes[current]?.movie,
                    active.seasonID == group.id
                {
                    cell.showPlayback(playing: lastPlaying, episode: active)
                    return cell
                }
                let watched = node.children.filter { $0.movie?.watched == true }.count
                let episodes = L10n.format(
                    node.children.count == 1 ? "%lld episodio" : "%lld episodios", Int64(node.children.count))
                let viewed = L10n.format(watched == 1 ? "%lld visto" : "%lld vistos", Int64(watched))
                cell.subtitle.stringValue = watched == 0 ? episodes : "\(episodes) · \(viewed)"
                cell.symbol.image = NSImage(
                    systemSymbolName: "folder", accessibilityDescription: L10n.text("Temporada"))
            } else if let movie = node.movie {
                let progress = LibraryProgress(
                    queued: movie, recent: lastRecent.first { $0.id == movie.id }, analysis: lastAnalysis)
                let title = movie.movieTitle
                cell.title.stringValue = title?.label ?? movie.displayTitle
                cell.title.setAccessibilityHelp(movie.url.lastPathComponent)
                if lastUnavailable.contains(movie.path) {
                    cell.showStatus("exclamationmark.triangle", text: L10n.text("No disponible"))
                } else if lastCurrent == movie.path {
                    cell.showPlayback(playing: lastPlaying)
                } else if movie.watched == true {
                    cell.showStatus("checkmark.circle", text: L10n.text("Visto"))
                } else {
                    let measured = lastAnalysis?.path == movie.path ? owner.probeInfo : nil
                    let detail = title?.libraryDetail(measured: measured)
                    if let title { cell.title.stringValue = title.name }
                    if let detail { cell.fitDetail(detail) }
                    if progress.displayPosition > 0 {
                        let time = TimeFormatting.duration(progress.displayPosition)
                        let resume = L10n.format("Continuar en %@", time)
                        cell.showStatus("play.circle", text: detail ?? resume)
                        if detail != nil { cell.showPosition(time, label: resume) }
                    } else {
                        let length = progress.duration > 0 ? TimeFormatting.duration(progress.duration) : nil
                        cell.showStatus(movie.seasonID == nil ? "film" : "tv", text: detail ?? length)
                        cell.symbol.setAccessibilityLabel(L10n.text("Pendiente"))
                    }
                }
                cell.setAccessibilityCustomActions([
                    NSAccessibilityCustomAction(name: L10n.text("Quitar de la playlist")) { [weak self] in
                        guard let self, let row = self.outline?.row(forItem: node) else { return false }
                        return self.removeMovie(at: row, matching: node)
                    }
                ])
            }

            return cell
        }
        func outlineViewSelectionDidChange(_ notification: Notification) {
            guard !syncing, let outline else { return }
            guard let node = outline.item(atRow: outline.selectedRow) as? Node else {
                owner.clearQueueFocus()
                return
            }
            if let movie = node.movie {
                owner.focusQueueItem(movie)
            } else if let group = node.group {
                owner.focusQueueSeason(group.id)
            }
        }
        func outlineViewItemDidExpand(_ notification: Notification) { expansion(notification, expanded: true) }
        func outlineViewItemWillCollapse(_ notification: Notification) {
            guard !syncing, let outline, let node = notification.userInfo?["NSObject"] as? Node,
                node.children.contains(where: { $0.movie?.id == owner.focusedQueueItemID })
            else { return }
            // AppKit removes the selected descendant before DidCollapse. Move
            // selection to the still-visible parent before that removal can
            // report an empty selection and erase the descendant's identity.
            let row = outline.row(forItem: node)
            guard row >= 0 else { return }
            outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        func outlineViewItemDidCollapse(_ notification: Notification) { expansion(notification, expanded: false) }
        private func expansion(_ notification: Notification, expanded: Bool) {
            guard !syncing, let node = notification.userInfo?["NSObject"] as? Node,
                let group = node.group
            else { return }
            owner.setSeasonExpanded(group.id, expanded: expanded)
        }
        @objc func activate() {
            guard let outline, let node = selectedNode else { return }
            if let movie = node.movie {
                owner.playQueueItem(movie)
            } else if outline.isItemExpanded(node) {
                outline.collapseItem(node)
            } else {
                outline.expandItem(node)
            }
        }
        private struct MenuTarget {
            let node: Node
            let episodeID: String?
        }

        func menu(_ row: Int) -> NSMenu? {
            guard acceptsCommands, let outline, row >= 0, row < outline.numberOfRows,
                let node = outline.item(atRow: row) as? Node
            else {
                return nil
            }
            outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            let menu = NSMenu()
            menu.autoenablesItems = false
            let pending = node.group.flatMap { owner.continuation(forSeason: $0.id)?.item }
            let episode = pending ?? node.children.first?.movie
            let context = MenuTarget(node: node, episodeID: episode?.id)
            let alreadyPlaying =
                owner.isStreaming && owner.isPlaying && owner.selectedURL == (node.movie ?? episode)?.url
            func add(_ key: String, _ action: Selector, enabled: Bool = true) {
                let item = NSMenuItem(title: L10n.text(key), action: action, keyEquivalent: "")
                item.target = self
                item.representedObject = context
                item.isEnabled = enabled
                menu.addItem(item)
            }
            if let movie = node.movie {
                add("Reproducir", #selector(play), enabled: !alreadyPlaying)
                add("Reproducir desde el inicio", #selector(restart))
                add("Localizar archivo…", #selector(locate))
                add("Copiar nombre de archivo", #selector(copyName))
                add("Editar nombre mostrado…", #selector(editTitle), enabled: !owner.isImportingLibrary)
                if movie.watched == true {
                    add("Marcar como pendiente", #selector(markPending))
                } else {
                    add("Marcar como visto", #selector(markWatched))
                }
            } else if node.group != nil {
                add(
                    "Continuar temporada", #selector(continueSeason),
                    enabled: owner.canContinueSeason && pending != nil && !alreadyPlaying)
                if pending == nil { add("Reproducir", #selector(play), enabled: !alreadyPlaying) }
                add(
                    "Marcar como visto", #selector(markWatched),
                    enabled: node.children.contains { $0.movie?.watched != true })
                add(
                    "Marcar como pendiente", #selector(markPending),
                    enabled: node.children.contains { $0.movie?.watched == true })
                add("Desagrupar", #selector(ungroup), enabled: !owner.isImportingLibrary)
            }
            menu.addItem(.separator())
            add("Mover arriba", #selector(moveUp), enabled: owner.canMoveFocusedQueueItemUp)
            add("Mover abajo", #selector(moveDown), enabled: owner.canMoveFocusedQueueItemDown)
            menu.addItem(.separator())
            add("Quitar de la playlist", #selector(remove))
            return menu
        }

        // A command belongs to the row that opened its menu. Don't redirect a
        // delayed action to the next selection or a reimported file.
        private func menuTarget(_ sender: NSMenuItem) -> MenuTarget? {
            guard sender.isEnabled, let context = sender.representedObject as? MenuTarget, selectedNode === context.node
            else { return nil }
            return context
        }
        private func target(of sender: NSMenuItem) -> Node? {
            menuTarget(sender)?.node
        }
        @objc private func play(_ sender: NSMenuItem) {
            guard let context = menuTarget(sender) else { return }
            if let movie = context.node.movie {
                owner.playQueueItem(movie)
            } else if let group = context.node.group, owner.continuation(forSeason: group.id) == nil,
                let first = owner.queueItems.first(where: { $0.seasonID == group.id }), first.id == context.episodeID
            {
                owner.playQueueItem(first)
            }
        }
        @objc private func restart(_ sender: NSMenuItem) {
            if let movie = target(of: sender)?.movie { owner.playQueueItemFromBeginning(movie) }
        }
        @objc private func continueSeason(_ sender: NSMenuItem) {
            if let context = menuTarget(sender), let group = context.node.group, let id = context.episodeID {
                owner.continueSeason(group.id, expecting: id)
            }
        }
        @objc private func locate(_ sender: NSMenuItem) {
            if let movie = target(of: sender)?.movie { owner.locateLibraryFile(movie.url) }
        }
        @objc private func copyName(_ sender: NSMenuItem) {
            guard let movie = target(of: sender)?.movie else { return }
            copyOriginalFilename(movie.url.lastPathComponent)
        }
        @objc private func editTitle(_ sender: NSMenuItem) {
            guard let node = target(of: sender), let movie = node.movie, let window = outline?.window else { return }
            presentTitleEditor(node, in: window, text: movie.readableTitle)
        }
        private func presentTitleEditor(
            _ node: Node, in window: NSWindow, text: String, explanation: String? = nil
        ) {
            guard let movie = node.movie else { return }
            let alert = NSAlert()
            alert.messageText = L10n.text("Editar nombre mostrado")
            alert.informativeText =
                movie.url.lastPathComponent + "\n\n"
                + (explanation
                    ?? L10n.text(
                        "Solo cambia el nombre en Playlist. No renombra el archivo ni cambia el orden o el progreso."))
            let field = NSTextField(string: text)
            field.frame = NSRect(x: 0, y: 0, width: 380, height: 24)
            field.setAccessibilityLabel(L10n.text("Nombre mostrado"))
            alert.accessoryView = field
            alert.addButton(withTitle: L10n.text("Guardar"))
            alert.addButton(withTitle: L10n.text("Cancelar"))
            alert.addButton(withTitle: L10n.text("Restablecer nombre"))
            alert.window.initialFirstResponder = field
            alert.beginSheetModal(for: window) { [weak self] response in
                guard let self, self.selectedNode === node,
                    let current = self.owner.queueItems.first(where: { $0.id == movie.id }),
                    current.displayTitleOverride == movie.displayTitleOverride
                else { return }
                if response == .alertFirstButtonReturn {
                    if EpisodePresentation.validCorrection(field.stringValue) == nil {
                        self.presentTitleEditor(
                            node, in: window, text: field.stringValue,
                            explanation: L10n.text("Escribe un nombre de 1 a 160 caracteres, en una sola línea."))
                    } else {
                        _ = self.owner.setDisplayTitle(field.stringValue, for: movie.id)
                    }
                } else if response == .alertThirdButtonReturn {
                    _ = self.owner.setDisplayTitle(nil, for: movie.id)
                }
            }
        }
        @objc private func markWatched(_ sender: NSMenuItem) { mark(sender, watched: true) }
        @objc private func markPending(_ sender: NSMenuItem) { mark(sender, watched: false) }
        private func mark(_ sender: NSMenuItem, watched: Bool) {
            guard let node = target(of: sender) else { return }
            if let movie = node.movie {
                owner.setWatched(movie, watched: watched)
            } else {
                owner.setWatched(node.children.compactMap(\.movie), watched: watched)
            }
        }
        @objc private func ungroup(_ sender: NSMenuItem) {
            if let id = target(of: sender)?.group?.id { owner.ungroupSeason(id) }
        }
        @objc private func remove(_ sender: NSMenuItem) {
            guard let node = target(of: sender) else { return }
            if let movie = node.movie {
                owner.removeQueueItem(movie)
            } else if let group = node.group {
                owner.removeSeason(group.id)
            }
        }
        @objc private func moveUp(_ sender: NSMenuItem) {
            if target(of: sender) != nil { moveSelection(-1) }
        }
        @objc private func moveDown(_ sender: NSMenuItem) {
            if target(of: sender) != nil { moveSelection(1) }
        }
        func moveSelection(_ offset: Int) {
            guard selectedNode != nil else { return }
            _ = owner.moveFocusedQueueItem(by: offset)
        }
        func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> (any NSPasteboardWriting)?
        {
            guard let node = item as? Node else { return nil }
            let pasteboard = NSPasteboardItem()
            pasteboard.setString(node.id, forType: Self.dragType)
            return pasteboard
        }
        func outlineView(
            _ outlineView: NSOutlineView, validateDrop info: any NSDraggingInfo,
            proposedItem item: Any?, proposedChildIndex index: Int
        ) -> NSDragOperation {
            guard acceptsCommands, outlineView === outline else { return [] }
            if info.draggingPasteboard.availableType(from: [.fileURL]) != nil { return .copy }
            guard info.draggingSource as? NSOutlineView === outlineView,
                let id = info.draggingPasteboard.string(forType: Self.dragType), let source = nodes[id],
                let destination = resolvedDrop(
                    source: source, item: item, index: index, outline: outlineView, location: info.draggingLocation)
            else { return [] }
            outlineView.setDropItem(destination.parent, dropChildIndex: destination.index)
            return .move
        }

        private func resolvedDrop(
            source: Node, item: Any?, index: Int, outline: NSOutlineView, location: NSPoint
        ) -> (parent: Node?, index: Int)? {
            var parent = item as? Node
            var insertion = index
            if index == NSOutlineViewDropOnItemIndex {
                guard let target = parent else { return nil }
                if let season = source.movie?.seasonID, target.group?.id == season {
                    return (target, target.children.count)
                }
                parent = outline.parent(forItem: target) as? Node
                let siblings = parent?.children ?? roots
                guard let targetIndex = siblings.firstIndex(where: { $0 === target }) else { return nil }
                let row = outline.row(forItem: target)
                guard row >= 0 else { return nil }
                let point = outline.convert(location, from: nil)
                let frame = outline.rect(ofRow: row)
                let before = outline.isFlipped ? point.y < frame.midY : point.y > frame.midY
                insertion = targetIndex + (before ? 0 : 1)
            }
            if let season = source.movie?.seasonID {
                // The root boundaries around this season also accept its first/last insertion.
                if parent == nil, let rootIndex = roots.firstIndex(where: { $0.group?.id == season }) {
                    if insertion == rootIndex {
                        parent = roots[rootIndex]
                        insertion = 0
                    } else if insertion == rootIndex + 1 {
                        parent = roots[rootIndex]
                        insertion = roots[rootIndex].children.count
                    }
                }
                guard parent?.group?.id == season else { return nil }
            } else {
                guard parent == nil else { return nil }
            }
            let count = parent?.children.count ?? roots.count
            guard (0...count).contains(insertion) else { return nil }
            return (parent, insertion)
        }
        func outlineView(
            _ outlineView: NSOutlineView, acceptDrop info: any NSDraggingInfo,
            item: Any?, childIndex index: Int
        ) -> Bool {
            guard acceptsCommands, outlineView === outline else { return false }
            if let urls = info.draggingPasteboard.readObjects(
                forClasses: [NSURL.self],
                options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty
            {
                owner.handleURLs(urls, analyzeFirst: false)
                return true
            }
            guard info.draggingSource as? NSOutlineView === outlineView,
                let id = info.draggingPasteboard.string(forType: Self.dragType), let source = nodes[id],
                let destination = resolvedDrop(
                    source: source, item: item, index: index, outline: outlineView, location: info.draggingLocation)
            else { return false }
            let siblings = destination.parent?.children ?? roots
            let before = destination.index < siblings.count ? siblings[destination.index].firstMovieID : nil
            let row = source.group.map { QueueOrdering.Row.season($0.id) } ?? .item(source.id)
            return owner.moveQueueRow(row, before: before)
        }
    }
}

@MainActor
private final class Node: NSObject {
    let id: String
    var group: SeasonFolder?
    var movie: QueueMediaItem?
    var children: [Node] = []
    var firstMovieID: String? { movie?.id ?? children.first?.movie?.id }
    init(_ id: String) { self.id = id }
}

@MainActor
private final class SeasonCell: NSTableCellView {
    let title = NSTextField(labelWithString: "")
    let subtitle = NSTextField(labelWithString: "")
    let symbol = NSImageView()
    private var detailChoices: [(text: String, width: CGFloat)] = []
    private var positionWidth: CGFloat = 0

    func fitDetail(_ detail: String) {
        let font = subtitle.font ?? NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        detailChoices = MovieTitle.detailVariants(detail).map {
            ($0, ceil(($0 as NSString).size(withAttributes: [.font: font]).width))
        }
        subtitle.setAccessibilityLabel(detail)
    }

    override func layout() {
        super.layout()
        guard let shortest = detailChoices.last else { return }
        let available = title.bounds.width - positionWidth
        let choice = detailChoices.first { $0.width <= available } ?? shortest
        if subtitle.stringValue != choice.text { subtitle.stringValue = choice.text }
    }

    func showPosition(_ time: String, label: String) {
        let position = NSTextField(labelWithString: time)
        position.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        position.textColor = .secondaryLabelColor
        position.setAccessibilityLabel(label)
        position.toolTip = label
        positionWidth = position.intrinsicContentSize.width + 6
        position.translatesAutoresizingMaskIntoConstraints = false
        position.setContentCompressionResistancePriority(.required, for: .horizontal)
        addSubview(position)
        NSLayoutConstraint.activate([
            position.trailingAnchor.constraint(equalTo: title.trailingAnchor),
            position.firstBaselineAnchor.constraint(equalTo: subtitle.firstBaselineAnchor),
            subtitle.trailingAnchor.constraint(lessThanOrEqualTo: position.leadingAnchor, constant: -6),
        ])
    }

    func showStatus(_ name: String, text: String?) {
        symbol.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        symbol.contentTintColor = .secondaryLabelColor
        subtitle.stringValue = text ?? ""
        subtitle.isHidden = text == nil
    }

    func showPlayback(playing: Bool, episode: QueueMediaItem? = nil) {
        let state = L10n.text(playing ? "En reproducción" : "En pausa")
        symbol.image = NSImage(
            systemSymbolName: playing ? "speaker.wave.2.fill" : "pause.fill", accessibilityDescription: state)
        symbol.contentTintColor = .controlAccentColor
        subtitle.stringValue = episode?.displayTitle ?? state
        subtitle.toolTip = episode.map { "\(state): \($0.url.lastPathComponent)" }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        title.font = .systemFont(ofSize: NSFont.systemFontSize)
        title.textColor = .labelColor
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subtitle.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        subtitle.textColor = .secondaryLabelColor
        subtitle.lineBreakMode = .byTruncatingTail
        subtitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        symbol.translatesAutoresizingMaskIntoConstraints = false
        symbol.imageScaling = .scaleProportionallyDown
        let stack = NSStackView(views: [title, subtitle])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(symbol)
        addSubview(stack)
        textField = title
        imageView = symbol
        NSLayoutConstraint.activate([
            symbol.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            symbol.centerYAnchor.constraint(equalTo: centerYAnchor),
            symbol.widthAnchor.constraint(equalToConstant: 18), symbol.heightAnchor.constraint(equalToConstant: 18),
            stack.leadingAnchor.constraint(equalTo: symbol.trailingAnchor, constant: 7),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
            title.widthAnchor.constraint(equalTo: stack.widthAnchor),
            subtitle.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    convenience init() { self.init(frame: .zero) }
    @available(*, unavailable) required init?(coder: NSCoder) { nil }
}

@MainActor
private final class SeasonOutlineView: NSOutlineView {
    var activateRow: (() -> Void)?
    var removeRow: (() -> Void)?
    var moveRow: ((Int) -> Void)?
    var menuForRow: ((Int) -> NSMenu?)?
    override func menu(for event: NSEvent) -> NSMenu? {
        menuForRow?(row(at: convert(event.locationInWindow, from: nil)))
    }
    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers == [.command, .option], event.specialKey == .upArrow {
            moveRow?(-1)
            return
        }
        if modifiers == [.command, .option], event.specialKey == .downArrow {
            moveRow?(1)
            return
        }
        if modifiers.isEmpty, event.keyCode == 51 {
            removeRow?()
            return
        }
        if modifiers.isEmpty, [36, 76].contains(event.keyCode) {
            activateRow?()
            return
        }
        super.keyDown(with: event)
    }
}
