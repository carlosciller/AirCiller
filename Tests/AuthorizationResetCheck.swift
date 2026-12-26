import Foundation

enum AuthorizationResetCheck {
    @MainActor static func run() async throws {
        let backend = PausedRemoval()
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
        print("Authorization reset stays with the confirmed receiver, including during removal: OK")
    }
}

private final class PausedRemoval: AirPlayCredentialBackend, @unchecked Sendable {
    let resume = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var recorded: [String] = []
    var removals: [String] { lock.withLock { recorded } }

    func credential(for deviceID: String) throws -> String? { nil }
    func storeCredential(_ credential: String, for deviceID: String) throws { preconditionFailure("Unexpected save") }
    func removeCredential(for deviceID: String) throws {
        lock.withLock { recorded.append(deviceID) }
        if deviceID == "A" { precondition(resume.wait(timeout: .now() + 10) == .success) }
    }
}
