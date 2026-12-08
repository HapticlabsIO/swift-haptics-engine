#if canImport(Network)
import Foundation
import Network

/// Serves content over http on the loopback interface, including range requests, as media players
/// stream with them. Answers one request per connection.
final class TestHttpServer {
    private let content: Data
    private let listener: NWListener
    private let queue = DispatchQueue(label: "TestHttpServer")
    /// Only accessed on `queue`
    private var answeredRequestCount = 0
    /// Only accessed on `queue`
    private var answeredRequestLines: [String] = []

    /// Where the content is served
    var url: String {
        "http://127.0.0.1:\(listener.port?.rawValue ?? 0)/media.mp4"
    }

    /// How many requests the server has answered
    var requestCount: Int {
        queue.sync { answeredRequestCount }
    }

    /// The request lines of the requests the server has answered, like "GET /media.mp4 HTTP/1.1"
    var requestLines: [String] {
        queue.sync { answeredRequestLines }
    }

    /// Starts serving `content`.
    init(content: Data) async throws {
        self.content = content
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self, queue] connection in
            connection.start(queue: queue)
            self?.receiveRequest(on: connection, received: Data())
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready:
                    listener.stateUpdateHandler = nil
                    continuation.resume()
                case .failed(let error):
                    listener.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    /// - Returns: A URL of a server that stopped, which can't be reached
    static func unreachableURL() async throws -> String {
        let server = try await TestHttpServer(content: Data())
        let url = server.url
        server.close()
        return url
    }

    func close() {
        listener.cancel()
    }

    private func receiveRequest(on connection: NWConnection, received: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            let request = received + (data ?? Data())
            if let headerEnd = request.range(of: Data("\r\n\r\n".utf8)) {
                self?.respond(to: String(decoding: request[..<headerEnd.lowerBound], as: UTF8.self), on: connection)
            } else if isComplete || error != nil {
                connection.cancel()
            } else {
                self?.receiveRequest(on: connection, received: request)
            }
        }
    }

    private func respond(to request: String, on connection: NWConnection) {
        answeredRequestCount += 1
        let lines = request.components(separatedBy: "\r\n")
        answeredRequestLines.append(lines[0])
        let range = lines.first { $0.lowercased().hasPrefix("range:") }.flatMap(byteRange)
        let body = range.map { Data(content[$0]) } ?? content
        var head = "HTTP/1.1 \(range == nil ? "200 OK" : "206 Partial Content")\r\n"
        head += "Content-Type: video/mp4\r\n"
        head += "Content-Length: \(body.count)\r\n"
        head += "Accept-Ranges: bytes\r\n"
        head += "Connection: close\r\n"
        if let range {
            head += "Content-Range: bytes \(range.lowerBound)-\(range.upperBound)/\(content.count)\r\n"
        }
        head += "\r\n"
        let isHeadRequest = lines.first?.hasPrefix("HEAD") ?? false
        connection.send(
            content: Data(head.utf8) + (isHeadRequest ? Data() : body),
            completion: .contentProcessed { _ in connection.cancel() }
        )
    }

    /// - Returns: The bytes of a "Range: bytes=<first>-" or "Range: bytes=<first>-<last>" header
    private func byteRange(of header: String) -> ClosedRange<Int>? {
        guard let bounds = header.split(separator: "=", maxSplits: 1).last?.split(separator: "-", omittingEmptySubsequences: false),
              let first = Int(bounds[0])
        else {
            return nil
        }
        let last = bounds.count > 1 ? Int(bounds[1]) : nil
        return first...min(last ?? content.count - 1, content.count - 1)
    }
}
#endif
