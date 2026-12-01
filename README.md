# StudioX4 SketchUp 建模外掛

本次發行包括面磁磚分割 v1.11.0、圓角倒角 v2.4.0、格柵／百葉 v2.3.0 和線轉管 v1.3.0。四款可以單獨或合併安裝。安裝後在 SketchUp 的「擴充功能 → StudioX4」選單啟動工具。「關於 StudioX4」會列出已載入的版本。

| 外掛 | 適用工作 |
| --- | --- |
| 面磁磚分割 | 為地板、牆面與天花放樣，生成整磚、裁切磚與轉角收邊。 |
| 圓角倒角 | 為實體的全部或部分稜線製作圓角、倒角。 |
| 格柵／百葉 | 依面的邊界和開口，生成指定方向、寬深與傾角的葉片。 |
| 線轉管 | 將選取的路徑轉成指定截面的管件，處理轉角與分岔。 |

在 [Releases](https://github.com/lynchcheng-Assistant01/studiox4-sketchup-tools/releases) 下載需要的 RBZ。在 SketchUp 的「擴充功能管理員」選擇「安裝擴充功能」，選取下載的 RBZ，儲存工作並重新啟動 SketchUp。每個版本附有改進紀錄和 SHA-256 校驗碼。

## 在 SketchUp 裡更新

1. 開啟 **擴充功能 → StudioX4 → 檢查外掛更新…**。第一次開窗會向 GitHub 查詢，之後可隨時按「檢查更新」。
2. 找到要更新的外掛，查看目前版號、新版與發行說明，按該列的 **立即更新**。每款分開安裝。
3. 顯示「已安裝，待重開」後，可以繼續更新其他款。儲存模型，重新啟動 SketchUp；再次檢查即可核對已載入的版本。

只有舊版的電腦，請先透過擴充功能管理員安裝任一款本次新版並重啟。更新入口會列出同機已載入的 X4 建模外掛，包含其餘仍在舊版的工具。只裝一款時會列出一款，只裝兩款時只列出那兩款，每次可選擇更新其中一款。

[此版更新項目與發布紀錄](docs/update-center.md)

[面磁磚分割的原始碼與歷次獨立版本](https://github.com/lynchcheng-Assistant01/studiox4-face-tiles)

[Windows 模擬驗收、五層測試模型及大型場景結果](docs/windows-simulation/README.md)

[四款正式版評分、修正與原生驗證](docs/quality-2026-12-01.md) · [百葉使用與測試](extensions/louvres/README.md)

[前次四款十輪改進總表、量測與版本紀錄](docs/2026-12-01.md) · [圓角 v2.3.0 驗證](docs/fillet.md) · [線轉管 v1.2.0 驗證](docs/tubes.md)

## 重建本次安裝包

使用 Python 3.8 或更新版本，在這個版本標籤的原始碼目錄執行以下指令。若要一起建置面磁磚，將它的 v1.11.0 來源放在相鄰的 `studiox4-face-tiles` 資料夾。

```sh
python3 scripts/build_rbz.py --date 2026-12-02 --output dist --face-tiles ../studiox4-face-tiles
```

省略 `--face-tiles` 可只建置此儲存庫內的三款。公開版本的四份 RBZ 使用同一份更新元件。建置時會核對各份來源；維護更新元件時可使用 `--sync-updater` 同步後再建置。
