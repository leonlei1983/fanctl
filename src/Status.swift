// 背景服務與選單列共用的狀態格式，以及讀取狀態的 socket 用戶端。
import Foundation

let socketPath = "/var/run/dev.leilab.fanctl.sock"

struct GroupStatus: Codable, Identifiable {
    var id: String, name: String
    var now: Double, smoothed: Double
    var peak: Double?          // 看平均的組才有：最熱的一點
    var startTemp: Double, fullTemp: Double
}
struct Status: Codable {
    var time: Date
    var mode: String        // auto-curve / conflict / sensor-lost / write-failed / fan-stuck
    var message: String
    var rpm: Double, target: Double, minRPM: Double, maxRPM: Double
    var driver: String
    var emergency: Bool
    var groups: [GroupStatus]
}

func withSocketAddress<T>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
    var a = sockaddr_un()
    a.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: path.utf8.prefix(103)) }
    let len = socklen_t(MemoryLayout<sockaddr_un>.size)
    return withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, len) } }
}

func fetchStatus() -> Status? {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    var tv = timeval(tv_sec: 1, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    guard withSocketAddress(socketPath, { connect(fd, $0, $1) }) == 0 else { return nil }
    var data = Data(), buf = [UInt8](repeating: 0, count: 4096)
    while data.count < 65536 {
        let n = read(fd, &buf, buf.count)
        if n <= 0 { break }
        data.append(contentsOf: buf[0..<n])
    }
    return try? JSONDecoder().decode(Status.self, from: data)
}
