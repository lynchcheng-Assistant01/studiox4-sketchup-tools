# StudioX4 SketchUp 建模外掛

本次發行包括面磁磚分割 v1.10.1、圓角倒角 v2.3.1、格柵／百葉 v2.2.0 和線轉管 v1.2.1。四款可以單獨或合併安裝。安裝後在 SketchUp 的「擴充功能 → StudioX4」選單啟動工具。「關於 StudioX4」會列出已載入的版本。

| 外掛 | 適用工作 |
| --- | --- |
| 面磁磚分割 | 為地板、牆面與天花放樣，生成整磚、裁切磚與轉角收邊。 |
| 圓角倒角 | 為實體的全部或部分稜線製作圓角、倒角。 |
| 格柵／百葉 | 依面的邊界和開口，生成指定方向、寬深與傾角的葉片。 |
| 線轉管 | 將選取的路徑轉成指定截面的管件，處理轉角與分岔。 |

在 [Releases](https://github.com/lynchcheng-Assistant01/studiox4-sketchup-tools/releases) 下載需要的 RBZ。在 SketchUp 的「擴充功能管理員」選擇「安裝擴充功能」，選取下載的 RBZ，儲存工作並重新啟動 SketchUp。每個版本附有改進紀錄和 SHA-256 校驗碼。

[面磁磚分割的原始碼與歷次獨立版本](https://github.com/lynchcheng-Assistant01/studiox4-face-tiles)

[Windows 模擬驗收、五層測試模型及大型場景結果](docs/windows-simulation/README.md)

[四款正式版評分、修正與原生驗證](docs/quality-2026-12-01.md) · [百葉使用與測試](extensions/louvres/README.md)

[前次四款十輪改進總表、量測與版本紀錄](docs/2026-12-01.md) · [圓角 v2.3.0 驗證](docs/fillet.md) · [線轉管 v1.2.0 驗證](docs/tubes.md)

## 重建本次安裝包

使用 Python 3.8 或更新版本，在這個版本標籤的原始碼目錄執行以下指令。若要一起建置面磁磚，將它的 v1.10.1 來源放在相鄰的 `studiox4-face-tiles` 資料夾。

```sh
python3 scripts/build_rbz.py --date 2026-12-01 --output dist --face-tiles ../studiox4-face-tiles
```

省略 `--face-tiles` 可只建置此儲存庫內的三款。發布時已將重建產物與四個安裝包逐一比對。
