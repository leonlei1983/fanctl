// 控制規則（純計算，不碰硬體，可單獨測試）：溫度 → 目標轉速。
import Foundation

struct Rule {
    let id: String, name: String
    let prefixes: [String]
    let average: Bool                          // true：看各感測點平均；false：看最熱的一點
    let curve: [(temp: Double, pct: Double)]   // pct：最低轉速到最高轉速之間的比例 0...1
    let emergency: Double                      // 連續 3 次超過就直接全速
    let required: Bool                         // 讀不到就不能安全控制
}

/// 依據（2026-12-23 查）：
/// - Apple 只公布環境溫度 10–35°C，沒有晶片溫度上限或建議轉速。
/// - Notebookcheck 實測 M4 Pro Mac mini：晶片負載時輕易超過 100°C，是 Apple 允許的設計。
/// - 開源 Stats 對 M4 取各核心平均。最熱點滿速也壓不太下來，拿來控制只會一直全速。
/// 曲線的數字仍是我們選的，不是官方值。
let rules: [Rule] = [
    Rule(id: "cpu", name: "CPU", prefixes: ["Tp", "Te"], average: true,
         curve: [(60, 0), (75, 0.25), (85, 0.55), (95, 1)], emergency: 100, required: true),
    Rule(id: "gpu", name: "GPU", prefixes: ["Tg"], average: true,
         curve: [(60, 0), (75, 0.25), (85, 0.55), (95, 1)], emergency: 100, required: true),
    Rule(id: "mem", name: "記憶體", prefixes: ["Tm"], average: false,
         curve: [(65, 0), (80, 0.4), (90, 1)], emergency: 95, required: false),
    Rule(id: "ssd", name: "硬碟（SSD）", prefixes: ["TH0a", "TH0b", "TH0x"], average: false,
         curve: [(50, 0), (60, 0.4), (70, 1)], emergency: 75, required: false),
]
/// 最熱點的保險（只用在看平均的組）：單核心很熱時至少中低速；連續 5 次（約 10 秒）超過上限就全速。
let peakCurve: [(temp: Double, pct: Double)] = [(95, 0), (110, 0.4)]
let peakLimit = 115.0

func interpolate(_ curve: [(temp: Double, pct: Double)], _ t: Double) -> Double {
    guard let first = curve.first, let last = curve.last else { return 1 }
    if t <= first.temp { return first.pct }
    if t >= last.temp { return last.pct }
    for (a, b) in zip(curve, curve.dropFirst()) where t <= b.temp {
        return a.pct + (b.pct - a.pct) * (t - a.temp) / (b.temp - a.temp)
    }
    return last.pct
}

/// 升溫快反應，降溫慢慢放。
func ease(_ old: Double, _ new: Double, _ dt: Double) -> Double {
    old + (new - old) * (1 - exp(-dt / (new > old ? 4.0 : 20.0)))
}

struct Decision {
    var target: Double
    var driver: String      // 由哪一組決定
    var emergency: Bool
    var smoothed: [String: Double]
}

struct Controller {
    let minRPM: Double, maxRPM: Double
    private var smooth: [String: Double] = [:]
    private var smoothPeak: [String: Double] = [:]
    private var hot: [String: Int] = [:]
    private var peakHot: [String: Int] = [:]
    private var emergencyOn: Set<String> = []
    private var target: Double?
    private var missing = 0
    private var absent: [String: Int] = [:]

    init(minRPM: Double, maxRPM: Double) { self.minRPM = minRPM; self.maxRPM = maxRPM }

    /// 回傳 nil：必要的溫度連續讀不到，呼叫端必須把風扇交還系統。
    mutating func step(temps: [String: Double], peaks: [String: Double] = [:], current: Double, dt rawDt: Double) -> Decision? {
        let dt = min(max(rawDt, 0.1), 10)
        if rules.contains(where: { $0.required && temps[$0.id] == nil }) {
            missing += 1
            if missing >= 3 { smooth = [:]; smoothPeak = [:]; hot = [:]; peakHot = [:]; emergencyOn = []; target = nil; return nil }
        } else { missing = 0 }

        var bestPct = -1.0, driver = "cpu"
        for r in rules {
            if let t = temps[r.id] {
                absent[r.id] = 0
                let peak = r.average ? peaks[r.id] ?? t : 0
                smooth[r.id] = ease(smooth[r.id] ?? t, t, dt)
                smoothPeak[r.id] = ease(smoothPeak[r.id] ?? peak, peak, dt)
                peakHot[r.id] = peak >= peakLimit ? (peakHot[r.id] ?? 0) + 1 : 0
                hot[r.id] = t >= r.emergency ? (hot[r.id] ?? 0) + 1 : 0
                if hot[r.id]! >= 3 || peakHot[r.id]! >= 5 { emergencyOn.insert(r.id) }
                if t < r.emergency - 8, peak < peakLimit - 5 { emergencyOn.remove(r.id) }
            } else {
                // 連續讀不到就清掉舊值，不然會一直照消失前的溫度控制
                absent[r.id] = (absent[r.id] ?? 0) + 1
                if absent[r.id]! >= 3 {
                    smooth[r.id] = nil; smoothPeak[r.id] = nil
                    hot[r.id] = nil; peakHot[r.id] = nil; emergencyOn.remove(r.id)
                }
            }
            guard let s = smooth[r.id] else { continue }
            let pct = emergencyOn.contains(r.id) ? 1.01 : max(interpolate(r.curve, s), interpolate(peakCurve, smoothPeak[r.id] ?? 0))
            if pct > bestPct { bestPct = pct; driver = r.id }
        }
        let want = minRPM + (maxRPM - minRPM) * min(max(bestPct, 0), 1)
        let from = min(max(target ?? current, minRPM), maxRPM)
        var next: Double
        if !emergencyOn.isEmpty { next = maxRPM }
        else if want > from { next = min(want, from + 400 * dt) }
        else if from - want < 60 { next = from }            // 小幅下降不動，避免忽大忽小
        else { next = max(want, from - 60 * dt) }
        next = min(max(next, minRPM), maxRPM)
        target = next
        return Decision(target: next, driver: driver, emergency: !emergencyOn.isEmpty, smoothed: smooth)
    }
}
