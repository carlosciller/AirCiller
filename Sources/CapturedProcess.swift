import Darwin
import Foundation

struct CapturedProcessResult: Sendable {
    let output: Data
    let errorOutput: Data
    let status: Int32
}

/// Runs a short-lived child process with bounded output and structured cancellation.
enum CapturedProcess {
    struct OutputTooLarge: Error {}

    enum OutputPolicy: Sendable {
        case tail
        case complete
        /// Consume successive chunks in order, off the main actor.
        case stream(@Sendable (Data) -> Void)
    }

    /// Keep streaming commands and diagnostics separate. The final stdout
    /// callback must precede the exit callback, even on an immediate exit.
    @MainActor static func startInteractive(
        _ process: Process,
        onOutput: @escaping @MainActor @Sendable (Data) -> Void,
        onExit: @escaping @MainActor @Sendable (Int32, Data) -> Void
    ) throws {
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        let events = try CapturedProcessPipe(output.fileHandleForReading, maximumBytes: 0) { chunk in
            DispatchQueue.main.async { onOutput(chunk) }
        }
        let diagnostics = try CapturedProcessPipe(errors.fileHandleForReading, maximumBytes: 1_048_576)
        process.terminationHandler = { process in
            // Both enqueue operations use the same FIFO. finish() serializes
            // with any pending read and does not wait on inherited pipe ends.
            _ = try? events.finish()
            let stderr = (try? diagnostics.finish()) ?? Data()
            let status = process.terminationStatus
            DispatchQueue.main.async { onExit(status, stderr) }
        }
        events.start()
        diagnostics.start()
        defer {
            try? output.fileHandleForWriting.close()
            try? errors.fileHandleForWriting.close()
        }
        do {
            try process.run()
        } catch {
            process.terminationHandler = nil
            events.close()
            diagnostics.close()
            throw error
        }
    }

    static func run(
        executable: URL,
        arguments: [String],
        environment: [String: String]? = nil,
        standardInput: Data? = nil,
        maximumOutputBytes: Int = 1_048_576,
        maximumErrorBytes: Int? = nil,
        outputPolicy: OutputPolicy = .tail,
        onStarted: (@Sendable (Process) -> Void)? = nil
    ) async throws -> CapturedProcessResult {
        let process = Process()
        let input = standardInput == nil ? nil : Pipe()
        let output = Pipe()
        let errors = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.standardInput = input ?? FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = errors

        let child = CancellableProcess(process)
        let outputCollector: CapturedProcessPipe
        switch outputPolicy {
        case .tail:
            outputCollector = try CapturedProcessPipe(output.fileHandleForReading, maximumBytes: maximumOutputBytes)
        case .complete:
            outputCollector = try CapturedProcessPipe(
                output.fileHandleForReading, maximumBytes: maximumOutputBytes, terminateOnOverflow: child)
        case .stream(let consume):
            outputCollector = try CapturedProcessPipe(output.fileHandleForReading, maximumBytes: 0, onChunk: consume)
        }
        defer { outputCollector.close() }
        let errorCollector = try CapturedProcessPipe(
            errors.fileHandleForReading, maximumBytes: maximumErrorBytes ?? maximumOutputBytes)
        defer { errorCollector.close() }
        outputCollector.start()
        errorCollector.start()

        do {
            let status = try await child.run {
                try? output.fileHandleForWriting.close()
                try? errors.fileHandleForWriting.close()
                onStarted?(process)
                if let standardInput, let input {
                    try? input.fileHandleForWriting.write(contentsOf: standardInput)
                    try? input.fileHandleForWriting.close()
                }
            }
            return CapturedProcessResult(
                output: try outputCollector.finish(),
                errorOutput: try errorCollector.finish(),
                status: status
            )
        } catch {
            try? input?.fileHandleForWriting.close()
            try? output.fileHandleForWriting.close()
            try? errors.fileHandleForWriting.close()
            throw error
        }
    }
}

/// Serializes each read with its append and final snapshot. Nonblocking reads
/// also let cancellation close a pipe whose write end a descendant still owns.
final class CapturedProcessPipe: @unchecked Sendable {
    private let handle: FileHandle
    private let descriptor: Int32
    private let buffer: ProcessDataBuffer
    private let onChunk: (@Sendable (Data) -> Void)?
    private let terminateOnOverflow: CancellableProcess?
    private var remainingBytes: Int
    private let lock = NSLock()
    private var closed = false
    private var readError: Error?

    init(
        _ handle: FileHandle, maximumBytes: Int, terminateOnOverflow: CancellableProcess? = nil,
        onChunk: (@Sendable (Data) -> Void)? = nil
    ) throws {
        self.handle = handle
        self.onChunk = onChunk
        self.terminateOnOverflow = terminateOnOverflow
        remainingBytes = maximumBytes
        descriptor = handle.fileDescriptor
        buffer = ProcessDataBuffer(maximumBytes: maximumBytes)
        let flags = fcntl(descriptor, F_GETFL)
        guard flags != -1, fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) != -1 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    func start() {
        handle.readabilityHandler = { [weak self] _ in self?.readAvailable() }
    }

    func readAvailable() {
        lock.withLock {
            guard !closed, readError == nil else { return }
            do {
                if try readChunk() == 0 { handle.readabilityHandler = nil }
            } catch {
                readError = error
                handle.readabilityHandler = nil
            }
        }
    }

    func finish() throws -> Data {
        handle.readabilityHandler = nil
        return try lock.withLock {
            guard !closed else { return buffer.snapshot }
            defer { closeLocked() }
            if let readError { throw readError }
            // The owned process has exited. Drain its buffered output without
            // waiting for later writes from independently running descendants.
            while try readChunk() > 0 { try Task.checkCancellation() }
            return buffer.snapshot
        }
    }

    func close() {
        handle.readabilityHandler = nil
        lock.withLock { closeLocked() }
    }

    private func closeLocked() {
        guard !closed else { return }
        closed = true
        try? handle.close()
    }

    /// Returns 0 at EOF and -1 when the open pipe has no available bytes.
    private func readChunk() throws -> Int {
        var bytes = [UInt8](repeating: 0, count: 16_384)
        while true {
            let count = bytes.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
            if count > 0 {
                // Structured output must be complete. A tail could itself be
                // valid JSON and describe a different set of streams.
                if let terminateOnOverflow {
                    guard count <= remainingBytes else {
                        terminateOnOverflow.terminate()
                        throw CapturedProcess.OutputTooLarge()
                    }
                    remainingBytes -= count
                }
                let chunk = Data(bytes.prefix(count))
                if let onChunk {
                    onChunk(chunk)
                } else {
                    buffer.append(chunk)
                }
                return count
            }
            if count == 0 { return 0 }
            let code = errno
            if code == EINTR { continue }
            if code == EAGAIN || code == EWOULDBLOCK { return -1 }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }
}
