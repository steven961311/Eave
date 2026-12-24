# Eave

把待辦事項和筆記掛在 MacBook 瀏海下的小工具。點一下瀏海就展開，內容直接和 Apple 的「提醒事項」與「備忘錄」雙向同步。

A small macOS utility that pins your to-dos and notes under the MacBook notch, synced both ways with Apple Reminders and Apple Notes.

## 功能

- **瀏海面板**：滑鼠移到瀏海會微微脹大，點一下展開；再點一次、點面板外面或按 Esc 收合。
- **待辦事項**：連結「提醒事項」裡的一個 list。可以打勾、改名、新增、刪除、設定到期時間與緊急標記；在提醒事項 app 或 iPhone 上的改動也會同步回來。
  - 新增時開頭打 `!` 代表緊急，緊急項目會排在最上面。
  - 句子裡的日期時間會自動辨識成到期時間。
  - 已完成的項目右邊有垃圾桶可以直接刪除。
- **筆記**：連結「備忘錄」裡的一個資料夾，支援 Markdown 即時渲染（標題、粗體、行內程式碼、清單、核取方塊、引用）。筆記列表可以隱藏。
- **沒有瀏海也能用**：外接螢幕和沒有瀏海的 Mac 上，滑鼠碰到螢幕上緣中央時會鼓出一顆跟著滑鼠走的黑色水滴，點下去展開。
- **設定**（面板右上角的按鈕，或面板開著時按 ⌘,）：面板大小、連結的 list 與資料夾、全域快捷鍵（預設 ⌥ Space）、是否顯示未完成數量。

## 系統需求

- macOS 13 Ventura 以上
- Apple Silicon 或 Intel

目前只在 Apple Silicon 的 macOS 上實際測試過；macOS 13 與 Intel Mac 理論上支援，但尚未實測。

## 安裝

1. 到 [Releases](../../releases) 下載最新的 `Eave-x.y.z.dmg`。
2. 打開 dmg，把 Eave 拖進「應用程式」。
3. 第一次開啟時 macOS 會擋下來，因為這個 app 沒有經過 Apple 公證。放行方式二選一：
   - 打開「系統設定 → 隱私權與安全性」，往下找到 Eave 的提示，按「強制打開」。
   - 或在終端機執行：`xattr -dr com.apple.quarantine /Applications/Eave.app`
4. 依照提示允許存取「提醒事項」；第一次切到筆記分頁時，允許 Eave 控制「備忘錄」。

Eave 沒有 Dock 圖示。要結束它，請在設定視窗最下方按「結束 Eave」。

更新版本後，系統可能會重新詢問一次權限。

## 筆記的限制

Apple 沒有開放備忘錄的 API，Eave 是透過 AppleScript 讀寫，所以：

- 在 Eave 寫的筆記在備忘錄裡是純文字，`# 標題`、`**粗體**` 這些符號會原樣顯示。
- 在備忘錄裡用了粗體、清單、checklist、表格、圖片或連結的筆記，在 Eave 只能閱讀，避免寫回時把格式洗掉。
- 備忘錄那邊的改動不是即時的，面板開著時每 4 秒檢查一次。
- 上鎖的筆記讀不到。

## 從原始碼編譯

需要 Xcode 15 以上。

```bash
git clone <這個 repo 的網址>
cd Eave
bash scripts/run.sh       # 編譯並啟動
bash scripts/package.sh   # 產生 dist/ 底下的 dmg 與 zip
```

專案是 Swift Package，也可以直接用 Xcode 打開 `Package.swift`。

## 授權

MIT，見 [LICENSE](LICENSE)。
