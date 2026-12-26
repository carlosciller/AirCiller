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
        try await checkLateRead(devices: originalDevices, failing: true)
        try await checkLateRead(devices: originalDevices, failing: false)
        print("Authorization reset and pairing stay with the confirmed receiver: OK")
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
                } catch DirectAirPlayError.helperFailed {}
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
        case removal, failingRead, missingCredential
    }

    let resume = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private let delay: Delay
    private var reading = false
    private var recorded: [String] = []
    var removals: [String] { lock.withLock { recorded } }
    var readStarted: Bool { lock.withLock { reading } }

    init(_ delay: Delay = .removal) {
        self.delay = delay
    }

    func credential(for deviceID: String) throws -> String? {
        if delay != .removal {
            precondition(deviceID == "A")
            lock.withLock { reading = true }
            precondition(resume.wait(timeout: .now() + 10) == .success)
            if delay == .failingRead { throw CocoaError(.fileReadUnknown) }
        }
        return nil
    }
    func storeCredential(_ credential: String, for deviceID: String) throws { preconditionFailure("Unexpected save") }
    func removeCredential(for deviceID: String) throws {
        lock.withLock { recorded.append(deviceID) }
        if delay == .removal, deviceID == "A" { precondition(resume.wait(timeout: .now() + 10) == .success) }
    }
}
