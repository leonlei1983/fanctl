// 控制規則測試（不碰硬體）。
import Foundation
var failed = 0, passed = 0
func check(_ ok: Bool, _ name: String) { if ok { passed += 1 } else { failed += 1; print("❌ \(name)") } }
func fresh() -> Controller { Controller(minRPM: 1000, maxRPM: 4900) }
let cool = ["cpu": 50.0, "gpu": 45, "mem": 45, "ssd": 40]
func with(_ c: [String: Double]) -> [String: Double] { cool.merging(c) { $1 } }
func settle(_ c: inout Controller, _ t: [String: Double], _ n: Int = 200) -> Decision {
    var d = c.step(temps: t, current: 1000, dt: 2)!
    for _ in 0..<n { d = c.step(temps: t, current: 1000, dt: 2)! }
    return d
}
var c = fresh(); check(settle(&c, cool).target == 1000, "低溫維持最低轉速")
c = fresh(); check(abs(settle(&c, with(["cpu": 85])).target - 3145) < 5, "CPU 平均 85 度約 3145 轉")
c = fresh(); var d = settle(&c, with(["ssd": 70])); check(d.target == 4900 && d.driver == "ssd", "硬碟過熱由硬碟決定")
c = fresh(); d = settle(&c, with(["cpu": 75, "gpu": 90])); check(d.driver == "gpu", "取需求最高的一組")
for r in rules {
    check(zip(r.curve, r.curve.dropFirst()).allSatisfy { $0.temp < $1.temp && $0.pct <= $1.pct }, "\(r.id) 曲線遞增")
    check(r.curve.last!.pct == 1 && r.emergency > r.curve.last!.temp, "\(r.id) 緊急門檻高於全速溫度")
}
c = fresh(); _ = settle(&c, cool)
_ = c.step(temps: with(["cpu": 101]), current: 1000, dt: 2); d = c.step(temps: cool, current: 1000, dt: 2)!
check(!d.emergency, "單次尖峰不觸發緊急")
c = fresh(); _ = settle(&c, cool)
for _ in 0..<3 { d = c.step(temps: with(["cpu": 101]), current: 1000, dt: 2)! }
check(d.emergency && d.target == 4900, "連續三次過熱直接全速")
d = c.step(temps: with(["cpu": 94]), current: 4900, dt: 2)!; check(d.emergency, "未降 8 度前維持全速")
d = c.step(temps: with(["cpu": 85]), current: 4900, dt: 2)!; check(!d.emergency && d.target >= 4780, "解除後慢慢降")
func peak(_ avg: Double, _ p: Double, _ n: Int) -> Decision {
    var k = fresh(); var r = k.step(temps: with(["cpu": avg]), peaks: ["cpu": p], current: 1000, dt: 2)!
    for _ in 1..<n { r = k.step(temps: with(["cpu": avg]), peaks: ["cpu": p], current: 1000, dt: 2)! }
    return r
}
check(!peak(79, 106, 200).emergency && peak(79, 106, 200).target < 2700, "轉檔負載（平均 79、最熱點 106）不全速")
check(abs(peak(55, 110, 200).target - 2560) < 5, "單核心很熱時至少中低速")
check(!peak(79, 116, 4).emergency && peak(79, 116, 5).emergency, "最熱點連續 5 次超過 115 才全速")
c = fresh(); check(c.step(temps: ["gpu": 50], current: 1000, dt: 2) != nil, "漏讀一次可容忍")
_ = c.step(temps: ["gpu": 50], current: 1000, dt: 2)
check(c.step(temps: ["gpu": 50], current: 1000, dt: 2) == nil, "連續三次讀不到 CPU 就交還")
check(c.step(temps: cool, current: 1000, dt: 2) != nil, "感測器恢復後繼續控制")
c = fresh(); _ = settle(&c, with(["ssd": 80]))
for _ in 0..<3 { d = c.step(temps: ["cpu": 50, "gpu": 45], current: 4900, dt: 2)! }
check(!d.emergency, "硬碟感測器消失後不會卡在全速")
c = fresh(); for _ in 0..<5 { d = c.step(temps: with(["cpu": 79]), peaks: ["cpu": 116], current: 1000, dt: 2)! }
d = c.step(temps: with(["cpu": 79]), peaks: ["cpu": 112], current: 4900, dt: 2)!; check(d.emergency, "最熱點未降 5 度前維持全速")
d = c.step(temps: with(["cpu": 79]), peaks: ["cpu": 109], current: 4900, dt: 2)!; check(!d.emergency, "最熱點降下來就解除")
c = fresh(); var lo = 9999.0, hi = 0.0
for i in 0..<600 { let x = c.step(temps: with(["cpu": i % 2 == 0 ? 20 : 200]), current: 500, dt: Double(i % 7) * 40)!; lo = min(lo, x.target); hi = max(hi, x.target) }
check(lo >= 1000 && hi <= 4900, "任何輸入都不超出上下限")
print("Tests: \(passed) passed, \(failed) failed"); exit(failed == 0 ? 0 : 1)
