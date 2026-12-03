# StudioX4 SketchUp 建模外掛

StudioX4 外掛目錄在 SketchUp 內列出十款外掛，X4 Renderer 排第一。每列顯示用途、本機版號及正式發行版號，可逐款啟動、安裝或更新。

## 下載與安裝

1. 從三個正式發行頁中選一款，下載它的 `.rbz`。[建模外掛組 v2026.12.3.2](https://github.com/lynchcheng-Assistant01/studiox4-sketchup-tools/releases/tag/v2026.12.3.2) · [面磁磚分割 v1.12.2](https://github.com/lynchcheng-Assistant01/studiox4-face-tiles/releases/tag/v1.12.2) · [X4 Renderer v3.11](https://github.com/lynchcheng-Assistant01/studiox4-render-downloads/releases/tag/v3.11)
2. 第一次用 SketchUp 的 **擴充功能管理員 → 安裝擴充功能** 安裝下載的 RBZ，儲存模型並重新開啟 SketchUp。
3. 從 **擴充功能 → StudioX4 → Plugins** 或 **StudioX4 外掛目錄** 工具列圖示開啟目錄。Renderer 面板頂部的 **檢查更新** 也會開啟同一個目錄。
4. 對想加裝的外掛按 **安裝**。已載入且有新版的外掛會顯示 **立即更新**。看到「已安裝，待重開」後，儲存模型、關閉並重新開啟 SketchUp。

舊更新頁若出現 GitHub 403，可先使用擴充功能管理員安裝任一新版 RBZ 並重開 SketchUp。已停用的外掛會保留停用設定，可從擴充功能管理員啟用。

| 外掛 | 本批版號 | 適用工作 |
| --- | --- | --- |
| X4 Renderer | 3.11 | 生成渲染圖與預覽材質 ID。 |
| 面磁磚分割 | 1.12.2 | 為地板、牆面與天花放樣，生成整磚、裁切磚與轉角收邊。 |
| 圓角倒角 | 2.5.2 | 為實體的全部或部分稜線製作圓角、倒角。 |
| 格柵／百葉 | 2.4.2 | 依面的邊界和開口，生成指定方向、寬深與傾角的葉片。 |
| 線轉管 | 1.4.2 | 將選取的路徑轉成指定截面的管件，處理轉角與分岔。 |
| X4 Shell | 1.0.2 | 預覽曲面加厚並建立獨立實體。 |
| X4 Slicer | 1.0.2 | 預覽肋板組裝並匯出排料或分件 DXF。 |
| X4 Bezier Line | 1.0.2 | 繪製 Bézier 曲線和編輯控制點。 |
| X4 Material Replacer | 1.0.2 | 替換模型材質並調整貼圖投影。 |
| X4 Solid Inspector | 1.0.2 | 檢查群組或元件的實體拓樸、定位問題並修補缺面。 |

已安裝的工具可直接從 **擴充功能 → StudioX4 → Plugins** 啟動。十款外掛的指令也可加入自訂工具列。

## 驗證範圍

本批以 macOS 的 SketchUp 2027.0.300 驗證目錄、安裝、更新及重開後載入。前版曾以 Wine 的 Windows x64 Ruby 模擬載入、註冊與安裝。Windows 桌面版 SketchUp 的原生視窗與操作尚未實機驗證。[工具列、發行管道及建置方式](docs/unified-catalog.md)

## 歷史紀錄

[前一版四款更新中心與發布紀錄](docs/update-center.md)

[面磁磚分割的原始碼與歷次獨立版本](https://github.com/lynchcheng-Assistant01/studiox4-face-tiles)

[前一批 Windows 模擬驗收、五層測試模型及大型場景結果](docs/windows-simulation/README.md)

[四款正式版評分、修正與原生驗證](docs/quality-2026-12-01.md) · [百葉使用與測試](extensions/louvres/README.md)

[四款十輪改進總表、量測與版本紀錄](docs/2026-12-01.md) · [圓角 v2.3.0 驗證](docs/fillet.md) · [線轉管 v1.2.0 驗證](docs/tubes.md)
