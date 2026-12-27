import Foundation

enum AuthorizationResetCheck {
    @MainActor static func run() async throws {
        let backend = DelayedCredentials()
        let controller = AirPlayController(credentialStore: AirPlayCredentialStore(backend: backend))
        controller.simulateDiscovery(
            ["A", "B"].map { id in
                AirPlayDevice(
                    id: id, name: "Screen", address: "", port: 0, model: "", osVersion: "",
                    protocolVersion: "", pairing: id == "A" ? "Mandatory" : "", requiresPassword: false)
            })
        await controller.selectDevice("A")
        let removal = Task { try await controller.resetAuthorization(for: "A") }
        defer { backend.resume.signal() }
        let deadline = ContinuousClock.now + .seconds(5)
        while backend.removals.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        precondition(backend.removals == ["A"])
        precondition(controller.isResettingAuthorization)
        do {
            try await controller.resetAuthorization(for: "A")
            preconditionFailure("An ongoing reset cannot be started a second time")
        } catch DirectAirPlayError.helperFailed {}
        await controller.selectDevice("B")
        let status = controller.status
        backend.resume.signal()
        try await removal.value
        precondition(!controller.isResettingAuthorization)
        precondition(controller.authorizationState == .authorized && controller.status == status)
        do {
            try await controller.resetAuthorization(for: "A")
            preconditionFailure("An obsolete confirmation must not reset a different receiver with the same name")
        } catch DirectAirPlayError.helperFailed {}
        controller.isPairingPresented = true
        do {
            try await controller.resetAuthorization(for: "B")
            preconditionFailure("Settings cannot cancel pairing")
        } catch DirectAirPlayError.helperFailed {}
        precondition(controller.isPairingPresented && backend.removals == ["A"])
        let originalDevices = controller.devices
        var cancellations = 0
        controller.onPairingCancelled = { cancellations += 1 }
        controller.simulateDiscovery(originalDevices)
        precondition(controller.isPairingPresented && cancellations == 0)
        let replacement = originalDevices.filter { $0.id == "A" }
        controller.simulateDiscovery(replacement)
        precondition(!controller.isPairingPresented && controller.pairingState == .idle)
        precondition(controller.selectedDeviceID == "A" && controller.authorizationState == .unknown)
        controller.simulateDiscovery(replacement)
        precondition(cancellations == 1 && backend.removals == ["A"])
        // The movie was prepared for B. Even an identically named A cannot take over.
        do {
            try await controller.startPlayback(
                on: "B", url: URL(filePath: "/synthetic-library/not-sent.mp4"), position: 0)
            preconditionFailure("An automatic destination change must require a new Play")
        } catch DirectAirPlayError.destinationChanged {}
        precondition(controller.authorizationState == .unknown && !controller.isSessionActive)
        try await checkLateRead(devices: originalDevices, failing: true)
        try await checkLateRead(devices: originalDevices, failing: false)
        try await checkPendingStart(devices: originalDevices)
        try await checkCancelledRead(devices: originalDevices)
        print("Authorization reset and pairing stay with the confirmed receiver: OK")
    }

    @MainActor private static func checkPendingStart(devices: [AirPlayDevice]) async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let store = AirPlayCredentialStore(backend: DelayedCredentials(.noAccess))
        let model = StreamCoordinator(libraryRecovery: nil, credentialStore: store)
        defer { model.stop() }
        let info = MediaProbe(
            duration: 90, fileSize: nil, bitRate: nil, videoStreamIndex: 0,
            videoCodec: "h264", videoProfile: nil, videoLevel: nil, hevcCodecIdentifier: nil,
            width: 320, height: 180, frameRate: "24", colorTransfer: nil,
            isDolbyVision: false, dolbyVisionProfile: nil, dolbyVisionLevel: nil,
            dolbyVisionCompatibilityID: nil, audioTracks: [], subtitleTracks: [], chapters: [])
        model.setSyntheticMediaForChecks(info, url: file)
        model.duration = info.duration
        model.currentTime = 12
        model.airPlay.isPairingPresented = true
        precondition(model.defersUpdateChecks)
        model.airPlay.cancelPairing()
        precondition(!model.defersUpdateChecks)
        model.network.simulateReadyForChecks()
        var starts: [Double] = []
        model.captureHLSRequestForChecks = { time, _, _, _ in starts.append(time) }
        model.airPlay.simulateDiscovery([devices[0]])
        model.togglePlayback()
        precondition(model.isPreparing && starts.isEmpty)
        model.airPlay.simulateDiscovery([devices[1]])
        let deadline = ContinuousClock.now + .seconds(3)
        while model.isPreparing, starts.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        precondition(starts.isEmpty && !model.isPreparing && !model.airPlay.isPairingPresented)
        precondition(model.hasError && model.status == DirectAirPlayError.destinationChanged.localizedDescription)
        model.network.simulateReadyForChecks()
        model.togglePlayback()
        precondition(starts == [12], "Only a new Play may target the replacement receiver")
    }

    @MainActor private static func checkCancelledRead(devices: [AirPlayDevice]) async throws {
        let backend = DelayedCredentials(.failingRead)
        let model = StreamCoordinator(libraryRecovery: nil, credentialStore: AirPlayCredentialStore(backend: backend))
        let controller = model.airPlay
        controller.simulateDiscovery(devices)
        let first = Task { await controller.selectDevice("A") }
        defer { backend.resume.signal() }
        let deadline = ContinuousClock.now + .seconds(5)
        while !backend.readStarted, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        precondition(backend.readStarted && model.commandAvailability.canStop)
        model.stop()
        precondition(!model.defersUpdateChecks && controller.authorizationState == .unknown)
        let retry = Task { await controller.retryAuthorizationLookup(for: "A") }
        while controller.authorizationState != .checking, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        backend.resume.signal()
        await first.value
        precondition(controller.authorizationState == .checking && controller.scanError == nil)
        backend.resume.signal()
        await retry.value
        precondition(controller.authorizationState == .required && !model.defersUpdateChecks)
        precondition(backend.removals.isEmpty && !controller.isPairingPresented)
    }

    @MainActor private static func checkLateRead(devices: [AirPlayDevice], failing: Bool) async throws {
        let backend = DelayedCredentials(failing ? .failingRead : .missingCredential)
        let controller = AirPlayController(credentialStore: AirPlayCredentialStore(backend: backend))
        if !failing { controller.simulateDiscovery([devices[0]]) }
        controller.simulateDiscovery(devices)
        var completions = 0
        controller.onDiscoverySettled = { completions += 1 }
        let lookup = Task {
            if failing {
                await controller.selectDevice("A")
            } else {
                do {
                    try await controller.validateAuthorization()
                    preconditionFailure("An obsolete verification cannot authorize a different destination")
                } catch DirectAirPlayError.destinationChanged {}
            }
        }
        defer { backend.resume.signal() }
        let deadline = ContinuousClock.now + .seconds(5)
        while !backend.readStarted, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        precondition(backend.readStarted)
        await controller.selectDevice("B")
        let status = controller.status
        backend.resume.signal()
        try await lookup.value
        precondition(controller.authorizationState == .authorized && controller.selectedDeviceID == "B")
        precondition(completions == 1 && controller.scanError == nil && controller.status == status)
        precondition(backend.removals.isEmpty && !controller.isPairingPresented)
    }
}

private final class DelayedCredentials: AirPlayCredentialBackend, @unchecked Sendable {
    enum Delay {
        case removal, failingRead, missingCredential, noAccess
    }

    let resume = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private let delay: Delay
    private var reads = 0
    private var recorded: [String] = []
    var removals: [String] { lock.withLock { recorded } }
    var readStarted: Bool { lock.withLock { reads > 0 } }

    init(_ delay: Delay = .removal) {
        self.delay = delay
    }

    func credential(for deviceID: String) throws -> String? {
        precondition(delay != .noAccess)
        if delay != .removal {
            precondition(deviceID == "A")
            let first = lock.withLock {
                reads += 1
                return reads == 1
            }
            precondition(resume.wait(timeout: .now() + 10) == .success)
            if first && delay == .failingRead { throw CocoaError(.fileReadUnknown) }
        }
        return nil
    }
    func storeCredential(_ credential: String, for deviceID: String) throws { preconditionFailure("Unexpected save") }
    func removeCredential(for deviceID: String) throws {
        lock.withLock { recorded.append(deviceID) }
        if delay == .removal, deviceID == "A" { precondition(resume.wait(timeout: .now() + 10) == .success) }
    }
}
