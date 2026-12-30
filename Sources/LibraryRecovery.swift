import Foundation

/// All calls run on the app's main actor. Tests supply an isolated preferences
/// domain and directory; this service never opens media or credentials.
@MainActor
struct LibraryRecovery {
    typealias Collection = LibraryRecoveryArchive.Collection

    enum Problem: Equatable {
        case malformedData
        case duplicateFiles
        case unrecognizedFormat
        case archive(LibraryRecoveryArchive.Failure)
    }

    struct Issue: Identifiable {
        var id: Collection { collection }
        let collection: Collection
        let problem: Problem
        let expectedValue: Data
        let checkpoint: LibraryRecoveryArchive.Record?

        var duplicates: [Duplicate] {
            guard problem == .duplicateFiles else { return [] }
            switch collection {
            case .queue:
                guard let items = try? JSONDecoder().decode([QueueMediaItem].self, from: expectedValue) else {
                    return []
                }
                return Duplicate.groups(items) { item in
                    let position = TimeFormatting.duration(item.lastPosition ?? 0)
                    let folder = item.seasonID.map { URL(filePath: $0, directoryHint: .isDirectory).lastPathComponent }
                    return [
                        position, item.watched == true ? L10n.text("Visto") : nil, item.displayTitle, folder,
                    ].compactMap { $0 }.joined(separator: " · ")
                }
            case .recent:
                guard let items = try? JSONDecoder().decode([RecentMediaItem].self, from: expectedValue) else {
                    return []
                }
                return Duplicate.groups(items) { item in
                    let opened = item.lastOpened.formatted(date: .abbreviated, time: .shortened)
                    return [TimeFormatting.duration(item.lastPosition), opened, item.title].joined(separator: " · ")
                }
            case .seasons: return []
            }
        }
    }

    struct Duplicate: Identifiable {
        struct Entry: Identifiable {
            let id: Int
            let detail: String
        }
        let id: String
        let entries: [Entry]

        fileprivate static func groups<Item: Identifiable>(
            _ items: [Item], detail: (Item) -> String
        ) -> [Duplicate] where Item.ID == String {
            let offsets = Dictionary(grouping: items.indices) { items[$0].id }
            return items.indices.compactMap { index in
                let id = items[index].id
                guard let group = offsets[id], group.count > 1, group.first == index else { return nil }
                return Duplicate(id: id, entries: group.map { Entry(id: $0, detail: detail(items[$0])) })
            }
        }
    }

    enum Resolution {
        case checkpoint
        case reset
        case keepEntries([String: Int])
    }

    enum Failure: Error {
        case changedSinceInspection
        case noValidCheckpoint
        case missingOriginal
        case invalidSelection
    }

    let defaults: UserDefaults
    let archive: LibraryRecoveryArchive

    static func production() -> LibraryRecovery? {
        #if AIRCILLER_UI_CHECKS || AIRCILLER_PLAYBACK_CHECKS
            // Synthetic runners must opt in with their own temporary directory.
            return nil
        #else
            guard let domain = Bundle.main.bundleIdentifier,
                let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            else { return nil }
            return LibraryRecovery(
                defaults: .standard,
                archive: .init(
                    directory: support.appendingPathComponent(domain).appendingPathComponent("Library Recovery")))
        #endif
    }

    static func key(_ collection: Collection) -> String {
        switch collection {
        case .queue: HistoryStore.queueKey
        case .recent: HistoryStore.recentKey
        case .seasons: HistoryStore.seasonsKey
        }
    }

    static func collectionName(_ collection: Collection) -> String {
        switch collection {
        case .queue: L10n.text("Playlist")
        case .recent: L10n.text("Recientes")
        case .seasons: L10n.text("Temporadas")
        }
    }

    static func explanation(_ problem: Problem) -> String {
        switch problem {
        case .malformedData:
            L10n.text("No se pueden leer los datos guardados. Se ha conservado una copia del fallo.")
        case .duplicateFiles:
            L10n.text(
                "Hay varias entradas para el mismo archivo en esta lista. Se han conservado los datos sin combinar el progreso."
            )
        case .unrecognizedFormat:
            L10n.text(
                "Esta versión no reconoce el formato guardado. Los datos se han conservado; comprueba si necesitas una versión más reciente de AirCiller."
            )
        case .archive(.unsupportedVersion):
            L10n.text("La copia usa una versión de recuperación no compatible. No se ha sustituido ningún dato.")
        case .archive(.permissionDenied):
            L10n.text(
                "No hay permiso para acceder a la carpeta de recuperación. Comprueba sus permisos en Finder y vuelve a intentarlo."
            )
        case .archive(.tooLarge):
            L10n.text(
                "Los datos superan el límite de recuperación de 4 MiB por archivo. Se conservan los datos actuales; no se ha recortado la lista."
            )
        case .archive(.occupiedIncident):
            L10n.text(
                "Hay otro fallo sin resolver. Se conservan ambos estados; revisa las copias antes de sustituir datos.")
        case .archive(.malformedRecord), .archive(.unsafeLocation):
            L10n.text(
                "La carpeta de recuperación contiene un archivo no válido. Revísala en Finder; no se ha sustituido ningún dato."
            )
        case .archive(.readFailed):
            L10n.text(
                "No se ha podido leer la copia de recuperación. Comprueba que la carpeta esté disponible y vuelve a intentarlo."
            )
        case .archive(.writeFailed):
            L10n.text(
                "No se ha podido guardar la copia de recuperación. Comprueba el espacio libre y vuelve a intentarlo. Los datos actuales siguen intactos."
            )
        }
    }

    /// Checkpoint on startup, not on every five-second progress update. An
    /// unresolved incident freezes its useful checkpoint. No fallback is saved.
    func inspect() -> [Issue] {
        Collection.allCases.compactMap { collection in
            let key = Self.key(collection)
            guard let value = defaults.object(forKey: key) else { return nil }
            let raw = originalRepresentation(value)
            guard let raw else {
                // UserDefaults values are property-list types; do not silently
                // interpret an unexpected representation as an empty library.
                return Issue(
                    collection: collection, problem: .unrecognizedFormat,
                    expectedValue: Data(), checkpoint: nil)
            }
            let validation = (value as? Data).map { HistoryStore.validation($0, key: key) } ?? .unreadable
            if validation == .valid {
                do {
                    try archive.checkpoint(raw, collection: collection) {
                        // Only the validated, still-current preference can prove
                        // a repair made outside the app. An empty fallback can't.
                        guard defaults.data(forKey: key) == raw,
                            let rows = try? JSONSerialization.jsonObject(with: raw) as? [Any]
                        else { return false }
                        return !rows.isEmpty
                    }
                    return nil
                } catch {
                    return Issue(
                        collection: collection, problem: archiveProblem(error),
                        expectedValue: raw, checkpoint: nil)
                }
            }
            let problem: Problem
            if validation == .duplicateFiles {
                problem = .duplicateFiles
            } else if let data = value as? Data,
                (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) == nil
            {
                problem = .malformedData
            } else {
                problem = .unrecognizedFormat
            }
            do {
                try archive.preserveIncident(raw, collection: collection)
                let stored = try archive.read(collection, slot: .checkpoint)
                let checkpoint = stored.flatMap {
                    HistoryStore.validates($0.payload, key: key) ? $0 : nil
                }
                return Issue(
                    collection: collection, problem: problem,
                    expectedValue: raw, checkpoint: checkpoint)
            } catch {
                return Issue(
                    collection: collection, problem: archiveProblem(error),
                    expectedValue: raw, checkpoint: nil)
            }
        }
    }

    /// Call only after confirmation. The choice is bound to the exact bytes
    /// the user saw, including the original order of any duplicate entries.
    func restore(_ issue: Issue, resolution: Resolution) throws {
        let key = Self.key(issue.collection)
        guard let value = defaults.object(forKey: key), let raw = originalRepresentation(value) else {
            throw Failure.missingOriginal
        }
        guard raw == issue.expectedValue, !HistoryStore.canWrite(key, defaults: defaults) else {
            throw Failure.changedSinceInspection
        }
        let replacement: Data
        switch resolution {
        case .checkpoint:
            guard let expected = issue.checkpoint,
                let current = try archive.read(issue.collection, slot: .checkpoint), current == expected,
                HistoryStore.validates(current.payload, key: key)
            else { throw Failure.noValidCheckpoint }
            replacement = current.payload
        case .reset:
            guard issue.problem != .duplicateFiles else { throw Failure.invalidSelection }
            replacement = Data("[]".utf8)
        case .keepEntries(let selections):
            replacement = try resolving(issue, key: key, selections: selections)
        }
        // Preservation must succeed again before any live value is replaced.
        try archive.preserveIncident(raw, collection: issue.collection)
        // Marking precedes the preferences change. If the app stops here, the
        // next inspection sees the same bad bytes and reopens the incident.
        try archive.markResolved(raw, collection: issue.collection)
        defaults.set(replacement, forKey: key)
        // UserDefaults has no transactional disk-write acknowledgement. This
        // API changes preferences; it does not claim a durable disk commit.
    }

    private func resolving(_ issue: Issue, key: String, selections: [String: Int]) throws -> Data {
        let groups = issue.duplicates
        guard !groups.isEmpty, selections.count == groups.count else { throw Failure.invalidSelection }
        var excluded = Set<Int>()
        for group in groups {
            guard let keep = selections[group.id], group.entries.contains(where: { $0.id == keep }) else {
                throw Failure.invalidSelection
            }
            for entry in group.entries where entry.id != keep { excluded.insert(entry.id) }
        }
        // Filter complete records so a newer writer's extra fields survive
        // alongside the chosen title, folder, watched flag and position.
        guard let rows = try JSONSerialization.jsonObject(with: issue.expectedValue) as? [[String: Any]] else {
            throw Failure.invalidSelection
        }
        let kept = rows.indices.compactMap { excluded.contains($0) ? nil : rows[$0] }
        let data = try JSONSerialization.data(withJSONObject: kept)
        guard HistoryStore.validates(data, key: key) else { throw Failure.invalidSelection }
        return data
    }

    private func originalRepresentation(_ value: Any) -> Data? {
        if let data = value as? Data { return data }
        return try? PropertyListSerialization.data(
            fromPropertyList: ["originalPreferenceValue": value], format: .binary, options: 0)
    }

    private func archiveProblem(_ error: Error) -> Problem {
        .archive((error as? LibraryRecoveryArchive.Failure) ?? .writeFailed)
    }
}
