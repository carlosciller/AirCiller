import AppKit
import SwiftUI

/// Run only the isolated fixture. NSHostingMenu exercises the native checkmarks
/// and actions without posting events, opening a window, or reaching a device.
@main
@MainActor
struct TrackMenuUICheck {
    static func main() throws {
        guard Bundle.main.bundleIdentifier?.hasPrefix("local.airciller.TrackMenuCheck.") == true,
            CommandLine.arguments.contains("--skip-device-scan")
        else { fatalError("Isolated track menu check required") }
        guard #available(macOS 14.4, *) else { throw Failure.hostingUnavailable }
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        for (audio, mode) in [(true, AudioOutputMode.original), (false, .original), (true, .compatible)] {
            let draft = Draft(mode)
            let binding = Binding<String?>(
                get: { audio ? draft.settings.audioID : draft.settings.subtitleID },
                set: { id in
                    if audio {
                        draft.settings.selectAudio(id, original: draft.original)
                    } else {
                        draft.settings.selectSubtitle(id, original: draft.original)
                    }
                })
            let options = [
                InspectorTrackOption(id: "one", name: "Original", detail: "English · Theatrical Mix · Original"),
                InspectorTrackOption(id: "two", name: "Commentary", detail: "English · Theatrical Mix · Commentary"),
            ]
            let off = L10n.text(audio ? "Sin audio" : "Desactivados")
            let labels = [off] + options.map(\.detail)
            let ids: [String?] = [nil, "one", "two"]
            for (index, next) in [(1, 2), (2, 0), (0, 1)] {
                let menu = NSHostingMenu(
                    rootView: InspectorTrackMenu(
                        title: audio ? "Audio" : "Subtítulos", selection: binding, options: options, off: off))
                menu.update()
                guard let choices = menu.items.first?.submenu else { throw Failure.missingMenu }
                choices.update()
                let entries = choices.items.filter { !$0.isSeparatorItem }
                precondition(entries.map(\.title) == labels)
                precondition(entries.indices.filter { entries[$0].state == .on } == [index])
                let target = entries[next]
                precondition(target.isEnabled && target.action != nil && target.target != nil)
                choices.performActionForItem(at: choices.index(of: target))
                precondition(binding.wrappedValue == ids[next])
                precondition((audio ? draft.settings.subtitleID : draft.settings.audioID) == "one")
            }
            precondition(draft.settings == draft.original)
        }
        precondition(!app.isActive && !app.windows.contains(where: \.isVisible))
        print("Track menus: labels, checkmarks, alternate, Off and original for audio and subtitles: OK")
    }

    private final class Draft {
        let original: TrackSettings
        lazy var settings = original

        init(_ mode: AudioOutputMode) {
            original = TrackSettings(audioID: "one", subtitleID: "one", audioOutputMode: mode)
        }
    }

    private enum Failure: Error {
        case hostingUnavailable, missingMenu
    }
}
