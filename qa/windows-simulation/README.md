# 複雜場景模擬測試程式

[完整測試包](https://github.com/lynchcheng-Assistant01/studiox4-sketchup-tools/releases/tag/qa-windows-simulation-2026-12-01) 含正式 RBZ、測試前後的五層模型、空白回歸副本、四款外掛的回歸測試、世界座標資料，以及可直接執行的 Windows Ruby 平台測試。此資料夾收錄本次新增的整合測試與驗算程式。

| 檔案 | 用途 |
|---|---|
| `scene.rb` | 建立有中庭、屋頂及四組指定來源的模型，執行四款工具、量測產物、核對背景及單步復原。 |
| `windows_events.rb` | 在指定的合成模型副本重播 7 種按鍵與右鍵回呼，驗證沒有重複建模。 |
| `export_geometry.rb` | 從 SketchUp 讀回已標註的四組成果，按實例變換匯出世界座標與有方向的面環。 |
| `mesh_audit.rb` | 由另一個 Windows Ruby 程序獨立檢查閉殼、面向、體積及缺面負例。 |
| `windows/` | 驗證正式 RBZ 的 Windows 路徑解壓、重裝、可選前版升級、註冊／選單介面替身及純 Ruby 計算。 |

[驗收報告與適用範圍](../../docs/windows-simulation/README.md)
