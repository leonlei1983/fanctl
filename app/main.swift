// FanCtl 選單列程式：只顯示狀態，不需要權限，也不能改設定。
import AppKit
import SwiftUI

final class Model: ObservableObject {
    @Published var status: Status?
    var online: Bool { status.map { abs($0.time.timeIntervalSinceNow) < 15 } ?? false }
}

func level(_ g: GroupStatus) -> (String, Color) {
    if g.now >= g.fullTemp { return ("過熱", .red) }
    if g.now >= g.startTemp + (g.fullTemp - g.startTemp) * 0.6 { return ("偏熱", .orange) }
    return ("正常", .green)
}

struct Panel: View {
    @ObservedObject var model: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let s = model.status, model.online { content(s) } else { offline }
            Divider()
            HStack {
                Text("全自動，不需要調整").font(.caption).foregroundColor(.secondary)
                Spacer()
                Button("關閉圖示") { NSApp.terminate(nil) }.controlSize(.small)
            }
        }
        .padding(16).frame(width: 330)
    }
    var offline: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("背景服務沒有回應", systemImage: "exclamationmark.triangle.fill").foregroundColor(.orange).font(.headline)
            Text("目前無法確認風扇由誰控制。若持續超過一分鐘，請重新執行安裝。").font(.callout).foregroundColor(.secondary)
        }
    }
    @ViewBuilder func content(_ s: Status) -> some View {
        let ok = s.mode == "auto-curve"
        HStack(alignment: .firstTextBaseline) {
            Text("\(Int(s.rpm)) 轉").font(.system(size: 28, weight: .semibold)).monospacedDigit()
            Spacer()
            if ok { Text("目標 \(Int(s.target)) 轉").foregroundColor(.secondary).monospacedDigit() }
        }
        bar((s.rpm - s.minRPM) / (s.maxRPM - s.minRPM), .accentColor)
        Label(s.message, systemImage: ok && !s.emergency ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .foregroundColor(ok && !s.emergency ? .primary : .orange).font(.callout)
        Divider()
        ForEach(s.groups) { g in
            let l = level(g)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(g.name).fontWeight(ok && g.id == s.driver ? .semibold : .regular)
                    Spacer()
                    Text(l.0).font(.caption).foregroundColor(l.1)
                    Text("\(Int(g.now))°C").monospacedDigit().frame(width: 54, alignment: .trailing)
                }
                bar((g.now - 20) / (g.fullTemp - 20), l.1)
                Text("\(Int(g.startTemp))°C 開始加速，\(Int(g.fullTemp))°C 全速" + (g.peak.map { "　最熱點 \(Int($0))°C" } ?? "")).font(.caption).foregroundColor(.secondary)
            }
        }
        Text("CPU、GPU 看平均溫度；最熱點超過 100°C 屬正常，太高會自動全速。").font(.caption).foregroundColor(.secondary)
    }
    func bar(_ v: Double, _ c: Color) -> some View {
        GeometryReader { p in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                Capsule().fill(c).frame(width: p.size.width * min(max(v, 0.02), 1))
            }
        }.frame(height: 5)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = Model()
    let popover = NSPopover()
    var item: NSStatusItem!
    var timer: Timer?

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.imagePosition = .imageLeading
        item.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        popover.behavior = .transient
        let host = NSHostingController(rootView: Panel(model: model))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.refresh() }
        timer?.tolerance = 0.5
    }
    func refresh() {
        DispatchQueue.global(qos: .utility).async {
            let s = fetchStatus()
            DispatchQueue.main.async { self.show(s) }
        }
    }
    func show(_ s: Status?) {
        model.status = s
        let good = model.online && s?.mode == "auto-curve" && s?.emergency == false
        item.button?.image = NSImage(systemSymbolName: good ? "fanblades" : "exclamationmark.triangle",
                                     accessibilityDescription: "風扇控制")
        let cpu = s?.groups.first { $0.id == "cpu" }?.now
        item.button?.title = model.online ? cpu.map { " \(Int($0))°" } ?? "" : ""
        item.button?.toolTip = s?.message ?? "背景服務沒有回應"
    }
    @objc func toggle() {
        guard let b = item.button else { return }
        if popover.isShown { popover.performClose(nil) } else {
            refresh()
            popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
}

/// 預覽圖：FanCtl --snapshot 輸出.png（用假資料畫正常、過熱、離線三種狀態）
@MainActor func snapshot(_ path: String) {
    func make(_ mode: String, _ msg: String, _ t: [Double], _ rpm: Double, _ hot: Bool) -> Model {
        let m = Model()
        let info = [("cpu", "CPU", 60.0, 95.0), ("gpu", "GPU", 60, 95), ("mem", "記憶體", 65, 90), ("ssd", "硬碟（SSD）", 50, 70)]
        m.status = Status(time: Date(), mode: mode, message: msg, rpm: rpm, target: hot ? 4900 : 3120, minRPM: 1000, maxRPM: 4900,
                          driver: "cpu", emergency: hot, groups: zip(info, t).map {
            GroupStatus(id: $0.0, name: $0.1, now: $1, smoothed: $1, peak: $0.0 == "cpu" || $0.0 == "gpu" ? $1 + 14 : nil, startTemp: $0.2, fullTemp: $0.3) })
        return m
    }
    let v = HStack(alignment: .top, spacing: 16) {
        Panel(model: make("auto-curve", "自動控制中，由 CPU 溫度決定", [86, 63, 59, 45], 3098, false)).background(Color(white: 0.17)).cornerRadius(12)
        Panel(model: make("auto-curve", "溫度過高，已強制全速", [101, 88, 70, 56], 4880, true)).background(Color(white: 0.17)).cornerRadius(12)
        Panel(model: Model()).background(Color(white: 0.17)).cornerRadius(12)
    }.padding(16).background(Color(white: 0.08)).environment(\.colorScheme, .dark)
    let r = ImageRenderer(content: v); r.scale = 2
    if let cg = r.cgImage { try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path)) }
}

let app = NSApplication.shared
let args = CommandLine.arguments
if args.count == 3, args[1] == "--snapshot" {
    MainActor.assumeIsolated { snapshot(args[2]) }
} else {
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
