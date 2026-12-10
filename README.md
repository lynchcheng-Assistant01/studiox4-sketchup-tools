# StudioX4 SketchUp 建模外掛

從 SketchUp 的 **擴充功能 → StudioX4 → 主控台 Console** 開啟十款外掛的共用目錄。每款列出用途、本機版號和可用版本。已載入的工具可從 StudioX4 選單啟動。

## 下載與安裝

1. 第一次使用可下載獨立的 [StudioX4 主控台 1.0.0 RBZ](https://github.com/lynchcheng-Assistant01/studiox4-sketchup-tools/releases/download/v2026.12.10/studiox4-console-v1.0.0.rbz)。三個正式發行頁也提供各款的獨立 RBZ。 [建模外掛組 v2026.12.10](https://github.com/lynchcheng-Assistant01/studiox4-sketchup-tools/releases/tag/v2026.12.10) · [面磁磚分割 v1.13.0](https://github.com/lynchcheng-Assistant01/studiox4-face-tiles/releases/tag/v1.13.0) · [X4 Renderer v3.16](https://github.com/lynchcheng-Assistant01/studiox4-render-downloads/releases/tag/v3.16)
2. 從 **擴充功能管理員 → 安裝擴充功能** 選取 RBZ。先存模型，再重新開啟 SketchUp。
3. 由 **擴充功能 → StudioX4 → 主控台 Console** 檢查更新。可逐款安裝、勾選多款安裝，或選 **全選未安裝**。已有新版的工具會顯示 **立即更新**。
4. 出現「已安裝，待重開」後，儲存模型並重新開啟 SketchUp。舊版 **Plugins** 可用 **檢查更新** 取得新版。若舊頁出現 GitHub 403，可從擴充功能管理員安裝一份新版 RBZ 後重開。

| 外掛 | 本批版號 | 適用工作 |
| --- | --- | --- |
| X4 Renderer | 3.16 | 生成渲染圖與預覽材質 ID。 |
| 面磁磚分割 | 1.13.0 | 為地板、牆面與天花放樣，生成整磚、裁切磚與轉角收邊。 |
| 圓角倒角 | 2.6.0 | 為實體的全部或部分稜線製作圓角、倒角。 |
| 格柵／百葉 | 2.5.0 | 依面的邊界和開口，生成指定方向、寬深與傾角的葉片。 |
| 線轉管 | 1.5.0 | 將選取的路徑轉成指定截面的管件，處理轉角與分岔。 |
| X4 Shell | 1.1.2 | 預覽曲面加厚並建立獨立殼體。 |
| X4 Slicer | 1.1.0 | 預覽肋板組裝，匯出排料 DXF、PNG 或接點清單 CSV。 |
| X4 Bezier Line | 1.1.1 | 繪製 Bézier 曲線、放樣與邊界蒙皮。 |
| X4 Material Replacer | 1.1.1 | 替換模型材質及獨立調整貼圖投影。 |
| X4 Solid Inspector | 1.1.2 | 檢查群組或元件，定位實體拓樸問題並修補指定開口。 |

工具列入口、三個發行管道與建置方式見 [外掛目錄說明](docs/unified-catalog.md)。

## 歷史紀錄

[前一版四款更新中心與發布紀錄](docs/update-center.md)

[面磁磚分割的原始碼與歷次獨立版本](https://github.com/lynchcheng-Assistant01/studiox4-face-tiles)

[前一批 Windows 模擬驗收、五層測試模型及大型場景結果](docs/windows-simulation/README.md)

[四款正式版評分、修正與原生驗證](docs/quality-2026-12-01.md) · [百葉使用與測試](extensions/louvres/README.md)

[四款十輪改進總表、量測與版本紀錄](docs/2026-12-01.md) · [圓角 v2.3.0 驗證](docs/fillet.md) · [線轉管 v1.2.0 驗證](docs/tubes.md)
