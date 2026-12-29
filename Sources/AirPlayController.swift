import Foundation
import OSLog
import Observation

struct AirPlayDevice: Identifiable, Codable, Hashable {
    let id: String
    let name: String
    let address: String
    let port: Int
    let model: String
    let osVersion: String
    let protocolVersion: String
    let pairing: String
    let requiresPassword: Bool

    var detail: String {
        // The discovery helper uses "Apple TV" when the model is unknown.
        [model == "Apple TV" ? "" : model, protocolVersion, osVersion]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")

    }
}

/// A receiver event, distinct from the interpolated UI clock and command ACKs.
/// Missing timing stays missing instead of borrowing an estimated position.
struct AirPlayReceiverObservation {
    let at: Date
    let position: Double?
    let duration: Double?
    let playing: Bool
}

#if AIRCILLER_CONTROLLER_TESTS
    extension AirPlayController {
        // Exercise the real event decoder, handler and teardown without launching a helper.
        func beginEventTestSession(position: Double, duration: Double) -> UUID {
            precondition(playbackProcess == nil)
            let sessionID = UUID()
            playbackSessionID = sessionID
            playbackProcess = Process()
            receivedTerminalEvent = false
            confirmedPlayback = false
            resetTimeline(position: position, duration: duration)
            return sessionID
        }

        func receiveEventTestOutput(_ data: Data, sessionID: UUID) {
            consumeOutput(data, sessionID: sessionID)
        }

        func beginSeekForEventTest(id: String, position: Double) {
            seekReconciliation.begin(id: id, position: position, now: ProcessInfo.processInfo.systemUptime)
        }

        func endEventTestSession(_ sessionID: UUID) {
            processTerminated(sessionID: sessionID, status: 0, stderr: Data())
        }

        @discardableResult
        func beginProcessTestSession(_ process: Process) throws -> UUID {
            precondition(playbackProcess == nil)
            let sessionID = UUID()
            playbackSessionID = sessionID
            playbackProcess = process
            receivedTerminalEvent = false
            confirmedPlayback = false
            process.terminationHandler = { [weak self] process in
                Task { @MainActor [weak self] in
                    self?.processTerminated(sessionID: sessionID, status: process.terminationStatus, stderr: Data())
                }
            }
            try process.run()
            return sessionID
        }

        func prepareReplacementTestSession() async throws {
            try await finishPreviousPlayback()
        }

        var isReplacementWaitingTest: Bool { playbackReplacementID != nil }

        func cancelProcessTestSession(_ sessionID: UUID) {
            cancelPlayback(sessionID: sessionID)
        }
    }
#endif

enum DirectAirPlayError: LocalizedError {
    case helperMissing
    case noDevice
    case destinationChanged
    case helperFailed(String)
    case authorizationRequired(String)
    case connectionTimedOut

    var errorDescription: String? {
        switch self {
        case .helperMissing:
            return L10n.text("Falta el motor AirPlay incluido en AirCiller. Vuelve a instalar la aplicación.")
        case .noDevice:
            return L10n.text("Elige un destino AirPlay antes de reproducir.")
        case .destinationChanged:
            return L10n.text("Ha cambiado el destino AirPlay")
        case .helperFailed(let message):
            return L10n.helperText(message)
        case .authorizationRequired(let message):
            return L10n.helperText(message)
        case .connectionTimedOut:
            return L10n.text("El receptor no confirmó el inicio a tiempo. Comprueba la conexión y vuelve a intentarlo.")
        }
    }
}

enum AirPlayPairingState: Equatable {
    case idle
    case starting
    case waitingForPIN
    case verifying
    case success
    case failed(String)
}

enum AirPlayAuthorizationState: Equatable {
    case unknown
    case checking
    case authorized
    case required
}

private struct AirPlayHelperEvent: Decodable {
    let event: String
    let devices: [AirPlayDevice]?
    let device: AirPlayDevice?
    let message: String?
    let technical: String?
    let reason: String?
    let source: String?
    let credentials: String?
    let deviceName: String?
    let protocolName: String?
    let duration: Double?
    let position: Double?
    let playing: Bool?
    let requestID: String?

    enum CodingKeys: String, CodingKey {
        case event, devices, device, message, technical, reason, source, credentials, deviceName, duration, position,
            playing, requestID
        case protocolName = "protocol"
    }
}

@Observable
@MainActor
final class AirPlayController {
    private(set) var devices: [AirPlayDevice] = []
    private(set) var selectedDeviceID: String?
    private(set) var isScanning = false
    private(set) var isConnected = false
    private(set) var status = "Buscando destinos AirPlay…"
    private(set) var scanError: String?
    var isPairingPresented = false
    private(set) var pairingState: AirPlayPairingState = .idle
    private(set) var authorizationState: AirPlayAuthorizationState = .unknown
    private(set) var isResettingAuthorization = false

    @ObservationIgnored var onPlaybackUpdate: ((Double, Double, Bool) -> Void)?
    @ObservationIgnored var onReceiverPlaybackUpdate: ((AirPlayReceiverObservation) -> Void)?
    @ObservationIgnored var onPlaybackWaiting: ((Bool) -> Void)?
    @ObservationIgnored var onPlaybackEnded: (() -> Void)?
    @ObservationIgnored var onDiscoverySettled: (() -> Void)?
    @ObservationIgnored var onPlaybackStopped: (() -> Void)?
    @ObservationIgnored var onPlaybackError: ((String) -> Void)?
    @ObservationIgnored var onAuthorizationRequired: ((String) -> Void)?
    @ObservationIgnored var onPairingSucceeded: ((Bool) -> Void)?
    @ObservationIgnored var onPairingCancelled: (() -> Void)?
    #if AIRCILLER_PLAYBACK_CHECKS
        // Raw helper events, before the interpolated UI clock. Never include credentials or messages.
        @ObservationIgnored var onPlaybackCheckEvent: ((String, String?, Double?, Double?, Bool?, String?) -> Void)?
    #endif

    var selectedDevice: AirPlayDevice? {
        devices.first(where: { $0.id == selectedDeviceID })
    }

    var destinationName: String { selectedDevice?.name ?? "AirPlay" }

    // Use the helper's classification for display only. A failed handshake
    // isn't proof of a wrong PIN, and never starts a pairing attempt here.
    func failureGuidance(for message: String, reason: String?, duringPlayback: Bool = false) -> String {
        switch reason {
        case "playbackRejected":
            return L10n.format(
                "%@ rechazó la reproducción. Comprueba las pistas o elige otro destino.", destinationName)
        case "timeout":
            return L10n.format(
                "%@ no respondió a tiempo. Comprueba la conexión y vuelve a intentarlo.", destinationName)
        case "connectionFailed":
            if duringPlayback { return controlLossMessage }
            return L10n.format("No se pudo conectar con %@. Comprueba que está en la misma red.", destinationName)
        default:
            if message.hasPrefix("El Apple TV aceptó el código, pero rechazó la credencial") {
                return L10n.format(
                    "%@ aceptó el código, pero no confirmó el acceso. No se guardó la nueva autorización.",
                    destinationName)
            }
            if message == "El Apple TV no confirmó el emparejamiento." {
                return L10n.format(
                    "%@ no confirmó el emparejamiento. Inténtalo de nuevo o elige otro destino.", destinationName)
            }
            if reason == "authorizationRequired" || message.localizedCaseInsensitiveContains("not authenticated")
                || message.hasPrefix("El Apple TV exige autenticación")
            {
                return L10n.format(
                    "No se pudo completar la autorización con %@. Comprueba que permite recibir AirPlay. Vuelve a intentarlo o cancela para elegir otro destino.",
                    destinationName)
            }
            return L10n.helperText(message)
        }
    }

    private var controlLossMessage: String {
        L10n.format("Se perdió el control de %@. Comprueba la conexión y vuelve a reproducir.", destinationName)
    }

    // No Keychain access or pairing from remote discovery. Devices with cached
    // credentials have already passed the app's existing credential boundary.
    var remotelyConfiguredDevices: [AirPlayDevice] {
        devices.filter { !$0.requiresPassword && ($0.pairing != "Mandatory" || credentialCache[$0.id] != nil) }
    }

    func selectConfiguredDeviceForRemote(_ id: String) -> Bool {
        guard playbackProcess == nil, remotelyConfiguredDevices.contains(where: { $0.id == id }) else { return false }
        updateSelection(id)
        authorizationState = .authorized
        validatedAuthorizationDeviceID = nil
        return true
    }

    var isSessionActive: Bool { playbackProcess != nil }
    #if AIRCILLER_PLAYBACK_CHECKS
        var playbackCheckLocalOnly = false
        private(set) var playbackCheckBlockedStarts = 0
    #endif

    var requiresPairing: Bool {
        guard let selectedDevice, selectedDevice.pairing == "Mandatory" else { return false }
        return authorizationState == .required
    }

    var needsAuthorizationLookup: Bool {
        selectedDevice?.pairing == "Mandatory" && (authorizationState == .unknown || authorizationState == .checking)
    }

    var needsAuthorizationValidation: Bool {
        guard let selectedDevice, selectedDevice.pairing == "Mandatory" else { return false }
        return authorizationState == .authorized && validatedAuthorizationDeviceID != selectedDevice.id
    }

    private let logger = Logger(subsystem: "local.carlosciller.AirCiller", category: "AirPlay")
    @ObservationIgnored private var playbackProcess: Process?
    @ObservationIgnored private var playbackSessionID: UUID?
    @ObservationIgnored private var playbackDeviceID: String?
    @ObservationIgnored private var playbackDeviceName: String?
    @ObservationIgnored private var inputPipe: Pipe?
    @ObservationIgnored private var outputPipe: Pipe?
    @ObservationIgnored private var errorPipe: Pipe?
    @ObservationIgnored private var outputBuffer = Data()
    @ObservationIgnored private var pendingStart: CheckedContinuation<Void, Error>?
    @ObservationIgnored private var startTimeoutTask: Task<Void, Never>?
    @ObservationIgnored private var stopping = false
    @ObservationIgnored private var playbackReplacementID: UUID?
    @ObservationIgnored private var receivedTerminalEvent = false
    @ObservationIgnored private var confirmedPlayback = false
    @ObservationIgnored private var timelineTask: Task<Void, Never>?
    @ObservationIgnored private var timelinePosition = 0.0
    @ObservationIgnored private var timelineDuration = 0.0
    @ObservationIgnored private var timelineIsPlaying = false
    @ObservationIgnored private var timelineReferenceUptime = ProcessInfo.processInfo.systemUptime
    @ObservationIgnored private var seekReconciliation = AirPlaySeekReconciliation()
    @ObservationIgnored private lazy var seekCommands = AirPlaySeekCoalescer { [weak self] request in
        self?.send(["command": "seek", "position": request.position, "requestID": request.id]) ?? false
    }
    @ObservationIgnored private var pairingProcess: Process?
    @ObservationIgnored private var pairingSessionID: UUID?
    @ObservationIgnored private var pairingDeviceID: String?
    @ObservationIgnored private var pairingDeviceName: String?
    @ObservationIgnored private var pairingIntent = AirPlayPairingIntent()
    @ObservationIgnored private var pairingInputPipe: Pipe?
    @ObservationIgnored private var pairingOutputPipe: Pipe?
    @ObservationIgnored private var pairingErrorPipe: Pipe?
    @ObservationIgnored private var pairingOutputBuffer = Data()
    @ObservationIgnored private var pairingWasCancelled = false
    @ObservationIgnored private var successfulPairingSessionID: UUID?
    @ObservationIgnored private var pairingLifecycle = AirPlayPairingLifecycle()
    @ObservationIgnored private let credentialStore: AirPlayCredentialStore
    @ObservationIgnored private var credentialCache: [String: String] = [:]
    @ObservationIgnored private var validatedAuthorizationDeviceID: String?
    @ObservationIgnored private var lookupGeneration: UInt = 0

    init(credentialStore: AirPlayCredentialStore = AirPlayCredentialStore()) {
        self.credentialStore = credentialStore
    }

    func refreshDevices() async {
        guard !isScanning, playbackProcess == nil else { return }
        isScanning = true
        scanError = nil
        status = "Buscando destinos AirPlay…"
        defer {
            isScanning = false
            onDiscoverySettled?()
        }

        do {
            let locations = try Self.helperLocations()
            let result = try await Self.runHelper(
                script: locations.script,
                vendor: locations.vendor,
                python: locations.python,
                arguments: ["scan", "--timeout", "5"]
            )
            guard result.status == 0 else {
                throw DirectAirPlayError.helperFailed(Self.readableFailure(from: result))
            }
            guard let event = Self.decodeLastEvent(result.output), event.event == "devices" else {
                throw DirectAirPlayError.helperFailed("El motor AirPlay devolvió una respuesta de búsqueda no válida.")
            }
            updateDiscoveredDevices(event.devices ?? [])
        } catch {
            let message = error.localizedDescription
            scanError = message
            status = "No se pudieron buscar destinos AirPlay"
            logger.error("Búsqueda AirPlay fallida: \(message, privacy: .private)")
            return
        }

        if await refreshSelectedDevice() {
            status =
                devices.isEmpty
                ? "No se encontraron destinos AirPlay"
                : (devices.count == 1
                    ? L10n.text("1 receptor disponible")
                    : L10n.format("%lld receptores disponibles", Int64(devices.count)))
        }
    }

    private func updateDiscoveredDevices(_ found: [AirPlayDevice]) {
        devices = found
        if !found.contains(where: { $0.id == selectedDeviceID }) {
            updateSelection(found.count == 1 ? found[0].id : nil)
        }
    }

    private func updateSelection(_ id: String?) {
        guard selectedDeviceID != id else { return }
        selectedDeviceID = id
        authorizationState = .unknown
        validatedAuthorizationDeviceID = nil
        // A scan can replace the receiver while the user is entering a code,
        // while storage is pending or during the success confirmation.
        if isPairingPresented || successfulPairingSessionID != nil { cancelPairing() }
    }

    #if AIRCILLER_UI_CHECKS
        /// Capture a short, synchronous command sequence without starting a helper.
        func captureCommandsForChecks(_ send: () -> Void) throws -> Data {
            precondition(CommandLine.arguments.contains("--skip-device-scan"))
            precondition(playbackProcess == nil && inputPipe == nil)
            let pipe = Pipe()
            inputPipe = pipe
            defer { inputPipe = nil }
            send()
            try pipe.fileHandleForWriting.close()
            return try pipe.fileHandleForReading.readToEnd() ?? Data()
        }

        func simulateDiscovery(_ found: [AirPlayDevice]?) {
            precondition(CommandLine.arguments.contains("--skip-device-scan"))
            isScanning = found == nil
            if let found {
                updateDiscoveredDevices(found)
                onDiscoverySettled?()
            }
        }
    #endif

    func selectDevice(_ deviceID: String) async {
        guard playbackProcess == nil, selectedDeviceID != deviceID else { return }
        updateSelection(deviceID)
        scanError = nil
        _ = await refreshSelectedDevice()
        if selectedDeviceID == deviceID { onDiscoverySettled?() }
    }

    func retryAuthorizationLookup(for deviceID: String) async {
        guard selectedDeviceID == deviceID, authorizationState == .unknown, needsAuthorizationLookup,
            !isScanning, !isSessionActive, !isPairingPresented, !isResettingAuthorization
        else { return }
        scanError = nil
        _ = await refreshSelectedDevice()
    }

    private func refreshSelectedDevice() async -> Bool {
        let deviceID = selectedDeviceID
        let generation = lookupGeneration
        do {
            try await refreshAuthorization()
            return selectedDeviceID == deviceID
        } catch {
            guard generation == lookupGeneration, selectedDeviceID == deviceID, !Task.isCancelled else { return false }
            scanError = error.localizedDescription
            status = "No se pudo comprobar la autorización"
            return false
        }
    }

    private func checkDestination(_ deviceID: String) throws {
        try Task.checkCancellation()
        guard selectedDeviceID == deviceID else { throw DirectAirPlayError.destinationChanged }
    }

    func cancelAuthorizationLookup() {
        guard authorizationState == .checking else { return }
        // A system credential read may still complete. Stop waiting now and
        // keep its response out of a subsequent lookup for the same device.
        lookupGeneration &+= 1
        authorizationState = .unknown
    }

    func refreshAuthorization() async throws {
        guard let device = selectedDevice else {
            authorizationState = .unknown
            return
        }
        guard device.pairing == "Mandatory" else {
            authorizationState = .authorized
            return
        }
        if credentialCache[device.id] != nil {
            authorizationState = .authorized
            return
        }

        authorizationState = .checking
        let deviceID = device.id
        let generation = lookupGeneration
        defer {
            if generation == lookupGeneration, selectedDeviceID == deviceID, authorizationState == .checking {
                authorizationState = .unknown
            }
        }
        let credential = try await credentialStore.credential(for: deviceID)
        try checkDestination(deviceID)
        guard generation == lookupGeneration else { throw CancellationError() }
        if let credential, !credential.isEmpty {
            credentialCache[deviceID] = credential
            authorizationState = .authorized
        } else {
            authorizationState = .required
        }
    }

    func resetAuthorization(for deviceID: String) async throws {
        guard selectedDevice?.id == deviceID else {
            throw DirectAirPlayError.helperFailed(L10n.text("El receptor ha cambiado. Vuelve a confirmar la acción."))
        }
        guard playbackProcess == nil, pairingSessionID == nil, !isPairingPresented, !isScanning,
            !isResettingAuthorization, authorizationState != .checking
        else {
            throw DirectAirPlayError.helperFailed(
                L10n.text("Detén la reproducción antes de restablecer la autorización.")
            )
        }

        isResettingAuthorization = true
        defer { isResettingAuthorization = false }
        try await credentialStore.removeCredential(for: deviceID)

        credentialCache.removeValue(forKey: deviceID)
        if validatedAuthorizationDeviceID == deviceID { validatedAuthorizationDeviceID = nil }
        // The user can select another destination while the store is busy.
        guard let device = selectedDevice, device.id == deviceID else { return }
        authorizationState = device.pairing == "Mandatory" ? .required : .authorized
        status = L10n.text("Autorización restablecida")
    }

    func validateAuthorization() async throws {
        try Task.checkCancellation()
        guard let selectedDevice else { throw DirectAirPlayError.noDevice }
        guard selectedDevice.pairing == "Mandatory" else {
            authorizationState = .authorized
            validatedAuthorizationDeviceID = selectedDevice.id
            return
        }
        if validatedAuthorizationDeviceID == selectedDevice.id,
            authorizationState == .authorized
        {
            return
        }

        let deviceID = selectedDevice.id
        let credential: String
        if let cached = credentialCache[deviceID], !cached.isEmpty {
            credential = cached
        } else {
            let stored = try await credentialStore.credential(for: deviceID)
            try checkDestination(deviceID)
            guard let stored, !stored.isEmpty else {
                authorizationState = .required
                throw DirectAirPlayError.authorizationRequired(
                    L10n.format("Autoriza AirCiller en %@ antes de reproducir.", selectedDevice.name)
                )
            }
            credentialCache[deviceID] = stored
            credential = stored
        }

        authorizationState = .checking
        let generation = lookupGeneration
        defer {
            // A cancelled or failed helper must not leave the picker stuck at
            // Checking. The next Play still validates the cached credential.
            if generation == lookupGeneration, selectedDeviceID == deviceID, authorizationState == .checking {
                authorizationState = .authorized
            }
        }
        var input = try JSONSerialization.data(withJSONObject: ["credentials": credential])
        input.append(0x0A)
        let address = selectedDevice.address
        let locations = try Self.helperLocations()
        let result = try await Self.runHelper(
            script: locations.script,
            vendor: locations.vendor,
            python: locations.python,
            arguments: ["authorize", "--address", address, "--timeout", "5"],
            standardInput: input
        )
        try checkDestination(deviceID)
        guard generation == lookupGeneration else { throw CancellationError() }

        if result.status == 0,
            let event = Self.decodeLastEvent(result.output),
            event.event == "authorized"
        {
            authorizationState = .authorized
            validatedAuthorizationDeviceID = deviceID
            status = L10n.format("%@ autorizado", selectedDevice.name)
            return
        }

        let event = Self.decodeLastEvent(result.output)
        let message = event?.message ?? Self.readableFailure(from: result)
        if event?.reason == "authorizationRequired" {
            markAuthorizationRequired(for: deviceID)
            throw DirectAirPlayError.authorizationRequired(message)
        }
        authorizationState = .authorized
        throw DirectAirPlayError.helperFailed(failureGuidance(for: message, reason: event?.reason))
    }

    func startPlayback(
        on destinationID: String?,
        url: URL,
        position: Double,
        duration: Double = 0,
        title: String? = nil
    ) async throws {
        try Task.checkCancellation()
        #if AIRCILLER_PLAYBACK_CHECKS
            if playbackCheckLocalOnly {
                playbackCheckBlockedStarts += 1
                throw DirectAirPlayError.noDevice
            }
        #endif
        guard let destinationID else { throw DirectAirPlayError.noDevice }
        try checkDestination(destinationID)
        guard let selectedDevice else { throw DirectAirPlayError.noDevice }
        let credential: String?
        if selectedDevice.pairing == "Mandatory" {
            if let cached = credentialCache[selectedDevice.id] {
                credential = cached
            } else {
                let deviceID = selectedDevice.id
                credential = try await credentialStore.credential(for: deviceID)
                try checkDestination(deviceID)
                guard let credential, !credential.isEmpty else {
                    authorizationState = .required
                    throw DirectAirPlayError.authorizationRequired(
                        L10n.format("Autoriza AirCiller en %@ antes de reproducir.", selectedDevice.name)
                    )
                }
                credentialCache[deviceID] = credential
                authorizationState = .authorized
            }
        } else {
            credential = nil
        }
        try Task.checkCancellation()
        try await finishPreviousPlayback()
        try checkDestination(selectedDevice.id)
        resetTimeline(position: position, duration: duration)
        playbackDeviceID = selectedDevice.id
        playbackDeviceName = selectedDevice.name

        let sessionID = UUID()
        let locations = try Self.helperLocations()
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        let errors = Pipe()
        let errorCollector = ProcessDataBuffer(maximumBytes: 1_048_576)
        let errorDrain = DispatchGroup()
        errorDrain.enter()
        DispatchQueue.global(qos: .utility).async {
            errorCollector.append(errors.fileHandleForReading.readDataToEndOfFile())
            errorDrain.leave()
        }
        process.executableURL = locations.python
        let displayTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let arguments = [
            locations.script.path,
            "play",
            "--address", selectedDevice.address,
            "--url", url.absoluteString,
            "--position", String(format: "%.3f", position),
            "--duration", String(format: "%.3f", max(0, duration)),
            "--title",
            displayTitle?.isEmpty == false
                ? displayTitle!
                : url.deletingPathExtension().lastPathComponent,
            "--artwork", locations.artwork.path,
            "--timeout", "5",
        ]
        process.arguments = arguments
        process.environment = Self.helperEnvironment(vendor: locations.vendor)
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors

        playbackProcess = process
        playbackSessionID = sessionID
        inputPipe = input
        outputPipe = output
        errorPipe = errors
        outputBuffer.removeAll(keepingCapacity: true)
        stopping = false
        receivedTerminalEvent = false
        confirmedPlayback = false
        isConnected = false
        status = L10n.format("Conectando con %@…", selectedDevice.name)

        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            Task { @MainActor [weak self] in
                self?.consumeOutput(data, sessionID: sessionID)
            }
        }
        process.terminationHandler = { [weak self] process in
            errorDrain.wait()
            let stderr = errorCollector.snapshot
            Task { @MainActor [weak self] in
                self?.processTerminated(
                    sessionID: sessionID,
                    status: process.terminationStatus,
                    stderr: stderr
                )
            }
        }

        do {
            try process.run()
            try? input.fileHandleForReading.close()
            try? output.fileHandleForWriting.close()
            try? errors.fileHandleForWriting.close()
            send(["credentials": credential ?? ""])
        } catch {
            try? output.fileHandleForWriting.close()
            try? errors.fileHandleForWriting.close()
            clearProcess(sessionID: sessionID)
            throw DirectAirPlayError.helperFailed(
                L10n.format("No se pudo abrir el motor AirPlay: %@", error.localizedDescription))
        }

        logger.info(
            "Control directo hacia \(selectedDevice.name, privacy: .private) (\(selectedDevice.address, privacy: .private))"
        )

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pendingStart = continuation
                startTimeoutTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(35))
                    guard !Task.isCancelled else { return }
                    await MainActor.run { [weak self] in
                        guard let self,
                            self.playbackSessionID == sessionID,
                            self.pendingStart != nil
                        else { return }
                        self.failPendingStart(DirectAirPlayError.connectionTimedOut)
                        self.stop(silently: true)
                    }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancelPlayback(sessionID: sessionID)
            }
        }
    }

    private func cancelPlayback(sessionID: UUID) {
        // A replacement already requested this helper's Stop. Its predecessor's
        // deferred cancellation must not invalidate the replacement's exit wait.
        guard playbackSessionID == sessionID, playbackReplacementID == nil else { return }
        stop(silently: true)
    }

    func beginPairing(resumePlayback: Bool = false) {
        #if AIRCILLER_PLAYBACK_CHECKS
            pairingState = .failed("Pairing is disabled in playback checks. Authorize the daily app separately.")
            isPairingPresented = true
            return
        #else
            guard let selectedDevice else {
                pairingState = .failed(DirectAirPlayError.noDevice.localizedDescription)
                isPairingPresented = true
                return
            }
            isPairingPresented = true
            pairingState = .starting
            guard
                pairingLifecycle.requestStart(
                    resumePlayback: resumePlayback,
                    processIsActive: pairingProcess != nil
                )
            else {
                cancelRunningPairingForRestart()
                return
            }
            pairingDeviceID = selectedDevice.id
            pairingDeviceName = selectedDevice.name
            pairingIntent.begin(resumePlayback: resumePlayback)
            pairingWasCancelled = false
            successfulPairingSessionID = nil
            pairingOutputBuffer.removeAll(keepingCapacity: true)

            do {
                let sessionID = UUID()
                let locations = try Self.helperLocations()
                let process = Process()
                let input = Pipe()
                let output = Pipe()
                let errors = Pipe()
                let errorCollector = ProcessDataBuffer(maximumBytes: 1_048_576)
                let errorDrain = DispatchGroup()
                errorDrain.enter()
                DispatchQueue.global(qos: .utility).async {
                    errorCollector.append(errors.fileHandleForReading.readDataToEndOfFile())
                    errorDrain.leave()
                }
                process.executableURL = locations.python
                process.arguments = [
                    locations.script.path,
                    "pair",
                    "--address", selectedDevice.address,
                    "--timeout", "5",
                ]
                process.environment = Self.helperEnvironment(vendor: locations.vendor)
                process.standardInput = input
                process.standardOutput = output
                process.standardError = errors
                pairingProcess = process
                pairingSessionID = sessionID
                pairingInputPipe = input
                pairingOutputPipe = output
                pairingErrorPipe = errors

                output.fileHandleForReading.readabilityHandler = { [weak self] handle in
                    let data = handle.availableData
                    guard !data.isEmpty else {
                        handle.readabilityHandler = nil
                        return
                    }
                    Task { @MainActor [weak self] in
                        self?.consumePairingOutput(data, sessionID: sessionID)
                    }
                }
                process.terminationHandler = { [weak self] process in
                    errorDrain.wait()
                    let stderr = errorCollector.snapshot
                    Task { @MainActor [weak self] in
                        self?.pairingTerminated(
                            sessionID: sessionID,
                            status: process.terminationStatus,
                            stderr: stderr
                        )
                    }
                }
                try process.run()
                try? input.fileHandleForReading.close()
                try? output.fileHandleForWriting.close()
                try? errors.fileHandleForWriting.close()
                status = L10n.format("Iniciando emparejamiento con %@…", selectedDevice.name)
            } catch {
                try? pairingOutputPipe?.fileHandleForWriting.close()
                try? pairingErrorPipe?.fileHandleForWriting.close()
                if let sessionID = pairingSessionID {
                    clearPairingProcess(sessionID: sessionID)
                }
                pairingState = .failed(error.localizedDescription)
            }
        #endif
    }

    func submitPairingPIN(_ pin: String) {
        let digits = pin.filter(\.isNumber)
        guard digits.count == 4,
            let handle = pairingInputPipe?.fileHandleForWriting
        else {
            pairingState = .failed(L10n.text("El código debe tener cuatro cifras."))
            return
        }
        pairingState = .verifying
        guard var data = try? JSONSerialization.data(withJSONObject: ["pin": digits]) else { return }
        data.append(0x0A)
        do {
            try HelperCommandWriter.write(data, to: handle)
        } catch {
            pairingState = .failed(L10n.text("No se pudo enviar el código al motor AirPlay."))
        }
    }

    func retryPairing() {
        beginPairing(resumePlayback: pairingIntent.shouldResumePlayback)
    }

    func cancelPairing() {
        pairingLifecycle.cancel()
        pairingWasCancelled = true
        successfulPairingSessionID = nil
        pairingIntent.cancel()
        try? pairingInputPipe?.fileHandleForWriting.close()
        if let process = pairingProcess {
            CancellableProcess(process).terminate()
        }
        pairingState = .idle
        isPairingPresented = false
        onPairingCancelled?()
    }

    private func cancelRunningPairingForRestart() {
        pairingWasCancelled = true
        successfulPairingSessionID = nil
        pairingIntent.cancel()
        try? pairingInputPipe?.fileHandleForWriting.close()
        if let process = pairingProcess {
            CancellableProcess(process).terminate()
        }
    }

    @discardableResult
    func pause() -> Bool {
        seekCommands.flush() && send(["command": "pause"])
    }

    @discardableResult
    func resume() -> Bool {
        seekCommands.flush() && send(["command": "resume"])
    }

    @discardableResult
    func seek(to position: Double) -> Bool {
        guard position.isFinite, inputPipe != nil, !stopping else { return false }
        let target = min(max(0, position), timelineDuration > 0 ? timelineDuration : max(0, position))
        let requestID = UUID().uuidString
        seekReconciliation.begin(id: requestID, position: target, now: ProcessInfo.processInfo.systemUptime)
        seekCommands.enqueue(id: requestID, position: target)
        timelinePosition = target
        timelineReferenceUptime = ProcessInfo.processInfo.systemUptime
        publishTimeline()
        return true
    }

    private func finishPreviousPlayback() async throws {
        stop(silently: true)
        let requestID = UUID()
        playbackReplacementID = requestID
        defer {
            if playbackReplacementID == requestID { playbackReplacementID = nil }
        }
        let previousProcess = playbackProcess
        let previousSessionID = playbackSessionID
        // Stop is asynchronous: do not overlap the retired helper's queue removal
        // and connection teardown with the replacement session's SETUP/RECORD.
        // The existing Stop deadline still terminates an unresponsive helper.
        while previousProcess?.isRunning == true {
            try await Task.sleep(for: .milliseconds(20))
            guard playbackReplacementID == requestID else { throw CancellationError() }
        }
        try Task.checkCancellation()
        guard playbackReplacementID == requestID else { throw CancellationError() }
        if let previousSessionID { clearProcess(sessionID: previousSessionID) }
    }

    func stop(silently: Bool = false) {
        playbackReplacementID = nil
        stopTimeline()
        failPendingStart(CancellationError())
        guard let process = playbackProcess else {
            isConnected = false
            playbackDeviceID = nil
            playbackDeviceName = nil
            return
        }
        guard !stopping else { return }
        let shouldSendStop = !receivedTerminalEvent && process.isRunning
        stopping = true
        if shouldSendStop {
            send(["command": "stop"])
            if !silently { status = "Deteniendo AirPlay…" }
        }
        Task { [weak process] in
            try? await Task.sleep(for: .seconds(2))
            guard let process, process.isRunning else { return }
            CancellableProcess(process).terminate()
        }
    }

    @discardableResult
    private func send(_ command: [String: Any]) -> Bool {
        guard let handle = inputPipe?.fileHandleForWriting,
            JSONSerialization.isValidJSONObject(command),
            var data = try? JSONSerialization.data(withJSONObject: command)
        else {
            if !stopping {
                onPlaybackError?(controlLossMessage)
            }
            return false
        }
        data.append(0x0A)
        do {
            try HelperCommandWriter.write(data, to: handle)
            return true
        } catch {
            if stopping { return false }
            let message = controlLossMessage
            logger.error("AirPlay control: \(error.localizedDescription, privacy: .private)")
            onPlaybackError?(message)
            return false
        }
    }

    private func consumeOutput(_ data: Data, sessionID: UUID) {
        guard playbackSessionID == sessionID else { return }
        outputBuffer.append(data)
        while playbackSessionID == sessionID, let newline = outputBuffer.firstIndex(of: 0x0A) {
            let line = outputBuffer[..<newline]
            outputBuffer.removeSubrange(...newline)
            guard !line.isEmpty,
                let event = try? JSONDecoder().decode(AirPlayHelperEvent.self, from: Data(line))
            else {
                continue
            }
            handle(event)
        }
    }

    private func consumePairingOutput(_ data: Data, sessionID: UUID) {
        guard pairingSessionID == sessionID, !pairingWasCancelled else { return }
        pairingOutputBuffer.append(data)
        while let newline = pairingOutputBuffer.firstIndex(of: 0x0A) {
            let line = pairingOutputBuffer[..<newline]
            pairingOutputBuffer.removeSubrange(...newline)
            guard !line.isEmpty,
                let event = try? JSONDecoder().decode(AirPlayHelperEvent.self, from: Data(line))
            else {
                continue
            }
            switch event.event {
            case "pairingStarted":
                pairingState = .starting
            case "pinRequired":
                pairingState = .waitingForPIN
                status = L10n.format(
                    "Introduce en AirCiller el código mostrado en %@",
                    event.deviceName ?? destinationName)
            case "paired":
                guard let deviceID = pairingDeviceID,
                    let credentials = event.credentials,
                    !credentials.isEmpty
                else {
                    pairingState = .failed(L10n.format("%@ no devolvió una credencial válida.", destinationName))
                    continue
                }
                let deviceName = pairingDeviceName ?? event.deviceName ?? destinationName
                // Mark the verified result before the helper exits. Keychain
                // storage is serialized asynchronously and may finish just
                // after the process closes its output channel.
                successfulPairingSessionID = sessionID
                Task { [weak self] in
                    guard let self, self.successfulPairingSessionID == sessionID else { return }
                    do {
                        try await self.credentialStore.storeCredential(credentials, for: deviceID)
                        guard self.successfulPairingSessionID == sessionID,
                            !self.pairingWasCancelled
                        else { return }
                        self.credentialCache[deviceID] = credentials
                        self.authorizationState = .authorized
                        // The helper emits `paired` only after verifying this exact
                        // credential on a fresh AirPlay connection.
                        self.validatedAuthorizationDeviceID = deviceID
                        self.pairingState = .success
                        self.status = L10n.format("%@ emparejado", deviceName)
                        try? await Task.sleep(for: .milliseconds(650))
                        guard self.successfulPairingSessionID == sessionID,
                            self.pairingState == .success
                        else { return }
                        self.successfulPairingSessionID = nil
                        self.isPairingPresented = false
                        // Retrying a failed save must retain the original Play,
                        // but a manual authorization must never start a movie.
                        let shouldResumePlayback = self.pairingIntent.consumeSuccess()
                        self.onPairingSucceeded?(shouldResumePlayback)
                    } catch {
                        guard self.successfulPairingSessionID == sessionID else { return }
                        self.successfulPairingSessionID = nil
                        self.pairingState = .failed(
                            L10n.format(
                                "El emparejamiento funcionó, pero no se pudo guardar en el Llavero: %@",
                                error.localizedDescription))
                    }
                }
            case "error":
                pairingState = .failed(
                    failureGuidance(for: event.message ?? "No se pudo emparejar el receptor.", reason: event.reason))
            default:
                break
            }
        }
    }

    private func handle(_ event: AirPlayHelperEvent) {
        // Replies already in flight after Stop cannot resume the timeline or
        // advance the playlist. Only the shutdown acknowledgement is relevant.
        guard !receivedTerminalEvent,
            !stopping || event.event == "stopped" || event.event == "error"
        else { return }
        #if AIRCILLER_PLAYBACK_CHECKS
            onPlaybackCheckEvent?(
                event.event, event.source, event.position, event.duration, event.playing, event.requestID
            )
        #endif
        switch event.event {
        case "connecting":
            let name = event.device?.name ?? playbackDeviceName ?? destinationName
            status = L10n.format("Autenticando con %@…", name)
        case "accepted":
            validatedAuthorizationDeviceID = playbackDeviceID
            authorizationState = .authorized
            status = L10n.format("Orden aceptada · %@", event.protocolName ?? "AirPlay")
        case "phase":
            if let message = event.message {
                if !confirmedPlayback {
                    status = L10n.format("Conectando con %@…", playbackDeviceName ?? destinationName)
                }
                logger.info("AirPlay 2: \(message, privacy: .private)")
            }
        case "waiting":
            status = L10n.format("%@ está preparando la reproducción…", playbackDeviceName ?? destinationName)
            onPlaybackWaiting?(confirmedPlayback)
        case "playing":
            confirmedPlayback = true
            isConnected = true
            status = L10n.format("Reproduciendo en %@", playbackDeviceName ?? destinationName)
            logger.info(
                "Reproducción confirmada position=\(event.position ?? -1, privacy: .public) duration=\(event.duration ?? -1, privacy: .public)"
            )
            applyTimelineEvent(event, playing: true)
            finishPendingStart()
        case "status":
            applyTimelineEvent(event, playing: event.playing ?? true)
        case "paused":
            status = L10n.format("En pausa en %@", playbackDeviceName ?? destinationName)
            if event.source == "command" {
                logger.info("Orden de pausa aceptada por el Apple TV")
            } else {
                logger.info("Pausa comunicada por el Apple TV")
            }
            applyTimelineEvent(event, playing: false)
        case "resumed":
            status = L10n.format("Reproduciendo en %@", playbackDeviceName ?? destinationName)
            if event.source == "command" {
                logger.info("Orden de reanudación aceptada por el Apple TV")
            } else {
                logger.info("Reanudación comunicada por el Apple TV")
            }
            applyTimelineEvent(event, playing: true)
        case "seeked":
            if let position = event.position,
                seekReconciliation.acknowledge(
                    id: event.requestID, position: position, now: ProcessInfo.processInfo.systemUptime
                )
            {
                timelinePosition = min(max(0, position), timelineDuration > 0 ? timelineDuration : position)
                timelineReferenceUptime = ProcessInfo.processInfo.systemUptime
                publishTimeline()
                logger.info("Salto aceptado por el Apple TV position=\(position, privacy: .public)")
            }
        case "ended":
            receivedTerminalEvent = true
            isConnected = false
            status = "Reproducción terminada"
            logger.info("Final natural confirmado por el Apple TV")
            if timelineDuration > 0 { timelinePosition = timelineDuration }
            stopTimeline()
            onPlaybackEnded?()
        case "stopped":
            let wasStoppedLocally = stopping
            receivedTerminalEvent = true
            isConnected = false
            status = "AirPlay detenido"
            logger.info("Parada confirmada por el Apple TV")
            stopTimeline()
            if !wasStoppedLocally {
                publishTimeline()
                onPlaybackStopped?()
            }
        case "warning":
            if let message = event.message { logger.warning("\(message, privacy: .private)") }
        case "error":
            let wasStopping = stopping
            receivedTerminalEvent = true
            isConnected = false
            stopTimeline()
            guard !wasStopping else { return }
            let raw = event.message ?? "El receptor no indicó el motivo. Vuelve a intentarlo o elige otro destino."
            let message = failureGuidance(for: raw, reason: event.reason, duringPlayback: confirmedPlayback)
            logger.error("AirPlay: \(raw, privacy: .private) \(event.technical ?? "", privacy: .private)")
            let error: DirectAirPlayError =
                event.reason == "authorizationRequired"
                ? .authorizationRequired(message)
                : .helperFailed(message)
            if event.reason == "authorizationRequired", let deviceID = playbackDeviceID {
                markAuthorizationRequired(for: deviceID)
            }
            if pendingStart != nil {
                failPendingStart(error)
            } else if event.reason == "authorizationRequired" {
                onAuthorizationRequired?(message)
            } else {
                onPlaybackError?(message)
            }
        default:
            break
        }
    }

    private func processTerminated(sessionID: UUID, status terminationStatus: Int32, stderr: Data) {
        guard playbackSessionID == sessionID else { return }
        let wasStopping = stopping
        let hadTerminalEvent = receivedTerminalEvent
        let hadConfirmedPlayback = confirmedPlayback
        stopTimeline()
        clearProcess(sessionID: sessionID)

        if pendingStart != nil {
            let raw = String(data: stderr, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let message =
                raw?.isEmpty == false
                ? L10n.format("El motor AirPlay se cerró antes de reproducir: %@", raw!)
                : L10n.format("AirPlay se cerró antes de que %@ confirmase la reproducción.", destinationName)
            failPendingStart(DirectAirPlayError.helperFailed(message))
        } else if !wasStopping, !hadTerminalEvent, hadConfirmedPlayback {
            logger.error("AirPlay exited during playback: \(terminationStatus, privacy: .public)")
            onPlaybackError?(controlLossMessage)
        }
    }

    private func pairingTerminated(sessionID: UUID, status terminationStatus: Int32, stderr: Data) {
        guard pairingSessionID == sessionID else { return }
        let wasCancelled = pairingWasCancelled
        let isFinishingVerifiedPairing = successfulPairingSessionID == sessionID
        let currentState = pairingState
        clearPairingProcess(sessionID: sessionID)
        if let resumePlayback = pairingLifecycle.processDidTerminate() {
            beginPairing(resumePlayback: resumePlayback)
            return
        }
        guard !wasCancelled, !isFinishingVerifiedPairing else { return }
        switch currentState {
        case .success, .failed:
            return
        default:
            let raw = String(data: stderr, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            pairingState = .failed(
                raw?.isEmpty == false
                    ? failureGuidance(for: L10n.format("El emparejamiento se cerró: %@", raw!), reason: nil)
                    : L10n.format(
                        "El emparejamiento se cerró antes de ser confirmado (código %lld).",
                        Int64(terminationStatus))
            )
        }
    }

    private func finishPendingStart() {
        startTimeoutTask?.cancel()
        startTimeoutTask = nil
        let continuation = pendingStart
        pendingStart = nil
        continuation?.resume()
    }

    private func failPendingStart(_ error: Error) {
        startTimeoutTask?.cancel()
        startTimeoutTask = nil
        let continuation = pendingStart
        pendingStart = nil
        continuation?.resume(throwing: error)
    }

    private func clearProcess(sessionID: UUID) {
        guard playbackSessionID == sessionID else { return }
        outputPipe?.fileHandleForReading.readabilityHandler = nil
        errorPipe?.fileHandleForReading.readabilityHandler = nil
        playbackProcess = nil
        playbackSessionID = nil
        playbackDeviceID = nil
        playbackDeviceName = nil
        inputPipe = nil
        outputPipe = nil
        errorPipe = nil
        isConnected = false
        stopping = false
    }

    private func resetTimeline(position: Double, duration: Double) {
        seekReconciliation.reset()
        stopTimelineClock()
        timelinePosition = max(0, position)
        timelineDuration = max(0, duration)
        timelineIsPlaying = false
        timelineReferenceUptime = ProcessInfo.processInfo.systemUptime
    }

    private func applyTimelineEvent(_ event: AirPlayHelperEvent, playing: Bool) {
        updateTimelineClock()
        if let duration = event.duration, duration.isFinite, duration > 0 {
            timelineDuration = duration
        }
        var acceptedPosition: Double?
        if let position = event.position,
            seekReconciliation.acceptsPosition(position, now: ProcessInfo.processInfo.systemUptime)
        {
            timelinePosition = min(position, timelineDuration > 0 ? timelineDuration : position)
            acceptedPosition = timelinePosition
        }
        timelineIsPlaying = playing
        timelineReferenceUptime = ProcessInfo.processInfo.systemUptime
        if playing { startTimelineTaskIfNeeded() } else { stopTimelineClock() }
        publishTimeline()
        if event.source != "command" {
            onReceiverPlaybackUpdate?(
                AirPlayReceiverObservation(
                    at: Date(), position: acceptedPosition,
                    duration: event.duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil },
                    playing: playing))
        }
    }

    private func updateTimelineClock() {
        let now = ProcessInfo.processInfo.systemUptime
        if timelineIsPlaying {
            timelinePosition += max(0, now - timelineReferenceUptime)
            if timelineDuration > 0 { timelinePosition = min(timelinePosition, timelineDuration) }
        }
        timelineReferenceUptime = now
    }

    private func publishTimeline() {
        onPlaybackUpdate?(timelinePosition, timelineDuration, timelineIsPlaying)
    }

    private func startTimelineTaskIfNeeded() {
        guard timelineTask == nil else { return }
        timelineTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, let self else { return }
                self.updateTimelineClock()
                self.publishTimeline()
            }
        }
    }

    private func stopTimeline() {
        seekCommands.cancel()
        seekReconciliation.reset()
        updateTimelineClock()
        timelineIsPlaying = false
        stopTimelineClock()
    }

    // Pausing needs neither interpolation nor the teardown of a pending seek.
    private func stopTimelineClock() {
        timelineTask?.cancel()
        timelineTask = nil
    }

    private func clearPairingProcess(sessionID: UUID) {
        guard pairingSessionID == sessionID else { return }
        pairingOutputPipe?.fileHandleForReading.readabilityHandler = nil
        pairingErrorPipe?.fileHandleForReading.readabilityHandler = nil
        pairingProcess = nil
        pairingSessionID = nil
        pairingInputPipe = nil
        pairingOutputPipe = nil
        pairingErrorPipe = nil
    }

    private nonisolated static func helperLocations() throws -> (
        script: URL,
        vendor: URL,
        artwork: URL,
        python: URL
    ) {
        guard let resources = Bundle.main.resourceURL else { throw DirectAirPlayError.helperMissing }
        let script = resources.appendingPathComponent("AirCillerAirPlay.py")
        let vendor = resources.appendingPathComponent("VendorPython", isDirectory: true)
        let artwork = resources.appendingPathComponent("AirCillerArtwork.png")
        let python = BundledEngine.airPlayPython(resources: resources)
        guard FileManager.default.fileExists(atPath: script.path),
            FileManager.default.fileExists(atPath: vendor.path),
            FileManager.default.fileExists(atPath: artwork.path),
            let python,
            FileManager.default.isExecutableFile(atPath: python.path)
        else {
            throw DirectAirPlayError.helperMissing
        }
        return (script, vendor, artwork, python)
    }

    private nonisolated static func helperEnvironment(vendor: URL) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["PYTHONPATH"] = vendor.path
        environment["PYTHONPYCACHEPREFIX"] =
            FileManager.default.temporaryDirectory
            .appendingPathComponent("AirCiller-PythonCache", isDirectory: true).path
        return environment
    }

    private nonisolated static func runHelper(
        script: URL,
        vendor: URL,
        python: URL,
        arguments: [String],
        standardInput: Data? = nil
    ) async throws -> CapturedProcessResult {
        try await CapturedProcess.run(
            executable: python,
            arguments: [script.path] + arguments,
            environment: helperEnvironment(vendor: vendor),
            standardInput: standardInput
        )
    }

    private nonisolated static func decodeLastEvent(_ data: Data) -> AirPlayHelperEvent? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        return text.split(separator: "\n").reversed().compactMap { line in
            try? JSONDecoder().decode(AirPlayHelperEvent.self, from: Data(line.utf8))
        }.first
    }

    private nonisolated static func readableFailure(from result: CapturedProcessResult) -> String {
        if let event = decodeLastEvent(result.output), let message = event.message {
            return L10n.helperText(message)
        }
        let stderr = String(data: result.errorOutput, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stderr?.isEmpty == false
            ? stderr!
            : L10n.format("El motor AirPlay terminó con el código %lld.", Int64(result.status))
    }

    private func markAuthorizationRequired(for deviceID: String) {
        credentialCache.removeValue(forKey: deviceID)
        if validatedAuthorizationDeviceID == deviceID {
            validatedAuthorizationDeviceID = nil
        }
        authorizationState = .required
        Task { [credentialStore] in
            try? await credentialStore.removeCredential(for: deviceID)
        }
    }
}
