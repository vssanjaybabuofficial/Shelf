import Foundation
import Synchronization

/// Runs a local MCP server as a child process and exchanges newline-delimited JSON over its stdin and stdout.
final class StdioTransport: MCPTransport, @unchecked Sendable {
    private struct State {
        var process: Process?
        var input: FileHandle?
        var continuation: AsyncThrowingStream<Data, Error>.Continuation?
        var stdoutBuffer = Data()
        var stderrTail = ""
        var closedByUs = false
    }

    private static let stderrLimit = 4_000

    let command: String
    let arguments: [String]
    let environment: [String: String]
    let useLoginShell: Bool
    private let state = Mutex(State())

    /// - Parameter useLoginShell: start the command through `zsh -l`, so the PATH from the user's shell
    ///   profile applies (apps opened from Finder otherwise get a minimal PATH without `npx` or `uvx`).
    init(command: String, arguments: [String] = [], environment: [String: String] = [:], useLoginShell: Bool = true) {
        self.command = command
        self.arguments = arguments
        self.environment = environment
        self.useLoginShell = useLoginShell
    }

    /// The last few thousand characters the server wrote to stderr, for diagnosing failures.
    var stderrTail: String { state.withLock { $0.stderrTail } }

    func start() async throws -> AsyncThrowingStream<Data, Error> {
        // A write to a server that has exited must fail with EPIPE, not kill Shelf.
        signal(SIGPIPE, SIG_IGN)

        let process = Process()
        if useLoginShell {
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-l", "-c", #"exec "$0" "$@""#, command] + arguments
        } else {
            process.executableURL = URL(fileURLWithPath: command)
            process.arguments = arguments
        }
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }

        let stdin = Pipe()
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr

        let (stream, continuation) = AsyncThrowingStream<Data, Error>.makeStream()

        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            self?.receiveStdout(data)
        }
        stderr.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            self?.receiveStderr(data)
        }
        process.terminationHandler = { [weak self] process in
            stdout.fileHandleForReading.readabilityHandler = nil
            stderr.fileHandleForReading.readabilityHandler = nil
            let remaining = (try? stdout.fileHandleForReading.readToEnd()) ?? nil
            if let remaining, !remaining.isEmpty { self?.receiveStdout(remaining) }
            let remainingErr = (try? stderr.fileHandleForReading.readToEnd()) ?? nil
            if let remainingErr, !remainingErr.isEmpty { self?.receiveStderr(remainingErr) }
            self?.finish(status: process.terminationStatus)
        }

        state.withLock {
            $0.process = process
            $0.input = stdin.fileHandleForWriting
            $0.continuation = continuation
        }
        do {
            try process.run()
        } catch {
            state.withLock { $0.continuation = nil }
            continuation.finish()
            throw MCPError.launchFailed(error.localizedDescription)
        }
        return stream
    }

    func send(_ data: Data) async throws {
        guard let input = state.withLock({ $0.input }) else { throw MCPError.notConnected }
        do {
            try input.write(contentsOf: data + Data([0x0A]))
        } catch {
            throw MCPError.disconnected
        }
    }

    func close() async {
        let (process, input) = state.withLock { state -> (Process?, FileHandle?) in
            state.closedByUs = true
            defer { state.input = nil }
            return (state.process, state.input)
        }
        // Servers are expected to exit when stdin closes; terminate, then kill, the ones that don't.
        try? input?.close()
        guard let process, process.isRunning else { return }
        process.terminate()
        let pid = process.processIdentifier
        Task.detached {
            try? await Task.sleep(for: .seconds(2))
            if process.isRunning { kill(pid, SIGKILL) }
        }
    }

    /// Stops the server immediately, without waiting. Used when the app quits.
    func terminateNow() {
        let (process, input) = state.withLock { state -> (Process?, FileHandle?) in
            state.closedByUs = true
            defer { state.input = nil }
            return (state.process, state.input)
        }
        try? input?.close()
        if let process, process.isRunning { process.terminate() }
    }

    private func receiveStdout(_ data: Data) {
        let (lines, continuation) = state.withLock { state -> ([Data], AsyncThrowingStream<Data, Error>.Continuation?) in
            state.stdoutBuffer.append(data)
            var lines: [Data] = []
            while let newline = state.stdoutBuffer.firstIndex(of: 0x0A) {
                let line = state.stdoutBuffer[state.stdoutBuffer.startIndex..<newline]
                state.stdoutBuffer.removeSubrange(state.stdoutBuffer.startIndex...newline)
                let trimmed = line.last == 0x0D ? line.dropLast() : line
                if !trimmed.allSatisfy({ $0 == 0x20 || $0 == 0x09 }) { lines.append(Data(trimmed)) }
            }
            return (lines, state.continuation)
        }
        for line in lines { continuation?.yield(line) }
    }

    private func receiveStderr(_ data: Data) {
        state.withLock { state in
            state.stderrTail += String(decoding: data, as: UTF8.self)
            if state.stderrTail.count > Self.stderrLimit {
                state.stderrTail = String(state.stderrTail.suffix(Self.stderrLimit))
            }
        }
    }

    private func finish(status: Int32) {
        let (continuation, closedByUs, tail) = state.withLock { state in
            defer {
                state.continuation = nil
                state.input = nil
            }
            return (state.continuation, state.closedByUs, state.stderrTail)
        }
        if closedByUs || status == 0 {
            continuation?.finish()
        } else {
            let lastLines = tail.split(separator: "\n").suffix(3).joined(separator: "\n")
            let detail = lastLines.isEmpty ? "it exited with status \(status)" : lastLines
            continuation?.finish(throwing: MCPError.launchFailed(detail))
        }
    }
}
