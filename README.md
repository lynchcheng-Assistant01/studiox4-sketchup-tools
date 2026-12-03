# StudioX4 SketchUp 建模外掛

StudioX4 外掛目錄在 SketchUp 內列出十款外掛，X4 Renderer 排第一。每列顯示用途、本機版號及正式發行版號，可逐款安裝或更新。

## 下載與安裝

1. 從三個正式發行頁中選一款，下載它的 `.rbz`。[建模外掛組 v2026.12.3](https://github.com/lynchcheng-Assistant01/studiox4-sketchup-tools/releases/tag/v2026.12.3) · [面磁磚分割 v1.12.1](https://github.com/lynchcheng-Assistant01/studiox4-face-tiles/releases/tag/v1.12.1) · [X4 Renderer v3.10](https://github.com/lynchcheng-Assistant01/studiox4-render-downloads/releases/tag/v3.10)
2. 第一次用 SketchUp 的 **擴充功能管理員 → 安裝擴充功能** 安裝下載的 RBZ，儲存模型並重新開啟 SketchUp。
3. 從 **擴充功能 → StudioX4 → 檢查外掛更新…** 或 **StudioX4 外掛目錄** 工具列圖示開啟目錄。Renderer 面板頂部的 **檢查更新** 也會開啟同一個目錄。
4. 對想加裝的外掛按 **安裝**。已載入且有新版的外掛會顯示 **立即更新**。看到「已安裝，待重開」後，儲存模型、關閉並重新開啟 SketchUp。

手上已有舊版更新中心時，可先更新其中一款並重開 SketchUp。已停用的外掛會保留停用設定，可從擴充功能管理員啟用。

| 外掛 | 本批版號 | 適用工作 |
| --- | --- | --- |
| X4 Renderer | 3.10 | 生成渲染圖與預覽材質 ID。 |
| 面磁磚分割 | 1.12.1 | 為地板、牆面與天花放樣，生成整磚、裁切磚與轉角收邊。 |
| 圓角倒角 | 2.5.1 | 為實體的全部或部分稜線製作圓角、倒角。 |
| 格柵／百葉 | 2.4.1 | 依面的邊界和開口，生成指定方向、寬深與傾角的葉片。 |
| 線轉管 | 1.4.1 | 將選取的路徑轉成指定截面的管件，處理轉角與分岔。 |
| X4 Shell | 1.0.1 | 預覽曲面加厚並建立獨立實體。 |
| X4 Slicer | 1.0.1 | 預覽肋板組裝並匯出排料或分件 DXF。 |
| X4 Bezier Line | 1.0.1 | 繪製 Bézier 曲線和編輯控制點。 |
| X4 Material Replacer | 1.0.1 | 替換模型材質並調整貼圖投影。 |
| X4 Solid Inspector | 1.0.1 | 檢查群組或元件的實體拓樸、定位問題並修補缺面。 |

面磁磚、圓角、百葉和線轉管的啟動指令在 **StudioX4**。Renderer 使用 **StudioX4 Render**，其餘五款以外掛名稱在 **擴充功能** 選單顯示。各項指令都有可加入自訂工具列的圖示。

## 驗證範圍

在 macOS 的 SketchUp 2026.1.257 實測目錄、安裝、更新及重開後載入。Windows 以 Wine 的 Windows x64 Ruby 搭配 SketchUp API 模擬驗證，涵蓋載入、註冊與安裝流程。Windows 桌面版 SketchUp 的原生視窗與操作尚未實機驗證。[工具列、發行管道及建置方式](docs/unified-catalog.md)

## 歷史紀錄

[前一版四款更新中心與發布紀錄](docs/update-center.md)

[面磁磚分割的原始碼與歷次獨立版本](https://github.com/lynchcheng-Assistant01/studiox4-face-tiles)

[前一批 Windows 模擬驗收、五層測試模型及大型場景結果](docs/windows-simulation/README.md)

[四款正式版評分、修正與原生驗證](docs/quality-2026-12-01.md) · [百葉使用與測試](extensions/louvres/README.md)

[四款十輪改進總表、量測與版本紀錄](docs/2026-12-01.md) · [圓角 v2.3.0 驗證](docs/fillet.md) · [線轉管 v1.2.0 驗證](docs/tubes.md)
