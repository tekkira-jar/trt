import Foundation
import Network
import Combine

// All callbacks, including the deadline, share one serial queue.
private final class TCPAttempt: @unchecked Sendable {
    private let queue = DispatchQueue(label: "MoggVPN.ping")
    private var done = false
    private var connection: NWConnection?
    private var reply: CheckedContinuation<Int?, Never>?
    private var start: UInt64 = 0

    func run(_ server: ServerEndpoint) async -> Int? {
        guard let port = NWEndpoint.Port(rawValue: server.port) else { return nil }
        return await withCheckedContinuation { result in
            queue.async { [self] in
                let socket = NWConnection(host: NWEndpoint.Host(server.host), port: port, using: .tcp)
                self.connection = socket
                self.reply = result
                self.start = DispatchTime.now().uptimeNanoseconds
                socket.stateUpdateHandler = { [self] state in
                    switch state {
                    case .ready:
                        let elapsed = DispatchTime.now().uptimeNanoseconds - self.start
                        self.finish(max(1, Int((elapsed + 500000) / 1000000)))
                    case .failed, .cancelled: self.finish(nil)
                    default: break
                    }
                }
                socket.start(queue: self.queue)
                self.queue.asyncAfter(deadline: .now() + 3) { [weak self] in self?.finish(nil) }
            }
        }
    }

    private func finish(_ value: Int?) {
        guard !done else { return }
        done = true
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        reply?.resume(returning: value)
        reply = nil
    }
}

@MainActor final class Latency: ObservableObject {
    enum Result { case loading, value(Int), failed, unsupported }
    @Published private(set) var readings: [String:Result] = [:]
    @Published private(set) var checking = false
    private var task: Task<Void, Never>?
    private var generation = UUID()

    func reset() {
        generation = UUID()
        task?.cancel()
        task = nil
        checking = false
        readings.removeAll()
    }

    func measure(_ links: [String]) {
        guard !checking, !links.isEmpty else { return }
        let current = generation
        var groups: [ServerEndpoint:[String]] = [:]
        for link in Set(links) {
            if let endpoint = ServerEndpoint(link) {
                groups[endpoint, default: []].append(link)
                readings[link] = .loading
            } else { readings[link] = .unsupported }
        }
        let targets = Array(groups.keys)
        checking = true
        task = Task {
            await withTaskGroup(of: (ServerEndpoint, Int?).self) { group in
                var iterator = targets.makeIterator()
                for endpoint in targets.prefix(4) {
                    _ = iterator.next()
                    group.addTask { (endpoint, await TCPAttempt().run(endpoint)) }
                }
                for await (endpoint, time) in group {
                    guard current == generation, !Task.isCancelled else { group.cancelAll(); return }
                    for link in groups[endpoint] ?? [] {
                        readings[link] = time.map(Result.value) ?? .failed
                    }
                    if let next = iterator.next() {
                        group.addTask { (next, await TCPAttempt().run(next)) }
                    }
                }
            }
            if current == generation { checking = false; task = nil }
        }
    }
}
