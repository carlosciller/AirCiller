import Foundation

enum EpisodePresentationCheck {
    @MainActor static func run() throws {
        let filename = "Example.Show.S01E01.Let.You.Down.1080p.BluRay.Remux.DTS-HD.MA.5.1.mkv"
        let base = URL(fileURLWithPath: filename).deletingPathExtension().lastPathComponent
        precondition(EpisodePresentation.title(from: base) == "S01E01 · Let You Down")
        let session = EpisodePresentation.sessionTitle(from: base)
        precondition(session?.series == "Example Show" && session?.episode == "S01E01 · Let You Down")
        precondition(EpisodePresentation.sessionTitle(from: "Show.S01E01E02.Double.1080p.BluRay") == nil)
        precondition(EpisodePresentation.sessionTitle(from: "Series_S02E04_Name_2160p_WEB-DL")?.series == "Series")
        precondition(
            EpisodePresentation.title(from: "Example.Show.S01E02.Like.a.Boy.1080p.BluRay") == "S01E02 · Like a Boy")
        precondition(
            EpisodePresentation.title(from: "ドラマ.s01e05.MaÑana_en.el.río.2160p.web-dl") == "S01E05 · MaÑana en el río")
        precondition(EpisodePresentation.title(from: "Series.S01E01.第二話.720p.HDTV") == "S01E01 · 第二話")
        for unknown in [
            "Movie.2026.1080p.BluRay", "Show.S01E01E02.Double.1080p.BluRay",
            "Show.S01E01.E02.Double.1080p.BluRay", "Show.s01e01.Part.e02.2160p.WEBRip",
            "Show.S01E01.S01E02.Double.1080p.BluRay", "Episode 1", "Show.S01E01.Some.Name.Unknown.Release",
        ] { precondition(EpisodePresentation.title(from: unknown) == nil) }
        let original = QueueMediaItem(
            path: "/synthetic-names/" + filename, title: base, seasonID: "/synthetic-names",
            lastPosition: 42, duration: 900, watched: true)
        precondition(original.displayTitle == "S01E01 · Let You Down")
        let loaded = EpisodePresentation.sessionTitle(for: original.url, in: [original])
        precondition(loaded?.series == session?.series && loaded?.episode == session?.episode)
        precondition(loaded?.subtitleQuery == "Example Show S01E01")
        var localAlias = original
        localAlias.displayTitleOverride = "Private playlist name"
        precondition(
            EpisodePresentation.sessionTitle(for: original.url, in: [localAlias])?.subtitleQuery
                == "Example Show S01E01")
        let otherFile = URL(fileURLWithPath: "/other/" + filename)
        precondition(EpisodePresentation.sessionTitle(for: otherFile, in: [original]) == nil)
        precondition(EpisodePresentation.sessionTitle(for: original.url, in: []) == nil)
        var standalone = original
        standalone.seasonID = nil
        precondition(standalone.displayTitle == base)
        precondition(EpisodePresentation.sessionTitle(for: original.url, in: [standalone]) == nil)
        standalone.title = "Previously chosen title"
        standalone.seasonID = original.seasonID
        precondition(standalone.displayTitle == "Previously chosen title")
        precondition(EpisodePresentation.sessionTitle(for: original.url, in: [standalone]) == nil)
        let legacy = try JSONSerialization.data(withJSONObject: [
            "path": original.path, "title": base, "seasonID": original.seasonID!,
        ])
        let decoded = try JSONDecoder().decode(QueueMediaItem.self, from: legacy)
        precondition(decoded.displayTitleOverride == nil)
        let saved = UserDefaults.standard.object(forKey: HistoryStore.queueKey)
        defer {
            if let saved {
                UserDefaults.standard.set(saved, forKey: HistoryStore.queueKey)
            } else {
                UserDefaults.standard.removeObject(forKey: HistoryStore.queueKey)
            }
        }
        HistoryStore.saveQueue([original])
        let coordinator = StreamCoordinator(libraryRecovery: nil)
        defer { coordinator.stop() }
        let undo = UndoManager()
        undo.groupsByEvent = false
        coordinator.setLibraryUndoManager(undo)
        coordinator.focusQueueItem(original)
        precondition(coordinator.libraryPreview?.title == "S01E01 · Let You Down")
        precondition(coordinator.libraryPreview?.playAction == "Reproducir este episodio")
        precondition(
            LibraryPreview.queued(QueueMediaItem(path: original.path, title: base)).playAction
                == "Reproducir esta película")
        undo.beginUndoGrouping()
        precondition(coordinator.setDisplayTitle("  My episode  ", for: original.id))
        undo.endUndoGrouping()
        precondition(coordinator.queueItems[0].displayTitle == "My episode")
        let renamed = coordinator.libraryPreview
        precondition(renamed?.title == "My episode" && renamed?.url == original.url)
        let recent = RecentMediaItem(
            path: original.path, title: base, lastOpened: Date(), lastPosition: 42, duration: 900)
        precondition(LibraryPreview.recent(recent).title == base && LibraryPreview.recent(recent) != renamed)
        precondition(
            coordinator.queueItems[0].path == original.path && coordinator.queueItems[0].title == original.title)
        precondition(coordinator.queueItems[0].lastPosition == 42 && coordinator.queueItems[0].watched == true)
        precondition(HistoryStore.loadQueue()[0].displayTitle == "My episode")
        precondition(!coordinator.setDisplayTitle(" ", for: original.id))
        precondition(!coordinator.setDisplayTitle("Bad\nName", for: original.id))
        precondition(!coordinator.setDisplayTitle("Bad\u{2028}Name", for: original.id))
        precondition(!coordinator.setDisplayTitle("Bad\u{2029}Name", for: original.id))
        precondition(!coordinator.setDisplayTitle(String(repeating: "x", count: 161), for: original.id))
        precondition(!coordinator.setDisplayTitle("Name", for: "missing"))
        undo.undo()
        precondition(coordinator.queueItems == [original])
        precondition(
            coordinator.libraryPreview?.title == original.displayTitle && coordinator.libraryPreview != renamed)
        undo.redo()
        precondition(coordinator.queueItems[0].displayTitle == "My episode")
        precondition(coordinator.libraryPreview == renamed)
        let relinked = HistoryStore.relocating(
            from: original.url, to: URL(fileURLWithPath: "/relocated/renamed.mkv"), recent: [],
            queue: coordinator.queueItems)
        precondition(relinked?.queue.first?.displayTitle == "My episode")
        undo.beginUndoGrouping()
        precondition(coordinator.setDisplayTitle(nil, for: original.id))
        undo.endUndoGrouping()
        precondition(coordinator.queueItems == [original])
        print(
            "Episode presentation: exact examples, ambiguous fallback, legacy decode, correction, persistence, Undo/Redo and relink: OK"
        )
    }
}
