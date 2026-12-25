import Foundation
import Darwin

@main struct LatencyCheck {
    @MainActor static func main() async throws {
        // Let the kernel complete the handshake and keep the socket open
        // until the client observes readiness. Bind to loopback only.
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        precondition(fd >= 0)
        defer { Darwin.close(fd) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &address) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                precondition(Darwin.bind(fd, $0, size) == 0)
                precondition(Darwin.listen(fd, 4) == 0)
                precondition(Darwin.getsockname(fd, $0, &size) == 0)
            }
        }
        let port = UInt16(bigEndian: address.sin_port)
        precondition(port > 0)
        let link = "vless://demo@127.0.0.1:\(port)#Test"
        let second = link + "2"
        let latency = Latency()
        latency.measure([link, second, "ss://invalid"])
        while latency.checking { try await Task.sleep(nanoseconds: 10_000_000) }
        print("Local fixture", latency.readings)
        fflush(stdout)
        guard case .value(let ms) = latency.readings[link],
              case .value(let other) = latency.readings[second], ms == other, ms > 0,
              case .unsupported = latency.readings["ss://invalid"] else { fatalError("Loopback measurement failed") }
        latency.reset()
        precondition(latency.readings.isEmpty)
        print("TCP latency loopback, deduplication and reset passed")
    }
}
