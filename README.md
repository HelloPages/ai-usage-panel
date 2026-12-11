# AI 用量面板

Windows 11 工作列的訂閱用量小工具。用自己的 Codex、Claude Code 或 Antigravity 登入各自的 CLI，就能在工作列看剩餘量，移入看明細，點一下固定。

**公開版 v1.5.0** · [安裝與操作說明](https://hellopages.github.io/ai-usage-panel/) · [下載安裝程式](https://hellopages.github.io/ai-usage-panel/downloads/Install-AIUsagePanel.ps1)

## 安裝

1. 準備 Windows 11、Windows PowerShell 5.1 與 Node.js LTS。
2. 安裝並登入想查看的 CLI。可以只用其中一套。
3. 下載並檢視 `Install-AIUsagePanel.ps1`。在 Windows PowerShell 執行該檔，或把安裝頁上的提示詞貼給桌面 AI。安裝器會核對元件的 SHA-256，再安裝到目前使用者的資料夾。
4. 在工作列右側找小條。空間不足時可減少工作列上顯示的程式。工作列自動隱藏或全螢幕時，小條會跟著收起。

安裝不需要管理員權限。登入 Windows 時會自動啟動。可用 `-NoStartup` 安裝而不新增啟動捷徑，或用 `-Uninstall` 移除已安裝的程式與捷徑。

## 讀取範圍

- 每 10 分鐘透過本機 CLI 查訂閱用量，暫時失敗時降低重試頻率。窄版每 3 秒輪播畫面，這個動作不查帳戶。
- Codex 傳回免費重置券時，明細會以台北時間標示最近一張已知的到期時間。
- 「帳務」可開啟 OpenAI 或 Claude 的官方帳務頁。API 帳務餘額在官方網站查看。
- 用量快取寫入 `%LOCALAPPDATA%\AIUsagePanel\usage.json`。沒有上傳功能。使用者自己登入 CLI，安裝器不收集登入資料。

[維護與驗證](Developer_Manual.md)
