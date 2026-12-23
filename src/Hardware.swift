// 把 SMC 包成「各組最熱溫度」與「風扇設定」。
import Foundation

final class Hardware {
    private var keys: [String: [String]] = [:]
    let minRPM: Double, maxRPM: Double

    init?() {
        guard smc_open() else { return nil }
        var n = 0.0, lo = 0.0, hi = 0.0
        guard smc_read("FNum", &n), n == 1, smc_read("F0Mn", &lo), smc_read("F0Mx", &hi),
              lo >= 500, hi > lo, hi < 10000 else { return nil }   // 只支援單風扇機種
        minRPM = lo; maxRPM = hi
        var c = [CChar](repeating: 0, count: 5)
        for i in 0..<smc_key_count() where smc_key_at(Int32(i), &c) {
            let k = String(cString: c)
            guard k.hasPrefix("T"), smc_is_float(k),
                  let r = rules.first(where: { $0.prefixes.contains { k.hasPrefix($0) } }) else { continue }
            keys[r.id, default: []].append(k)
        }
    }

    /// 每組的控制溫度（平均或最熱點，看規則）與最熱點；明顯不合理的值（關閉中的核心、壞值）不算。
    func temps() -> (value: [String: Double], peak: [String: Double]) {
        var out: [String: Double] = [:], peak: [String: Double] = [:]
        for (id, ks) in keys {
            let v = ks.compactMap { k -> Double? in
                var x = 0.0
                return smc_read(k, &x) && x > 10 && x < 130 ? x : nil
            }
            guard let m = v.max(), let r = rules.first(where: { $0.id == id }) else { continue }
            peak[id] = m
            out[id] = r.average ? v.reduce(0, +) / Double(v.count) : m
        }
        return (out, peak)
    }
    func rpm() -> Double { var v = 0.0; return smc_read("F0Ac", &v) ? v : -1 }
    func target() -> Double { var v = 0.0; return smc_read("F0Tg", &v) ? v : -1 }
    func isManual() -> Bool? { var v = 0.0; return smc_read("F0Md", &v) ? v == 1 : nil }

    /// 切換手動模式、寫入目標。韌體不一定立刻反映，所以寫完要等，最多重試約 3 秒。
    func set(_ rpm: Double, trace: ((String) -> Void)? = nil) -> Bool {
        let want = min(max(rpm, minRPM), maxRPM)
        func retry(_ name: String, _ write: () -> Bool, _ done: () -> Bool) -> Bool {
            for i in 1...15 {
                let accepted = write()
                let code = accepted ? "" : "（錯誤 0x\(String(smc_last_error(), radix: 16))）"
                for _ in 0..<4 { if done() { trace?("\(name)：第 \(i) 次生效"); return true }; usleep(50_000) }
                if i == 1 || i == 15 { trace?("\(name)：第 \(i) 次\(accepted ? "已接受但未反映" : "被拒絕")\(code)，\(raw())") }
            }
            return false
        }
        if isManual() != true,
           !retry("手動模式", { smc_write_u8("F0Md", 1) }, { self.isManual() == true }) { return false }
        return retry("目標轉速", { smc_write_float("F0Tg", Float(want)) }, {
            var back = 0.0
            return smc_read("F0Tg", &back) && abs(back - want) < 50
        }) && isManual() == true
    }
    /// 風扇相關欄位的原始值，診斷用。
    func raw() -> String {
        ["F0Md", "F0Tg", "F0Ac"].map { k in
            var v = 0.0
            return "\(k)=\(smc_read(k, &v) ? String(Int(v)) : "讀不到")"
        }.joined(separator: " ")
    }
    @discardableResult
    func restoreAuto() -> Bool {
        for _ in 0..<15 {
            _ = smc_write_u8("F0Md", 0)
            for _ in 0..<4 { if isManual() == false { return true }; usleep(50_000) }   // 以讀回來的模式為準
        }
        return false
    }
}
