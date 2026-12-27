import Foundation

@main
struct TrackMetadataSmokeTest {
    static func main() throws {
        for time in [Double.nan, Double.infinity, Double.greatestFiniteMagnitude, Double(Int.max), -1] {
            guard TimeFormatting.duration(time) == "--:--" else {
                throw NSError(domain: "TrackMetadataSmokeTest.InvalidTime", code: 100)
            }
        }
        guard TimeFormatting.duration(3661.9) == "1:01:01" else {
            throw NSError(domain: "TrackMetadataSmokeTest.Time", code: 101)
        }
        let audio = AudioTrack(
            streamIndex: 1,
            codec: "eac3",
            profile: nil,
            channels: 6,
            channelLayout: "5.1",
            language: "eng",
            title: "English 5.1",
            isDefault: true
        )
        guard audio.displayName == "English 5.1" else {
            throw NSError(domain: "TrackMetadataSmokeTest.AudioName", code: 1)
        }

        let alternate = AudioTrack(
            streamIndex: 9, codec: "ac3", profile: nil, channels: 6, channelLayout: "5.1",
            language: "eng", title: audio.title, isDefault: false)
        let duplicate = AudioTrack(
            streamIndex: 7, codec: audio.codec, profile: nil, channels: 6, channelLayout: "5.1",
            language: "eng", title: audio.title, isDefault: false)
        let audioChoices = InspectorTrackOption.audio([audio, alternate, duplicate])
        precondition(audioChoices.map(\.id) == [audio.id, alternate.id, duplicate.id])
        precondition(
            audioChoices.map(\.name) == [
                "#1 · English 5.1 · E-AC-3", "English 5.1 · AC-3",
                "#7 · English 5.1 · E-AC-3",
            ])
        precondition(audioChoices.map(\.detail) == audioChoices.map { $0.name + " · 5.1" })
        precondition(InspectorTrackOption.audio([audio]).first?.name == audio.originalName)

        let spanishDefaultAudio = AudioTrack(
            streamIndex: 2,
            codec: "aac",
            profile: nil,
            channels: 2,
            channelLayout: "stereo",
            language: "spa",
            title: "Español",
            isDefault: true
        )
        func dts(_ language: String?) -> AudioTrack {
            AudioTrack(
                streamIndex: 0, codec: "dts", profile: "DTS-HD MA", channels: 6,
                channelLayout: "5.1(side)", language: language, title: nil, isDefault: true)
        }
        guard dts("en").originalAlternatives(in: [spanishDefaultAudio, audio]) == [audio],
            dts("en").originalAlternatives(in: [spanishDefaultAudio, dts("eng")]).isEmpty,
            dts("und").originalAlternatives(in: [audio]).isEmpty,
            dts(nil).originalAlternatives(in: [audio]).isEmpty,
            audio.originalAlternatives(in: [spanishDefaultAudio]).isEmpty
        else { throw NSError(domain: "TrackMetadataSmokeTest.OriginalAlternative", code: 16) }
        let englishAlternateAudio = AudioTrack(
            streamIndex: 3,
            codec: "eac3",
            profile: nil,
            channels: 6,
            channelLayout: "5.1",
            language: "eng",
            title: "English Atmos",
            isDefault: false
        )
        guard
            dts("en").originalAlternatives(in: [englishAlternateAudio, spanishDefaultAudio, audio])
                == [englishAlternateAudio, audio],
            englishAlternateAudio.sessionSummary(outputMode: .original).contains("Atmos"),
            audio.sessionSummary(outputMode: .original).contains("5.1"),
            englishAlternateAudio.inspectorDetail(outputMode: .original) == "English · Atmos",
            audio.inspectorDetail(outputMode: .original) == "English · 5.1",
            AudioOutputMode.allCases.filter({ $0 != .original }).allSatisfy({ mode in
                englishAlternateAudio.sessionSummary(outputMode: mode) == englishAlternateAudio.interpretedName
                    && audio.sessionSummary(outputMode: mode) == audio.interpretedName
                    && englishAlternateAudio.inspectorDetail(outputMode: mode) == "English"
                    && audio.inspectorDetail(outputMode: mode) == "English"
            })
        else {
            throw NSError(domain: "TrackMetadataSmokeTest.OutputSummary", code: 15)
        }
        guard
            AudioTrackSelection.preferredTrack(
                in: [spanishDefaultAudio, englishAlternateAudio],
                language: "eng"
            )?.id == englishAlternateAudio.id
        else {
            throw NSError(domain: "TrackMetadataSmokeTest.AudioPreference", code: 10)
        }

        let choices = LanguageNames.playbackPreferenceOptions
        let languageCodes = Set(choices.map(\.code))
        guard languageCodes.count == choices.count,
            choices.allSatisfy({ !$0.name.isEmpty && LanguageNames.canonical($0.code) == $0.code }),
            languageCodes.isSuperset(of: [
                "spa", "eng", "cat", "fra", "deu", "ita", "por", "jpn", "kor", "nld", "zho", "rus", "tur", "pol",
            ]),
            LanguageNames.canonical("en-US") == "eng", LanguageNames.canonical("dut") == "nld",
            LanguageNames.canonical("invalid-seed") == nil,
            LanguageNames.canonical("fre") == "fra", LanguageNames.canonical("zh-Hans") == "zho"
        else { throw NSError(domain: "TrackMetadataSmokeTest.PlaybackLanguages", code: 17) }
        let spanishMaster = AudioTrack(
            streamIndex: 9, codec: "aac", profile: nil, channels: 2, channelLayout: "stereo",
            language: "es-ES", title: "Castellano (from English master)", isDefault: true)
        guard
            AudioTrackSelection.preferredTrack(
                in: [spanishMaster, englishAlternateAudio], language: "eng") == englishAlternateAudio,
            AudioTrackSelection.preferredTrack(in: [spanishMaster], language: "eng") == nil,
            AudioTrackSelection.preferredTrack(in: [spanishMaster], language: "spa") == spanishMaster,
            LanguageNames.matches(preferred: "spa", language: nil, title: "Español 5.1"),
            LanguageNames.matches(preferred: "eng", language: " UND ", title: "English stereo"),
            !LanguageNames.matches(preferred: "eng", language: "hin", title: "Hindi from English master")
        else { throw NSError(domain: "TrackMetadataSmokeTest.LanguageBeforeTitle", code: 16) }

        let englishSDH = SubtitleTrack(
            streamIndex: 2,
            codec: "subrip",
            language: "eng",
            title: "SDH",
            isDefault: true,
            isForced: false,
            isHearingImpaired: true,
            externalPath: nil
        )
        let longPGS = SubtitleTrack(
            streamIndex: 4, codec: "hdmv_pgs_subtitle", language: "eng",
            title: "English · Music and dialogue (hearing impaired)",
            isDefault: false, isForced: false, isHearingImpaired: true, externalPath: nil)
        let external = SubtitleTrack(
            streamIndex: nil, codec: "subrip", language: nil, title: nil,
            isDefault: false, isForced: false, isHearingImpaired: false, externalPath: "/sample/Captions.srt")
        let untagged = SubtitleTrack(
            streamIndex: 6, codec: "ass", language: nil, title: "Captions",
            isDefault: false, isForced: true, isHearingImpaired: true, externalPath: nil)
        let sidecar = SubtitleTrack(
            streamIndex: nil, codec: "subrip", language: "spa", title: "SDH",
            isDefault: false, isForced: false, isHearingImpaired: true, externalPath: "/sample/Film.spa.SDH.srt")
        guard englishSDH.displayName == "English SDH", englishSDH.inspectorDetail == nil,
            sidecar.inspectorDetail == LanguageNames.name(for: "spa") + " · SDH",
            sidecar.displayName.contains(L10n.text("externos")) && sidecar.displayName.contains("Film.spa.SDH"),
            external.inspectorDetail == L10n.text("externos"),
            external.interpretedName == L10n.text("Subtítulos") + " " + L10n.text("externos"),
            untagged.inspectorDetail == L10n.text("forzados") + " SDH",
            untagged.interpretedName == L10n.text("Subtítulos") + " " + L10n.text("forzados") + " SDH",
            longPGS.inspectorDetail == "English · SDH", longPGS.displayName.contains("Music and dialogue"),
            longPGS.selectionNotice != nil, longPGS.stylingNotice != nil, englishSDH.selectionNotice == nil
        else {
            throw NSError(domain: "TrackMetadataSmokeTest.SubtitleName", code: 2)
        }

        let similarPGS = SubtitleTrack(
            streamIndex: 8, codec: "hdmv_pgs_subtitle", language: "eng", title: englishSDH.title,
            isDefault: false, isForced: false, isHearingImpaired: true, externalPath: nil)
        let otherExternal = SubtitleTrack(
            streamIndex: nil, codec: "srt", language: nil, title: nil,
            isDefault: false, isForced: false, isHearingImpaired: false, externalPath: "/other/Captions.srt")
        let subtitleChoices = InspectorTrackOption.subtitles([englishSDH, similarPGS, longPGS, external, otherExternal])
        precondition(
            subtitleChoices.map(\.name) == [
                "English SDH · SRT", "English SDH · PGS", longPGS.originalName,
                "4/5 · Captions · SRT", "5/5 · Captions · SRT",
            ])
        precondition(subtitleChoices[2].detail == longPGS.displayName)
        precondition(Set(subtitleChoices.map(\.detail)).count == 5)
        precondition(!subtitleChoices.contains { $0.detail.contains("/other/") || $0.detail.contains("/sample/") })

        let englishRegular = SubtitleTrack(
            streamIndex: 500,
            codec: "subrip",
            language: "eng",
            title: "English",
            isDefault: false,
            isForced: false,
            isHearingImpaired: false,
            externalPath: nil
        )
        guard
            SubtitleTrackSelection.preferredTrack(
                in: [englishSDH, englishRegular],
                language: "eng"
            )?.id == englishRegular.id
        else {
            throw NSError(domain: "TrackMetadataSmokeTest.PreferRegular", code: 3)
        }
        guard
            SubtitleTrackSelection.preferredTrack(
                in: [englishRegular, englishSDH],
                language: "eng",
                preference: .sdh
            )?.id == englishSDH.id
        else {
            throw NSError(domain: "TrackMetadataSmokeTest.PreferSDH", code: 12)
        }

        let englishForced = SubtitleTrack(
            streamIndex: 501,
            codec: "subrip",
            language: "eng",
            title: "English Forced",
            isDefault: false,
            isForced: true,
            isHearingImpaired: false,
            externalPath: nil
        )
        guard
            SubtitleTrackSelection.preferredTrack(
                in: [englishRegular, englishSDH, englishForced],
                language: "eng",
                preference: .forced
            )?.id == englishForced.id,
            SubtitleTrackSelection.preferredTrack(
                in: [englishRegular, englishSDH],
                language: "eng",
                preference: .forced
            ) == nil
        else {
            throw NSError(domain: "TrackMetadataSmokeTest.ForcedOnly", code: 13)
        }

        let spanishByTitle = SubtitleTrack(
            streamIndex: 6,
            codec: "subrip",
            language: "und",
            title: "Spanish",
            isDefault: false,
            isForced: false,
            isHearingImpaired: false,
            externalPath: nil
        )
        let spanishPGS = SubtitleTrack(
            streamIndex: 7,
            codec: "hdmv_pgs_subtitle",
            language: "spa",
            title: "Español PGS",
            isDefault: true,
            isForced: false,
            isHearingImpaired: false,
            externalPath: nil
        )
        guard
            SubtitleTrackSelection.preferredTrack(
                in: [spanishPGS, spanishByTitle],
                language: "spa"
            )?.id == spanishByTitle.id
        else {
            throw NSError(domain: "TrackMetadataSmokeTest.CompatibleOnly", code: 4)
        }
        guard spanishPGS.isSelectable,
            spanishPGS.unsupportedReason == nil,
            SubtitleTrackSelection.preferredTrack(
                in: [spanishPGS],
                language: "spa"
            )?.id == spanishPGS.id
        else {
            throw NSError(domain: "TrackMetadataSmokeTest.PGSFallback", code: 7)
        }
        let vobSub = SubtitleTrack(
            streamIndex: 8,
            codec: "dvd_subtitle",
            language: "eng",
            title: "VobSub",
            isDefault: false,
            isForced: false,
            isHearingImpaired: false,
            externalPath: nil
        )
        guard vobSub.isSelectable, vobSub.usesBitmapOCR, vobSub.unsupportedReason == nil else {
            throw NSError(domain: "TrackMetadataSmokeTest.VobSub", code: 8)
        }

        let englishBitmapSDH = SubtitleTrack(
            streamIndex: 9, codec: "hdmv_pgs_subtitle", language: "eng", title: "English SDH",
            isDefault: true, isForced: false, isHearingImpaired: true, externalPath: nil)
        let englishBitmapRegular = SubtitleTrack(
            streamIndex: 10, codec: "dvd_subtitle", language: "eng", title: "English",
            isDefault: false, isForced: false, isHearingImpaired: false, externalPath: nil)
        guard
            SubtitleTrackSelection.preferredTrack(
                in: [englishRegular, englishBitmapSDH], language: "eng", preference: .sdh
            )?.id == englishBitmapSDH.id,
            SubtitleTrackSelection.preferredTrack(
                in: [englishForced, englishSDH, englishBitmapRegular], language: "eng", preference: .standard
            )?.id == englishBitmapRegular.id,
            SubtitleTrackSelection.preferredTrack(
                in: [englishBitmapSDH, englishSDH], language: "eng", preference: .sdh
            )?.id == englishSDH.id,
            SubtitleTrackSelection.preferredTrack(
                in: [englishBitmapRegular, englishRegular], language: "eng", preference: .standard
            )?.id == englishRegular.id,
            SubtitleTrackSelection.preferredTrack(
                in: [englishBitmapSDH, englishRegular], language: "eng", preference: .forced
            ) == nil
        else {
            throw NSError(domain: "TrackMetadataSmokeTest.PreferenceBeforeOCRCost", code: 14)
        }

        guard MediaPresentation.resolutionLabel(width: 3840, height: 1608) == "4K",
            MediaPresentation.resolutionLabel(width: 4096, height: 1716) == "4K",
            MediaPresentation.resolutionLabel(width: 1920, height: 1080) == "Full HD",
            MediaPresentation.dolbyVisionProfile(8, compatibilityID: 1) == "Perfil 8.1"
        else {
            throw NSError(domain: "TrackMetadataSmokeTest.MediaPresentation", code: 5)
        }

        let coverArt = VideoStreamCandidate(
            index: 0,
            width: 1_000,
            height: 1_000,
            isDefault: true,
            isAttachedPicture: true
        )
        let feature = VideoStreamCandidate(
            index: 3,
            width: 3_840,
            height: 2_160,
            isDefault: false,
            isAttachedPicture: false
        )
        guard VideoStreamSelection.primaryStreamIndex(in: [coverArt, feature]) == feature.index,
            VideoStreamSelection.primaryStreamIndex(in: [coverArt]) == nil
        else {
            throw NSError(domain: "TrackMetadataSmokeTest.VideoSelection", code: 11)
        }

        let queue = [
            QueueMediaItem(path: "/A.mkv", title: "A"),
            QueueMediaItem(path: "/B.mkv", title: "B"),
            QueueMediaItem(path: "/C.mkv", title: "C"),
        ]
        guard QueueOrdering.moving(queue, fromOffsets: [0], toOffset: queue.endIndex).map(\.title) == ["B", "C", "A"],
            QueueOrdering.moving(queue, fromOffsets: [2], toOffset: 0).map(\.title) == ["C", "A", "B"],
            QueueOrdering.moving(queue, fromOffsets: [1], toOffset: queue.endIndex).map(\.title) == ["A", "C", "B"]
        else {
            throw NSError(domain: "TrackMetadataSmokeTest.QueueOrdering", code: 6)
        }

        let longerQueue = [
            QueueMediaItem(path: "/A.mkv", title: "A"),
            QueueMediaItem(path: "/B.mkv", title: "B"),
            QueueMediaItem(path: "/C.mkv", title: "C"),
            QueueMediaItem(path: "/D.mkv", title: "D"),
            QueueMediaItem(path: "/E.mkv", title: "E"),
        ]
        guard
            QueueOrdering.moving(longerQueue, fromOffsets: [4], toOffset: 1).map(\.title) == ["A", "E", "B", "C", "D"],
            QueueOrdering.moving(longerQueue, fromOffsets: [3], toOffset: 1).map(\.title) == ["A", "D", "B", "C", "E"],
            QueueOrdering.moving(longerQueue, fromOffsets: [1], toOffset: 3).map(\.title) == ["A", "C", "B", "D", "E"],
            QueueOrdering.moving(longerQueue, fromOffsets: [3], toOffset: 3).map(\.title) == ["A", "B", "C", "D", "E"]
        else {
            throw NSError(domain: "TrackMetadataSmokeTest.QueueOrderingUpward", code: 9)
        }

        func move(_ id: String, by offset: Int) -> [QueueMediaItem]? {
            QueueOrdering(longerQueue, row: .item(id))?.moving(by: offset)
        }
        guard let movedUp = move("/D.mkv", by: -1),
            movedUp.map(\.title) == ["A", "B", "D", "C", "E"],
            let movedDown = move("/B.mkv", by: 1),
            movedDown.map(\.title) == ["A", "C", "B", "D", "E"],
            move("/A.mkv", by: -1) == nil,
            move("/E.mkv", by: 1) == nil,
            move("/missing.mkv", by: 1) == nil,
            move("/C.mkv", by: 0) == nil
        else {
            throw NSError(domain: "TrackMetadataSmokeTest.KeyboardQueueOrdering", code: 12)
        }

        try checkSeasonOrder(longerQueue)
        print("Track preferences, scope 4K, Dolby Vision profile, drag ordering, and keyboard ordering: OK")
    }

    private static func checkSeasonOrder(_ titles: [QueueMediaItem]) throws {
        var queue = titles
        let slots = [0, 2, 4]
        for i in slots { queue[i].seasonID = "/series" }
        queue[1].seasonID = "/single"
        let onlyEpisode = QueueOrdering(queue, row: .item(queue[1].id))
        let wholeSeason = QueueOrdering(queue, row: .season("/single"))
        guard onlyEpisode?.canMoveDown == false, onlyEpisode?.canMoveUp == false,
            onlyEpisode?.moving(before: nil) == nil,
            onlyEpisode?.neighbourAfterRemoval == .item(queue[3].id),
            QueueOrdering([queue[1]], row: .item(queue[1].id))?.neighbourAfterRemoval == nil,
            QueueOrdering(queue, row: .item(queue[3].id))?.neighbourAfterRemoval == .season("/single"),
            QueueOrdering(titles, row: .item(titles[0].id))?.neighbourAfterRemoval == .item(titles[1].id),
            wholeSeason?.moving(before: nil) == [queue[0], queue[2], queue[3], queue[4], queue[1]],
            wholeSeason?.moving(before: "/missing") == nil,
            wholeSeason?.moving(by: 1) == wholeSeason?.moving(before: nil)
        else { throw NSError(domain: "TrackMetadataSmokeTest.SingleEpisode", code: 13) }

        // Every insertion boundary, including the two that leave the source in place.
        for (from, slot) in slots.enumerated() {
            guard let order = QueueOrdering(queue, row: .item(queue[slot].id)),
                order.neighbourAfterRemoval == .item(queue[slots[from == 2 ? 1 : from + 1]].id),
                order.moving(before: queue[1].id) == nil, order.moving(before: queue[3].id) == nil
            else { throw NSError(domain: "TrackMetadataSmokeTest.CrossSeason", code: 14) }
            for boundary in 0...slots.count {
                var siblings = slots.map { queue[$0] }
                let target = boundary > from ? boundary - 1 : boundary
                let moving = siblings.remove(at: from)
                siblings.insert(moving, at: target)
                var expected = queue
                for (index, item) in zip(slots, siblings) { expected[index] = item }
                let before = boundary == slots.count ? nil : queue[slots[boundary]].id
                let result = expected == queue ? nil : expected
                guard order.moving(before: before) == result, order.moving(by: target - from) == result else {
                    throw NSError(domain: "TrackMetadataSmokeTest.EpisodeSlot", code: 15)
                }
            }
        }
    }
}
