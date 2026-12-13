import Foundation

/// Moves JSON-RPC messages between Shelf and one MCP server. Each `Data` is one complete JSON message.
protocol MCPTransport: AnyObject, Sendable {
    /// Opens the connection. The stream yields every message the server sends, and ends when the connection closes.
    func start() async throws -> AsyncThrowingStream<Data, Error>
    func send(_ data: Data) async throws
    func close() async
}

enum MCPError: LocalizedError, Equatable {
    case timeout(method: String)
    case disconnected
    case rpc(code: Int, message: String)
    case invalidResponse(String)
    case launchFailed(String)
    case http(status: Int, body: String)
    case notConnected

    var errorDescription: String? {
        switch self {
        case .timeout(let method): "The server didn't answer “\(method)” in time."
        case .disconnected: "The server closed the connection."
        case .rpc(_, let message): "The server reported an error: \(message)"
        case .invalidResponse(let detail): "The server sent something Shelf couldn't read (\(detail))."
        case .launchFailed(let detail): "The server couldn't be started: \(detail)"
        case .http(let status, let body):
            body.isEmpty ? "The server answered with HTTP \(status)." : "The server answered with HTTP \(status): \(body.prefix(200))"
        case .notConnected: "The server isn't connected."
        }
    }
}

/// Splits a Server-Sent Events stream into the `data` payload of each event.
struct SSEParser {
    private var dataLines: [String] = []

    /// Feeds one line, without its line ending. Returns an event's data when a blank line completes it.
    mutating func consume(line rawLine: String) -> String? {
        let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
        if line.isEmpty { return flush() }
        if line.hasPrefix(":") { return nil }
        let field: Substring
        var value: Substring
        if let colon = line.firstIndex(of: ":") {
            field = line[..<colon]
            value = line[line.index(after: colon)...]
            if value.first == " " { value = value.dropFirst() }
        } else {
            field = Substring(line)
            value = ""
        }
        if field == "data" { dataLines.append(String(value)) }
        return nil
    }

    /// Ends the stream, returning any event that had no closing blank line.
    mutating func finish() -> String? { flush() }

    private mutating func flush() -> String? {
        defer { dataLines.removeAll() }
        return dataLines.isEmpty ? nil : dataLines.joined(separator: "\n")
    }

    static func events(in text: String) -> [String] {
        var parser = SSEParser()
        var events: [String] = []
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            if let event = parser.consume(line: String(line)) { events.append(event) }
        }
        if let event = parser.finish() { events.append(event) }
        return events
    }
}
