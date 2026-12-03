# StudioX4 SketchUp 外掛目錄

第一次使用時，從下方正式發行頁下載表列任一款的 RBZ，用 SketchUp 的擴充功能管理員安裝，儲存模型並重新開啟 SketchUp。從 **擴充功能 → StudioX4 → Plugins** 開啟共用目錄。Renderer 排在第一列。目錄會顯示每款外掛的用途、本機版號及正式發行版號。

- 尚未安裝時，在該列按 **安裝**。需要升級時，按 **立即更新**。
- 可以逐款選擇。出現「已安裝，待重開」後，儲存模型並重新開啟 SketchUp。
- 停用的外掛仍保留停用設定。要使用時，從 Extension Manager 啟用。
- 使用工具列上的 **StudioX4 外掛目錄** 圖示，或按 Renderer 面板頂部的 **檢查更新**，也可開啟同一個目錄。

| 目錄順序 | 外掛 | 本批版號 | 工具列指令 |
|---:|---|---:|---|
| 1 | X4 Renderer | 3.11 | Render、材質 ID 預覽 |
| 2 | X4 面磁磚分割 | 1.12.2 | 面磁磚分割 |
| 3 | X4 圓角倒角 | 2.5.2 | 圓角倒角 |
| 4 | X4 格柵／百葉 | 2.4.2 | 格柵／百葉 |
| 5 | X4 線轉管 | 1.4.2 | 線轉管／型材 |
| 6 | X4 Shell | 1.0.2 | 曲面加厚 |
| 7 | X4 Slicer | 1.0.2 | 組裝預覽、總排料、依原板分檔、依零件分檔 |
| 8 | X4 Bezier Line | 1.0.2 | 建立、編輯曲線 |
| 9 | X4 Material Replacer | 1.0.2 | 點選取代、材質與投影面板 |
| 10 | X4 Solid Inspector | 1.0.2 | 實體檢查 |

macOS 的 SketchUp 2026 及較早版本從 **View → Customize Toolbar** 調整上方的工具列，從 **View → Tool Palettes** 顯示個別浮動工具板。SketchUp 2027 和 Windows 從 **View → Toolbars** 管理工具列。

## 發行下載

| 正式發行 | 安裝包 |
|---|---|
| [建模外掛組 v2026.12.3.2](https://github.com/lynchcheng-Assistant01/studiox4-sketchup-tools/releases/tag/v2026.12.3.2) | 圓角倒角、格柵／百葉、線轉管、Shell、Slicer、Bezier Line、Material Replacer、Solid Inspector |
| [面磁磚分割 v1.12.2](https://github.com/lynchcheng-Assistant01/studiox4-face-tiles/releases/tag/v1.12.2) | 面磁磚分割 |
| [X4 Renderer v3.11](https://github.com/lynchcheng-Assistant01/studiox4-render-downloads/releases/tag/v3.11) | Renderer 的 Mac／Windows 通用 RBZ |

本批以 macOS 的 SketchUp 2027.0.300 驗證目錄、安裝、更新及重開後載入。前版曾以 Wine 的 Windows x64 Ruby 模擬載入、註冊與安裝。Windows 桌面版 SketchUp 的原生視窗與操作尚未實機驗證。

## 接手與建置

Codex 負責工作分派、審查、整合測試及交付。以此儲存庫中的 `extensions/tubes/studiox4_tubes/update_*.rb` 和 `catalog_*.png` 為目錄共用來源。修改後將相同位元組同步到每個獨立 RBZ。

從家族儲存庫執行建置。下例指向本批五款外掛的候選原始碼。`--renderer` 同步 Renderer 的共用檔案。Renderer 隨後從其私有原始碼庫另行建置通用包。

```sh
python3 scripts/build_rbz.py --date 2026-12-03 --output dist \
  --face-tiles ../studiox4-face-tiles --modeling ../Modeling/X4_SketchUp/candidates/2026.12.3.2 \
  --renderer ../SketchUp-OpenAI-Render --sync-updater
```

保留原有三個正式發行管道。家族目錄接收八份 RBZ，磁磚和 Renderer 也透過各自的發行管道供目錄查詢。家族版標籤使用 `v年.月.日`，磁磚版標籤須與檔名版號一致，Renderer 應維持舊版可識別的 `v主版號.次版號`。

Plugins 開啟時讀取家族儲存庫的 `main/catalog/releases.json`。三個 GitHub Releases 上架後，用已核對的十份 RBZ 產生清單，再發布至 `main`。

```sh
python3 scripts/build_release_index.py --family v2026.12.3.2 \
  --tiles v1.12.2 --renderer v3.11 --assets dist
```

發布前逐份對照 RBZ、共用檔案與 SHA-256，並以同一批檔案完成單裝、點擊安裝、舊版更新、重新開啟及工具列測試。發布後重新讀取三個 GitHub 正式發行，確認名稱、版號、大小及校驗值均與交付檔案相符。保留每次原生或模擬平台實測的範圍及結果。

[SketchUp 工具列](https://help.sketchup.com/en/sketchup/toolbars) · [較早 macOS 版的工具列](https://help.sketchup.com/en/mac-os-older-versions)
