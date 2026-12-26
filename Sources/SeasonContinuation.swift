import Foundation

/// A choice in the persisted, user-controlled Playlist order, never filename order.
struct SeasonContinuation: Equatable {
    let item: QueueMediaItem
    let progress: LibraryProgress
    var position: Double { progress.savedPosition }
    var displayPosition: Double { progress.displayPosition }

    static func target(
        seasonID: String, items: [QueueMediaItem], recent: [RecentMediaItem], analysis: LibraryProgress.Analysis? = nil
    ) -> Self? {
        guard let item = items.first(where: { $0.seasonID == seasonID && $0.watched != true }) else {
            return nil
        }
        let record = recent.first { $0.path == item.path }
        return Self(item: item, progress: LibraryProgress(queued: item, recent: record, analysis: analysis))
    }
}

/// One resume hint for both sidebars and Continue Season. A new probe
/// supersedes the old duration, without overwriting the saved position.
struct LibraryProgress: Equatable {
    struct Analysis: Equatable {
        let path: String
        let duration: Double
    }

    let savedPosition: Double
    let duration: Double

    init(queued: QueueMediaItem?, recent: RecentMediaItem?, analysis: Analysis?) {
        savedPosition = Self.resumePosition(queued: queued, recent: recent)
        let probed = analysis.flatMap { $0.path == (queued?.path ?? recent?.path) ? $0.duration : nil }
        duration = [probed, queued?.duration, recent?.duration].compactMap { $0 }.first { $0.isFinite && $0 > 0 } ?? 0
    }

    var displayPosition: Double {
        duration > 0 && Self.restartsAtBeginning(savedPosition, duration: duration) ? 0 : savedPosition
    }

    /// Match ordinary library playback, including a completed item explicitly marked pending.
    static func resumePosition(queued: QueueMediaItem?, recent: RecentMediaItem?) -> Double {
        let saved =
            (queued?.watched == true || queued?.progress == 1 ? 0 : queued?.lastPosition)
            ?? recent?.lastPosition ?? 0
        return saved.isFinite ? max(0, saved) : 0
    }

    static func restartsAtBeginning(_ position: Double, duration: Double) -> Bool {
        position >= max(0, duration - 30)
    }
}
