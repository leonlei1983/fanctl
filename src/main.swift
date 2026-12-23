// fanctld：背景服務（root）。每 2 秒讀溫度、算轉速、寫入風扇。
// 不接受任何外部指令；socket 只往外送狀態。
import Foundation

setvbuf(stdout, nil, _IOLBF, 0)
func log(_ s: String) { print("\(ISO8601DateFormatter().string(from: Date())) \(s)") }
func uptime() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }   // 睡眠時不前進

let rival = "/Applications/Macs Fan Control.app/Contents/MacOS/Macs Fan Control"
let cmd = CommandLine.arguments.dropFirst().first ?? "status"

if cmd == "status" {
    guard let s = fetchStatus() else { print("背景服務沒有回應"); exit(1) }
    print("\(s.message)\n風扇 \(Int(s.rpm)) 轉，目標 \(Int(s.target)) 轉")
    for g in s.groups { print("\(g.name)：\(Int(g.now))°C" + (g.peak.map { "（平均，最熱點 \(Int($0))°C）" } ?? "")) }
    exit(s.mode == "auto-curve" ? 0 : 2)
}
guard let hw = Hardware() else {
    // 上次若當掉在手動模式，就算認不出機種也要盡量交還
    if geteuid() == 0, smc_open() { _ = smc_write_u8("F0Md", 0) }
    log("無法使用 SMC，或不是單風扇機種")
    if cmd == "run" { sleep(10) }
    exit(1)
}

if cmd == "read" {
    print("風扇 \(Int(hw.rpm())) 轉（\(Int(hw.minRPM))～\(Int(hw.maxRPM))），手動模式：\(hw.isManual() == true)")
    let t = hw.temps()
    for r in rules { print("\(r.name)：\(t.value[r.id].map { "\(Int($0))°C" } ?? "讀不到")，最熱點 \(Int(t.peak[r.id] ?? 0))°C") }
    exit(0)
}
guard geteuid() == 0 else { print("需要管理員權限"); exit(1) }

if cmd == "auto" {
    let ok = hw.restoreAuto()
    print(ok ? "風扇已交還 macOS 控制" : "交還失敗"); exit(ok ? 0 : 1)
}
if cmd == "selftest" {
    // 只往上加速，不會讓機器變熱；不論成敗都交還系統。
    if proc_running(rival) { print("請先結束 Macs Fan Control"); exit(1) }
    signal(SIGINT, SIG_IGN); signal(SIGTERM, SIG_IGN); signal(SIGHUP, SIG_IGN)
    let before = hw.rpm(), want = min(hw.maxRPM, max(3500, before + 800))
    print("開始：\(hw.raw())，目標 \(Int(want))")
    // 跟正式服務一樣每 2 秒寫一次；要連續 3 次都接近目標才算過，確認系統不會把控制搶回去
    var good = 0, wrote = true
    for n in 1...10 where wrote && good < 3 {
        wrote = hw.set(want, trace: n == 1 ? { print("  \($0)") } : nil)
        sleep(2)
        good = wrote && hw.isManual() == true && abs(hw.rpm() - want) < 200 ? good + 1 : 0
        print("  \(n * 2) 秒：\(hw.raw())")
    }
    let back = hw.restoreAuto()
    print("寫入：\(wrote ? "成功" : "失敗")；達到目標並維持：\(good >= 3 ? "是" : "否")；交還系統：\(back ? "成功" : "失敗")（\(hw.raw())）")
    exit(good >= 3 && back ? 0 : 1)
}
guard cmd == "run" else { print("用法：fanctld run|status|read|auto|selftest"); exit(64) }

// ---- 常駐 ----
signal(SIGPIPE, SIG_IGN)
let lock = NSLock()
var statusData = Data()
var heartbeat = uptime()
var controlling = false     // 我們有沒有接管風扇

let ctl = DispatchQueue(label: "control")
var sources: [DispatchSourceSignal] = []
for s in [SIGTERM, SIGINT, SIGHUP] {
    signal(s, SIG_IGN)
    let src = DispatchSource.makeSignalSource(signal: s, queue: ctl)   // 與控制迴圈同佇列，不會交錯寫入
    src.setEventHandler {
        if controlling { log("結束，交還系統：\(hw.restoreAuto())") }
        exit(0)
    }
    src.resume(); sources.append(src)
}

// 監看：控制迴圈 15 秒沒動靜就交還系統並結束，launchd 會重新啟動。
Thread.detachNewThread {
    while true {
        sleep(3)
        lock.lock(); let age = uptime() - heartbeat; lock.unlock()
        if age > 15 {
            // SMC 呼叫可能正卡住並占著鎖，交還也會跟著卡；5 秒後一定結束，由重新啟動的程序交還
            Thread.detachNewThread { sleep(5); _exit(1) }
            log("控制迴圈停住，交還系統：\(hw.restoreAuto())")
            _exit(1)
        }
    }
}

// 狀態 socket：連上就送一份 JSON 然後關閉，不讀任何輸入。
Thread.detachNewThread {
    unlink(socketPath)
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0, withSocketAddress(socketPath, { bind(fd, $0, $1) }) == 0,
          chmod(socketPath, 0o666) == 0, listen(fd, 8) == 0 else { log("狀態 socket 開不起來（不影響風扇控制）"); return }
    while true {
        let c = accept(fd, nil, nil)
        if c < 0 { usleep(100_000); continue }
        var tv = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(c, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        lock.lock(); let d = statusData; lock.unlock()
        _ = d.withUnsafeBytes { write(c, $0.baseAddress, $0.count) }
        close(c)
    }
}

var controller = Controller(minRPM: hw.minRPM, maxRPM: hw.maxRPM)
var last = uptime(), lastMessage = ""
var lastTarget = 0.0                                // 我們最後寫入的轉速
var behind = 0, pauseUntil = 0.0                    // 風扇跟不上目標的次數、暫停控制到何時
if !proc_running(rival) { log("啟動前先交還系統：\(hw.restoreAuto())") }   // 上次若當掉，先回到安全狀態

/// 交還系統，訊息如實反映有沒有成功。
func handBack() -> String {
    hw.restoreAuto() ? "已交還 macOS" : "也無法交還 macOS，請重新開機"
}

func tick() {
    let now = uptime(), dt = now - last
    last = now
    let (temps, peaks) = hw.temps(), rpm = hw.rpm()
    var mode = "auto-curve", message = "", target = rpm, driver = "", emergency = false
    var smoothed = temps

    if proc_running(rival) {
        mode = "conflict"; message = "Macs Fan Control 正在執行，先不介入"
        // 轉速還是我們寫的值才交還；已經被對方改過就不要蓋掉
        if controlling, abs(hw.target() - lastTarget) < 5 { message += "，" + handBack() }
        controlling = false; behind = 0; pauseUntil = 0
        controller = Controller(minRPM: hw.minRPM, maxRPM: hw.maxRPM)
    } else if now < pauseUntil {
        mode = "fan-stuck"; message = "風扇沒有跟上目標轉速，暫時由 macOS 控制"
    } else if let d = controller.step(temps: temps, peaks: peaks, current: rpm, dt: dt) {
        target = d.target; driver = d.driver; emergency = d.emergency
        smoothed.merge(d.smoothed) { $1 }
        controlling = true
        lastTarget = d.target
        behind = d.target - rpm > 500 ? behind + 1 : 0
        if behind >= 15 {
            mode = "fan-stuck"; message = "風扇沒有跟上目標轉速，" + handBack()
            behind = 0; pauseUntil = now + 60
            controller = Controller(minRPM: hw.minRPM, maxRPM: hw.maxRPM)
        } else if hw.set(d.target) {
            let name = rules.first { $0.id == d.driver }?.name ?? ""
            message = emergency ? "溫度過高，已強制全速" : "自動控制中，由 \(name) 溫度決定"
            let lost = rules.filter { temps[$0.id] == nil }.map(\.name)
            if !lost.isEmpty { message += "（讀不到\(lost.joined(separator: "、"))溫度）" }
        } else {
            mode = "write-failed"; message = "寫入風扇失敗，" + handBack()
        }
    } else {
        mode = "sensor-lost"; message = "讀不到 CPU 或 GPU 溫度，" + handBack()
    }
    if mode != "auto-curve" || emergency || lastMessage != "ok" {
        let m = mode == "auto-curve" && !emergency ? "ok" : message
        if m != lastMessage { log(message); lastMessage = m }
    }

    let groups = rules.compactMap { r -> GroupStatus? in
        guard let t = temps[r.id] else { return nil }
        return GroupStatus(id: r.id, name: r.name, now: t, smoothed: smoothed[r.id] ?? t, peak: r.average ? peaks[r.id] : nil,
                           startTemp: r.curve.first!.temp, fullTemp: r.curve.last!.temp)
    }
    let s = Status(time: Date(), mode: mode, message: message, rpm: rpm, target: target,
                   minRPM: hw.minRPM, maxRPM: hw.maxRPM, driver: driver, emergency: emergency, groups: groups)
    let d = (try? JSONEncoder().encode(s)) ?? Data()
    lock.lock(); statusData = d; heartbeat = uptime(); lock.unlock()
}
log("啟動")
let timer = DispatchSource.makeTimerSource(queue: ctl)
timer.schedule(deadline: .now(), repeating: 2)
timer.setEventHandler { tick() }
timer.resume()
dispatchMain()
