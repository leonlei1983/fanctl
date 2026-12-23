# fanctl

Mac mini（Apple Silicon）風扇自動控制：背景服務依溫度調整轉速，選單列圖示顯示狀態。全自動，沒有要調的選項。

**English:** Automatic fan control for the Apple Silicon Mac mini. A root daemon sets fan speed from CPU, GPU, memory and SSD temperatures; a menu bar app shows the status (Traditional Chinese UI). It uses the undocumented AppleSMC interface and replaces macOS's own fan curve while running. Tested only on Mac mini M4 Pro (Mac16,11), macOS 27.0. Use at your own risk.

## 注意
- 使用 Apple 未公開的介面，執行時會取代 macOS 自己的風扇控制，macOS 更新後可能失效。**風險自負。**
- 只在 **M4 Pro Mac mini（Mac16,11）、macOS 27.0** 實測過。其他單風扇 Apple Silicon 機種也許能用；安裝時會先做寫入測試，沒過就不安裝。不支援 Intel 和多風扇機種。
- 不能和其他風扇控制軟體同時使用。只會自動偵測 Macs Fan Control 並讓出控制。

## 安裝
**下載版**：從 Releases 下載 zip 並解壓縮。程式沒有 Apple 開發者簽章，macOS 會擋下，確認來源可信後在資料夾內執行：
```
xattr -dr com.apple.quarantine .
sudo ./run.sh install
```
**自己編譯**（需要 Xcode Command Line Tools）：
```
./run.sh build
./run.sh test
sudo ./run.sh install
```
- 查狀態 `./run.sh status`，看紀錄 `./run.sh logs`
- 移除並交還 macOS：`sudo ./run.sh uninstall`

## 控制規則
由需求最高的一組決定轉速：

| 組別 | 看什麼 | 開始加速 | 全速 | 連續 3 次（約 6 秒）超過就直接全速 |
|---|---|---|---|---|
| CPU、GPU | 平均 | 60°C | 95°C | 100°C |
| 記憶體 | 最熱點 | 65°C | 90°C | 95°C |
| SSD | 最熱點 | 50°C | 70°C | 75°C |

CPU、GPU 的最熱點另有保險：95°C 起逐步提高最低轉速，連續 5 次（約 10 秒）超過 115°C 就全速。

**依據**
- Apple 只公布[環境溫度 10–35°C](https://support.apple.com/en-us/121555)，沒有晶片溫度上限或建議轉速。
- [Notebookcheck](https://www.notebookcheck.net/Apple-Mac-Mini-M4-Pro-review-The-compact-and-frugal-desktop-PC-with-top-performance-and-expensive-upgrades.946883.0.html) 實測 M4 Pro Mac mini：負載時晶片輕易超過 100°C。
- 開源工具 [Stats](https://github.com/exelban/stats) 對 M4 取各核心平均。
- 曲線數字是我們選的，不是官方值。感測器代號沒有官方對照，是依前綴分組；只有 SSD 和系統的 NAND 讀數比對過。

規則在 `src/Control.swift`。

## 安全設計
- 停止服務、讀不到 CPU 或 GPU 溫度、寫入失敗、風扇約 30 秒跟不上目標：交還 macOS，結果寫在紀錄或畫面上。
- 控制迴圈停住 15 秒：監看執行緒嘗試交還，最多 5 秒後結束程式，由 launchd 重新啟動。
- 程式當掉：launchd 約 5 秒後重新啟動，先交還 macOS 再接管。
- 背景服務以 root 執行，但不接受任何外部指令；選單列程式沒有特殊權限，只能讀狀態。不連網。

睡眠喚醒的行為還沒有完整測試。

## 授權
MIT
