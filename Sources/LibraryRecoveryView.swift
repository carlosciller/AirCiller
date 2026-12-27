import SwiftUI

private typealias RecoveryState<Value> = SwiftUI.State<Value>

struct LibraryRecoveryView: View {
    var coordinator: StreamCoordinator
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Recuperación de biblioteca").font(.title2)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(coordinator.libraryRecoveryIssues) { issue in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(LibraryRecovery.collectionName(issue.collection)).font(.headline)
                            Text(LibraryRecovery.explanation(issue.problem))
                                .fixedSize(horizontal: false, vertical: true)
                            if issue.problem == .duplicateFiles {
                                DuplicateEntryPicker(files: issue.duplicates) { choices in
                                    coordinator.confirmLibraryRestore(issue, resolution: .keepEntries(choices))
                                }
                                .id(issue.expectedValue)
                                .disabled(!coordinator.canRestoreLibrary)
                            }
                            if let checkpoint = issue.checkpoint {
                                Text(
                                    L10n.format(
                                        "Copia del %@",
                                        checkpoint.savedAt.formatted(date: .abbreviated, time: .shortened))
                                )
                                .foregroundStyle(.secondary)
                                Button("Restaurar copia…") {
                                    coordinator.confirmLibraryRestore(issue, resolution: .checkpoint)
                                }
                                .disabled(!coordinator.canRestoreLibrary)
                            }
                            if issue.problem == .malformedData || issue.problem == .unrecognizedFormat {
                                Button(
                                    issue.collection == .seasons
                                        ? L10n.text("Reconstruir temporadas…") : L10n.text("Empezar esta lista vacía…")
                                ) {
                                    coordinator.confirmLibraryRestore(issue, resolution: .reset)
                                }
                                .disabled(!coordinator.canRestoreLibrary)
                            }
                        }
                        Divider()
                    }
                    if !coordinator.libraryRecoveryMessage.isEmpty {
                        Text(coordinator.libraryRecoveryMessage)
                    }
                    if !coordinator.canRestoreLibrary {
                        Text("Detén la reproducción o espera a que termine la operación antes de restaurar.")
                    }
                    Text(
                        "Las copias contienen listas y progreso, no películas. Se guarda una copia válida y hasta dos fallos por lista, con un máximo total de 36 MiB."
                    )
                    .font(.callout).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button("Mostrar copias en Finder") { coordinator.showLibraryRecoveryFiles() }
                if !coordinator.libraryRecoveryIssues.isEmpty {
                    Button("Reintentar") { coordinator.refreshLibraryRecovery() }
                        .disabled(!coordinator.canRestoreLibrary)
                }
                Spacer()
                Button("Cerrar") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 540, height: 420)
    }
}

private struct DuplicateEntryPicker: View {
    let files: [LibraryRecovery.Duplicate]
    let save: ([String: Int]) -> Void
    @RecoveryState private var choices: [String: Int] = [:]

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            ForEach(files) { file in
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: file.id)
                        .lineLimit(1).truncationMode(.middle)
                        .help(file.id)
                    Picker(file.id, selection: $choices[file.id]) {
                        Text("Elige la entrada que quieres conservar").tag(Int?.none)
                        ForEach(file.entries) { entry in
                            Text(L10n.format("Entrada %lld · %@", Int64(entry.id + 1), entry.detail))
                                .tag(Optional(entry.id))
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        Button("Guardar selección…") { save(choices) }
            .disabled(files.isEmpty || choices.count != files.count)
    }
}
