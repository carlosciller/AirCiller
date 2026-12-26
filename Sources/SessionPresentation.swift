/// The visible phase of the session, without changing playback state. Pending
/// work takes precedence over the previous stream while tracks are replaced.
enum SessionPresentation: String, Equatable {
    case empty, unprepared, analyzing, waiting, preparing, ready, playing, paused, error

    init(
        hasFile: Bool, hasProbe: Bool, hasError: Bool,
        isAnalyzing: Bool, isWaiting: Bool, isPreparing: Bool,
        isStreaming: Bool, isPlaying: Bool
    ) {
        if isAnalyzing {
            self = .analyzing
        } else if isPreparing {
            self = .preparing
        } else if isWaiting {
            self = .waiting
        } else if isStreaming {
            self = isPlaying ? .playing : .paused
        } else if hasError {
            self = .error
        } else if !hasFile {
            self = .empty
        } else {
            self = hasProbe ? .ready : .unprepared
        }
    }

    var isBusy: Bool { self == .analyzing || self == .preparing || self == .waiting }

    var diagnosticName: String { self == .empty ? "idle" : rawValue }

    enum Control: Hashable { case primary, cancel, open, selection }

    /// Return to a control in the detail view, not toolbar Stop merely
    /// because the current stream can be stopped.
    func inspectorFocus(browsing: Bool, discoveryAction: Bool) -> Control {
        switch self {
        case .empty: return browsing ? .selection : .open
        case .waiting where discoveryAction: return .primary
        case .analyzing, .waiting, .preparing: return .cancel
        case .ready, .playing, .paused, .unprepared, .error: return .primary
        }
    }
}
