import Foundation

/// Reverses membership and order without replacing the current values of surviving entries.
/// Playback may update Recents between a library action and Undo.
struct LibraryListUndo<Item: Identifiable> {
    private let order: [Item.ID]
    // These are the items removed by the edit, including when a Redo is applied.
    let restoredItems: [Item]
    private let removedIDs: Set<Item.ID>

    init?(before: [Item], after: [Item]) {
        let beforeIDs = before.map(\.id)
        let afterIDs = after.map(\.id)
        guard beforeIDs != afterIDs else { return nil }
        let afterIDSet = Set(afterIDs)
        order = beforeIDs
        restoredItems = before.filter { !afterIDSet.contains($0.id) }
        removedIDs = afterIDSet.subtracting(beforeIDs)
    }

    private init(order: [Item.ID], restoredItems: [Item], removedIDs: Set<Item.ID>) {
        self.order = order
        self.restoredItems = restoredItems
        self.removedIDs = removedIDs
    }

    func applying(
        to current: [Item], maximumCount: Int? = nil, restoring: (Item) -> Item = { $0 }
    ) -> [Item] {
        var result = current.filter { !removedIDs.contains($0.id) }
        var indexByID: [Item.ID: Int] = [:]
        indexByID.reserveCapacity(result.count + restoredItems.count)
        for index in result.indices { indexByID[result[index].id] = index }
        for item in restoredItems where indexByID[item.id] == nil {
            // A bounded recent history reserves space for all newer current entries first.
            // Older removed entries remain removed if new openings have filled its limit.
            if let maximumCount, result.count >= maximumCount { break }
            indexByID[item.id] = result.count
            result.append(restoring(item))
        }

        // Entries added since the action keep their slots; only the remembered IDs reorder.
        let orderedIDs = Set(order)
        // Never replace a different entry when a damaged list has ambiguous IDs.
        guard orderedIDs.count == order.count, indexByID.count == result.count else { return result }
        let indices = result.indices.filter { orderedIDs.contains(result[$0].id) }
        let orderedItems = order.compactMap { indexByID[$0].map { result[$0] } }
        for (index, item) in zip(indices, orderedItems) {
            result[index] = item
        }
        return result
    }

    func inverse(in current: [Item]) -> Self {
        // Redo reverses the action, even if playback already re-added a removed recent entry.
        Self(
            order: current.map(\.id),
            restoredItems: current.filter { removedIDs.contains($0.id) },
            removedIDs: Set(restoredItems.map(\.id))
        )
    }
}
