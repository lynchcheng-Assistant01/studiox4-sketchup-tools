# StudioX4 SketchUp 外掛目錄

首次使用可安裝獨立的 StudioX4 主控台 RBZ，或安裝一款新版 StudioX4 工具。重開後從 **擴充功能 → StudioX4 → 主控台 Console** 開啟目錄。Renderer 排在第一列。已載入的工具也列在同一個 StudioX4 選單。常用指令可加入對應工具列。

- 未安裝的 GitHub 工具可逐款安裝，也可勾選多款後按 **安裝所選 N 款**。**全選未安裝**會選取可安裝的相容工具，仍可逐款取消。
- 已安裝的工具如有新版，可按 **立即更新**。出現「已安裝，待重開」後，先儲存模型，再重新開啟 SketchUp。批次有失敗時，可重試失敗項目。
- 工具列的 **StudioX4 主控台** 及新版 Renderer 的目錄入口也可開啟同一個面板。從 Extension Warehouse 安裝的套件由 SketchUp 的 Extension Manager 管理更新。

| 外掛 | 本批版號 | 主要指令 |
| --- | --- | --- |
| X4 Renderer | 3.16 | Render、材質 ID 預覽 |
| X4 面磁磚分割 | 1.13.0 | 面磁磚分割 |
| X4 圓角倒角 | 2.6.0 | 圓角倒角 |
| X4 格柵／百葉 | 2.5.0 | 格柵／百葉 |
| X4 線轉管 | 1.5.0 | 線轉管／型材 |
| X4 Shell | 1.1.2 | 曲面加厚 |
| X4 Slicer | 1.1.0 | 切片、組裝預覽、總排料 DXF、接點清單 CSV |
| X4 Bezier Line | 1.1.1 | 建立曲線、編輯曲線、截面放樣、沿導線放樣、邊界蒙皮 |
| X4 Material Replacer | 1.1.1 | 點選取代、材質滴管、UV 預覽 |
| X4 Solid Inspector | 1.1.2 | 實體檢查 |

macOS 的 SketchUp 2026 及較早版本可從 **View → Customize Toolbar** 調整上方工具列，或從 **View → Tool Palettes** 顯示浮動工具板。SketchUp 2027 和 Windows 可從 **View → Toolbars** 管理工具列。 [SketchUp 工具列](https://help.sketchup.com/en/sketchup/toolbars) · [較早 macOS 版的工具列](https://help.sketchup.com/en/mac-os-older-versions)

## 發行下載

| 正式發行 | 安裝包 |
| --- | --- |
| [建模外掛組 v2026.12.10](https://github.com/lynchcheng-Assistant01/studiox4-sketchup-tools/releases/tag/v2026.12.10) | 八款建模工具及獨立主控台 1.0.0 |
| [面磁磚分割 v1.13.0](https://github.com/lynchcheng-Assistant01/studiox4-face-tiles/releases/tag/v1.13.0) | 面磁磚分割 |
| [X4 Renderer v3.16](https://github.com/lynchcheng-Assistant01/studiox4-render-downloads/releases/tag/v3.16) | Renderer 的 Mac／Windows 通用 RBZ |

## 建置與發行索引

共用主控台的來源位於 `extensions/tubes/studiox4_tubes/` 的 `update_*.rb` 和 `catalog` 圖檔。建置會檢查家族工具中的共用檔案是否一致，並將同一組檔案封裝進獨立主控台。

```sh
python3 scripts/build_rbz.py --date 2026-12-07 --output dist
python3 scripts/build_rbz.py --console-only --date 2026-12-07 --output dist
```

主控台讀取 `main/catalog/console-v2.json`，取用失敗時讀取既有的 `main/catalog/releases.json`。v2026.12.4 的 Plugins 仍可從舊索引檢查更新。兩份索引皆列出十款可啟動的工具。獨立主控台可從家族發行頁下載。

三個 GitHub Releases 上架後，將十款工具和獨立主控台的已核對 RBZ 放入同一目錄，以正式發行資料產生兩份索引。

```sh
python3 scripts/build_release_index.py --family v2026.12.10 \
  --tiles v1.13.0 --renderer v3.16 --assets dist \
  --console-output catalog/console-v2.json
```

家族版標籤使用 `v年.月.日`，磁磚版標籤須與檔名版號一致，Renderer 維持 `v主版號.次版號`。索引建置程式會核對 RBZ 檔名、下載網址、大小與 SHA-256。
