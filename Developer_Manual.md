# 維護與驗證

## 組成

- `docs/downloads/AIUsagePanel.ps1` 是 Windows PowerShell 5.1 的 WPF 視窗。工作列透過 UI Automation 量測安全空隙。空隙不足時收起。既有 Win32 視窗層級檢查讓工作列切換選單後仍可看見小條。
- `docs/downloads/collect.mjs` 透過 Node.js 呼叫同裝置的 CLI。Codex 使用 App Server 的 `account/rateLimits/read`。Windows 上原本路徑找不到 Codex 時，讀取目前已安裝的 Codex 應用程式位置，再唯讀查詢一次。小條在來源故障時以「—」標示。Claude Code 和 Antigravity 使用 `/usage`，接受無模型輪次的結果。
- `docs/downloads/Install-AIUsagePanel.ps1` 確認元件 SHA-256，再安裝到 `%LOCALAPPDATA%\Programs\AIUsagePanel\versions`。透過目前使用者啟動捷徑開啟。移除安裝時保留本機用量快取。
- GitHub Pages 從 `main` 的 `docs` 提供靜態分享頁與安裝檔。

## 發布檢查

1. 檢查 PowerShell 語法與 `node --check collect.mjs`。
2. 在隔離安裝目錄執行安裝、重複安裝與移除。使用 `-NoStart -NoStartup` 進行無捷徑的離線檔案驗證。
3. 跑安裝後的 WPF `-Verify`，並讀回已安裝 CLI 的一輪用量查詢。
4. 更新面板、安裝器與網頁的版號，更新安裝器內的元件 SHA-256。核對 GitHub Pages 上下載的實際檔案雜湊。
5. 公開檔只保留程式、文件與示意圖文。不要提交執行快取、使用者資料、真實帳務畫面、瀏覽器設定檔或任何金鑰。
