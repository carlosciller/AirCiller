import Foundation

@main
struct SeasonContinuationSmokeTest {
    static func main() {
        let first = QueueMediaItem(
            path: "/fixture/02.mkv", title: "Episode 2", seasonID: "s", lastPosition: 42, duration: 100)
        let second = QueueMediaItem(
            path: "/fixture/01.mkv", title: "Episode 1", seasonID: "s", lastPosition: 17, duration: 100)
        let other = QueueMediaItem(path: "/fixture/other.mkv", title: "Other", seasonID: "other")
        func target(_ items: [QueueMediaItem], recent: [RecentMediaItem] = []) -> SeasonContinuation? {
            SeasonContinuation.target(seasonID: "s", items: items, recent: recent)
        }
        precondition(target([other, first, second])?.item.id == first.id, "Manual order must win over filename order")
        precondition(target([first, second])?.position == 42)
        precondition(target([second, first])?.item.id == second.id, "Reordering immediately changes the target")
        var watched = first
        watched.watched = true
        precondition(target([watched, second])?.item.id == second.id)
        var lastWatched = second
        lastWatched.watched = true
        precondition(target([watched, lastWatched]) == nil, "Do not silently replay a completed season")
        precondition(target([]) == nil && target([other]) == nil)
        var pending = first
        pending.lastPosition = 100
        precondition(target([pending])?.position == 0, "Completed episode marked pending starts at the beginning")
        pending.lastPosition = nil
        let recent = RecentMediaItem(
            path: first.path, title: first.title, lastOpened: .distantPast, lastPosition: 23, duration: 100)
        precondition(target([pending], recent: [recent])?.position == 23, "Legacy recent progress remains usable")
        pending.lastPosition = 0
        precondition(target([pending], recent: [recent])?.position == 0, "Explicit queue zero overrides Recents")
        pending.lastPosition = -.infinity
        precondition(target([pending])?.position == 0)
        pending.lastPosition = -7
        precondition(target([pending])?.position == 0)
        precondition(LibraryProgress.resumePosition(queued: nil, recent: recent) == 23)
        precondition(LibraryProgress.resumePosition(queued: nil, recent: nil) == 0)
        var ending = first
        ending.lastPosition = 69
        precondition(target([ending])?.displayPosition == 69)
        ending.lastPosition = 70
        precondition(target([ending])?.displayPosition == 0, "Never promise a resume during the final 30 seconds")
        precondition(target([ending])?.position == 70, "Only the new probe can discard the saved time")
        ending.duration = nil
        precondition(target([ending], recent: [recent])?.displayPosition == 0)
        precondition(target([ending])?.displayPosition == 70, "Do not infer the end without a duration")
        precondition(LibraryProgress.resumePosition(queued: watched, recent: recent) == 0)
        precondition(LibraryProgress.resumePosition(queued: first, recent: recent) == 42)
        let legacy = LibraryProgress(queued: nil, recent: recent, analysis: nil)
        precondition(legacy.displayPosition == 23 && legacy.duration == 100)
        ending.duration = 100
        let sameFile = LibraryProgress(queued: ending, recent: recent, analysis: .init(path: ending.id, duration: 200))
        precondition(sameFile.displayPosition == 70 && sameFile.duration == 200)
        let differentFile = LibraryProgress(
            queued: ending, recent: recent, analysis: .init(path: other.id, duration: 200))
        precondition(differentFile.displayPosition == 0 && differentFile.duration == 100)
        // No file-system filtering: a missing pending episode is not silently skipped.
        precondition(target([first, second])?.item.path == "/fixture/02.mkv")
        print("Season continuation: manual order, watched state, resume, legacy progress and completed seasons: OK")
    }
}
