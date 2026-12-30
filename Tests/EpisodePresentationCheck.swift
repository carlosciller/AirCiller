import Foundation

enum EpisodePresentationCheck {
    private static func checkMovieTitles() {
        let web = MovieTitle(stem: "Last.Train.2022.2160p.4K.WEB.x265.10bit.AAC5.1-[AB.CD - AB.EF]")
        precondition(web?.label == "Last Train (2022)")
        precondition(web?.libraryDetail(measured: nil) == "2022 · 4K · WEB")
        precondition(web?.release.group == nil)
        precondition(MovieTitle.detailVariants("2022 · 4K · WEB") == ["2022 · 4K · WEB", "2022 · 4K", "2022"])
        precondition(MovieTitle.detailVariants("Criterion") == ["Criterion"])
        precondition(MovieTitle(stem: "Last.Train.2022.1080p.DCP.x264")?.release.source == "DCP")
        let bracketed = MovieTitle(stem: "Last Train (2022) (1080p BluRay x265 10bit Example)")
        precondition(bracketed?.label == web?.label)
        precondition(bracketed?.libraryDetail(measured: nil) == "2022 · Full HD · Blu-ray")
        for variant in [
            "Last.Train.2022.Criterion.1080p.BluRay.x265-Group",
            "Last Train (2022) Criterion (1080p BluRay x265)",
            "Last Train (2022) Criterion Collection 1080p BluRay",
        ] {
            let edition = MovieTitle(stem: variant)
            precondition(edition?.label == web?.label && edition?.release.source == "Blu-ray")
            precondition(edition?.libraryDetail(measured: nil) == "2022 · Full HD · Criterion")
        }
        precondition(MovieTitle(stem: "Last Train 2022 Criterion")?.libraryDetail(measured: nil) == "2022 · Criterion")
        precondition(MovieTitle(stem: "The.Criterion.2020.4K.BluRay")?.release.edition == nil)
        precondition(MovieTitle(stem: "The.Web.2020")?.release.source == nil)
        precondition(MovieTitle(stem: "Last.Train.2022.2160p.4K.WEB-DL.H265")?.release.source == "WEB-DL")
        precondition(MovieTitle(stem: "Last Train (2022)")?.label == "Last Train (2022)")
        precondition(MovieTitle(stem: "Film 2049") == nil)
        precondition(MovieTitle(stem: "Last.Train.S02E01.2022.2160p.4K.WEB.x265") == nil)
        let stem = "The.Last.Train.to.San.Sebastián.2026.1080p.WEB-DL.H264.AAC2.0-Example"
        let movie = MovieTitle(stem: stem)
        precondition(movie?.name == "The Last Train to San Sebastián" && movie?.year == "2026")
        precondition(movie?.release.source == "WEB-DL" && movie?.release.group == "Example")
        precondition(movie?.release.playlistDetail(year: "2026", measuredResolution: nil) == "2026 · Full HD · WEB-DL")
        let disc = MovieTitle(stem: "The.Last.Train.to.San.Sebastián.2026.2160p.UHD.BluRay.REMUX.HEVC-Another")
        precondition(disc?.label == movie?.label && disc?.release.source == "Blu-ray REMUX")
        precondition(disc?.release.playlistDetail(year: "2026", measuredResolution: nil) == "2026 · 4K · REMUX")
        precondition(disc?.release.playlistDetail(year: "2026", measuredResolution: "720p") == "2026 · 720p · REMUX")
        for tag in ["WEB-DL", "Blu-ray", "BluRay.DTS-HD", "AMZN.WEB-DL.H264", "WEB-DL-x264"] {
            let release = MovieTitle(stem: "Example.2020.1080p." + tag)?.release
            precondition(release?.source != nil && release?.group == nil)
        }
        let plain = MovieTitle(stem: "The.WEBRip.Story.2010")
        precondition(
            plain?.release.source == nil && plain?.release.playlistDetail(year: "2010", measuredResolution: nil) == nil)
        precondition(MovieTitle(stem: "Before_Dawn_1998_2160p_WEBRip")?.label == "Before Dawn (1998)")
        precondition(MovieTitle(stem: "2001.A.Space.Odyssey.1968.1080p.BluRay")?.name == "2001 A Space Odyssey")
        precondition(MovieTitle(stem: "Blade.Runner.2049.2160p.HEVC")?.name == "Blade Runner 2049")
        precondition(MovieTitle(stem: "Été.2.0.1080p.x264")?.name == "Été 2.0")
        precondition(MovieTitle(stem: "Dr. Strangelove (1964) 720p BluRay")?.label == "Dr. Strangelove (1964)")
        precondition(MovieTitle(stem: "L.A.Confidential.1997.1080p.BluRay")?.name == "L.A. Confidential")
        precondition(MovieTitle(stem: "Broken.Flowers.2005")?.label == "Broken Flowers (2005)")
        precondition(MovieTitle(stem: "The.Only.Living.Pickpocket")?.label == "The Only Living Pickpocket")
        precondition(MovieTitle(stem: "Dune.2021.2160p")?.label == "Dune (2021)")
        precondition(MovieTitle(stem: "Dune.1984.BluRay.x264")?.label == "Dune (1984)")
        precondition(MovieTitle(stem: "Dune.2021.2160p.AMZN.WEB-DL.DDP5.1")?.label == "Dune (2021)")
        precondition(MovieTitle(stem: "An.Extended.Story.2022.1080p.BluRay")?.name == "An Extended Story")
        for variant in ["Film.2003.Director's.Cut.1080p.BluRay", "Film.2003.1080p.BluRay.Director's.Cut"] {
            precondition(MovieTitle(stem: variant)?.label == "Film · Director's Cut (2003)")
        }
        for ambiguous in ["My.Name", "A film 1080p", "Movie.2024.1080p.Unknown", "Show.1x02.Name.720p.HDTV"] {
            precondition(MovieTitle(stem: ambiguous) == nil)
        }
        var item = QueueMediaItem(path: "/library/\(stem).mkv", title: stem)
        let recent = RecentMediaItem(
            path: item.path, title: stem, lastOpened: Date(), lastPosition: 0, duration: 10)
        precondition(item.readableTitle == "The Last Train to San Sebastián (2026)")
        precondition(LibraryPreview.queued(item).title == LibraryPreview.recent(recent).title)
        precondition(item.displayTitle == stem && item.url.lastPathComponent == stem + ".mkv")
        item.displayTitleOverride = "My.Title.2023.1080p.HDTV"
        precondition(item.movieTitle == nil)
        precondition(item.readableTitle == item.displayTitleOverride)
        item.displayTitleOverride = nil
        item.seasonID = "/library"
        precondition(item.movieTitle == nil)
        precondition(item.readableTitle == stem)
    }

    @MainActor static func run() throws {
        checkMovieTitles()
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
        precondition(standalone.readableTitle == base)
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
