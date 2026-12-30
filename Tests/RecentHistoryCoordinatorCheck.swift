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
        for position in [9.0, 73.0, 709.0, 720.0] {
            checkUndoAfterSwitch(to: position)
        }
        checkReopenedTailAtLimit()
        checkFinalTickAndStop()
        checkWatchedPreview()
        print("Recents removal during playback, progress, Undo/Redo, Stop and reopen: OK")
    }

    @MainActor private static func checkWatchedPreview() {
        let url = URL(fileURLWithPath: "/synthetic-history/preview.mkv")
        for scenario in ["inspect", "pending", "legacy", "playing", "restart"] {
            let item = QueueMediaItem(
                path: url.path, title: "Preview", lastPosition: scenario == "legacy" ? nil : 243,
                duration: 900, watched: true)
            HistoryStore.saveQueue([item])
            HistoryStore.saveRecent([
                RecentMediaItem(
                    path: url.path, title: item.title, lastOpened: .distantPast, lastPosition: 243, duration: 900)
            ])
            let model = StreamCoordinator(libraryRecovery: nil)
            model.loadVideo(url, autoStart: false, startingAt: scenario == "restart" ? 0 : nil)
            model.duration = 900
            precondition(model.currentTime == 0, "A watched item still offers a restart")
            switch scenario {
            case "pending", "legacy":
                model.setWatched(item, watched: false)
                precondition(model.currentTime == 243)
                model.setWatched(item, watched: true)
                precondition(model.currentTime == 0)
            case "playing":
                model.beginSyntheticPlaybackSessionForChecks()
                model.airPlay.onPlaybackUpdate?(89, 900, true)
            default: break
            }
            model.stop()
            let expected: Double = scenario == "playing" ? 89 : (scenario == "restart" ? 0 : 243)
            let reopened = StreamCoordinator(libraryRecovery: nil)
            precondition(reopened.recentItems.first?.lastPosition == expected)
            precondition(reopened.queueItems.first?.lastPosition == (scenario == "legacy" ? nil : expected))
            reopened.setWatched(item, watched: false)
            reopened.loadVideo(url, autoStart: false)
            precondition(reopened.currentTime == expected, "The preview replaced the saved point: \(scenario)")
            reopened.stop()
        }
    }

    @MainActor private static func checkFinalTickAndStop() {
        let item = QueueMediaItem(path: "/synthetic-history/last.mkv", title: "Last")
        HistoryStore.saveQueue([item])
        HistoryStore.saveRecent([])
        let model = StreamCoordinator(libraryRecovery: nil)
        model.loadVideo(item.url, autoStart: false)
        model.stop()
        model.duration = 720
        model.beginSyntheticPlaybackSessionForChecks()
        model.airPlay.onPlaybackUpdate?(720, 720, true)
        model.airPlay.onPlaybackEnded?()
        let completed = HistoryStore.loadQueue()
        let history = HistoryStore.loadRecent()
        precondition(completed.first?.watched == true && completed.first?.lastPosition == 720)
        precondition(history.first?.lastPosition == 0 && history.first?.duration == 720)
        model.stop()
        precondition(HistoryStore.loadQueue() == completed && HistoryStore.loadRecent() == history)
        let reopened = StreamCoordinator(libraryRecovery: nil)
        precondition(reopened.queueItems == completed && reopened.recentItems == history)
    }

    @MainActor private static func checkReopenedTailAtLimit() {
        let recent = (0..<HistoryStore.maximumRecentItems).map { index in
            RecentMediaItem(
                path: "/synthetic-history/\(index).mkv", title: "\(index)", lastOpened: .distantPast,
                lastPosition: 12, duration: 7200)
        }
        HistoryStore.saveQueue([])
        HistoryStore.saveRecent(recent)
        let model = StreamCoordinator(libraryRecovery: nil)
        let tail = recent[recent.count - 1]
        model.focusedRecentItemID = tail.id
        model.loadVideo(tail.url, autoStart: false, startingAt: 1975)
        model.duration = 7200
        model.stop()
        precondition(model.recentItems.map(\.id) == recent.map(\.id))
        let next = URL(fileURLWithPath: "/synthetic-history/another.mkv")
        model.loadVideo(next, autoStart: false)
        model.stop()
        let expected = [next.path] + recent.dropLast(2).map(\.id) + [tail.id]
        precondition(model.recentItems.map(\.id) == expected && model.focusedRecentItemID == tail.id)
        precondition(HistoryStore.loadRecent() == model.recentItems)
        let reopened = StreamCoordinator(libraryRecovery: nil)
        reopened.loadVideo(tail.url, autoStart: false)
        precondition(reopened.currentTime == 1975 && reopened.queueItems.isEmpty)
        reopened.stop()
    }

    @MainActor private static func checkUndoAfterSwitch(to position: Double) {
        let item = QueueMediaItem(
            path: "/synthetic-history/episode.mkv", title: "Episode", lastPosition: 31, duration: 720,
            displayTitleOverride: "Edited")
        let other = QueueMediaItem(path: "/synthetic-history/other.mkv", title: "Other", lastPosition: 127)
        HistoryStore.saveQueue([item, other])
        HistoryStore.saveRecent([])
        let model = StreamCoordinator(libraryRecovery: nil)
        let undo = UndoManager()
        undo.groupsByEvent = false
        model.setLibraryUndoManager(undo)
        model.loadVideo(item.url, autoStart: false)
        model.stop()
        model.duration = 720
        model.beginSyntheticPlaybackSessionForChecks()
        undo.beginUndoGrouping()
        model.clearQueue()
        model.clearRecent()
        undo.endUndoGrouping()
        model.airPlay.onPlaybackUpdate?(73, 720, true)
        if position == 720 {
            model.airPlay.onPlaybackEnded?()
        } else {
            model.airPlay.onPlaybackUpdate?(position, 720, false)
        }
        model.loadVideo(other.url, autoStart: false)
        model.stop()
        undo.undo()
        undo.redo()
        undo.undo()
        let queue = HistoryStore.loadQueue()
        let expectedStart = position > 690 ? 0 : position
        precondition(queue.count == 2 && queue.last == other)
        precondition(queue[0].displayTitleOverride == "Edited" && queue[0].lastPosition == position)
        precondition((queue[0].watched == true) == (position == 720))
        precondition(HistoryStore.loadRecent().first { $0.id == item.id }?.lastPosition == expectedStart)
        let reopened = StreamCoordinator(libraryRecovery: nil)
        reopened.loadVideo(item.url, autoStart: false)
        // A near-end position is reset after analysis, not on initial selection.
        precondition(reopened.currentTime == (position == 720 ? 0 : position))
        reopened.stop()
    }
}
