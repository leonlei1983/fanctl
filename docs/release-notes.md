Mac mini（Apple Silicon）風扇自動控制。只在 M4 Pro Mac mini、macOS 27.0 實測過，風險自負。

解壓縮後在資料夾內執行：

```
xattr -dr com.apple.quarantine .
sudo ./run.sh install
```

程式沒有 Apple 開發者簽章，所以需要第一行。檔案由 GitHub Actions 從本標籤的原始碼編譯，可用附上的 `.sha256` 核對。
