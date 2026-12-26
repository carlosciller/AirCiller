import Foundation

enum RecentHistoryCoordinatorCheck {
    @MainActor static func run() {
        let defaults = UserDefaults.standard
        let keys = [HistoryStore.queueKey, HistoryStore.recentKey]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }

        for clearAll in [true, false] {
            let item = QueueMediaItem(path: "/synthetic-history/movie.mkv", title: "Movie")
            let other = RecentMediaItem(
                path: "/synthetic-history/earlier.mkv", title: "Earlier", lastOpened: .distantPast,
                lastPosition: 12, duration: 720)
            HistoryStore.saveQueue([item])
            HistoryStore.saveRecent([other])
            let model = StreamCoordinator(libraryRecovery: nil)
            let undo = UndoManager()
            undo.groupsByEvent = false
            model.setLibraryUndoManager(undo)

            // Stop before yielding to the analyzer; feed actual coordinator callbacks.
            model.loadVideo(item.url, autoStart: false)
            model.stop()
            model.duration = 720
            model.beginSyntheticPlaybackSessionForChecks()
            undo.beginUndoGrouping()
            if clearAll { model.clearRecent() } else { model.removeRecent(model.recentItems[0]) }
            undo.endUndoGrouping()

            let expected = clearAll ? [] : [other]
            model.airPlay.onPlaybackUpdate?(59, 720, true)
            precondition(model.isStreaming && model.currentTime == 59)
            precondition(model.recentItems == expected && HistoryStore.loadRecent() == expected)
            precondition(HistoryStore.loadQueue().first?.lastPosition == 59)
            model.stop()
            precondition(model.recentItems == expected && HistoryStore.loadRecent() == expected)
            undo.undo()
            precondition(model.recentItems.map(\.id) == [item.id, other.id])
            precondition(model.recentItems.first?.lastPosition == 59 && HistoryStore.loadRecent() == model.recentItems)
            undo.redo()
            model.stop()
            precondition(HistoryStore.loadRecent() == expected)
            model.loadVideo(item.url, autoStart: false)
            precondition(model.recentItems.first?.id == item.id && model.currentTime == 59)
            model.stop()
        }
        print("Recents removal during playback, progress, Undo/Redo, Stop and reopen: OK")
    }
}
