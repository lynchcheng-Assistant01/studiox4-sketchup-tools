# X4 格柵／百葉 v2.4.0

選取 SketchUp 中一個或多個面，由「擴充功能 → StudioX4 → 格柵/百葉…」生成葉片。水平、垂直與自訂方向均支援平直和傾斜葉片。葉片會依外輪廓收邊，並保留面上的洞口。

| 設定 | 說明 |
|---|---|
| 格柵面寬、深度、淨間隔 | 預設分別是 20、40、20 mm。間隔低於 0.05 mm 時，各列以獨立群組保留。 |
| 葉片傾角、起始面 | 傾角可設 −85° 至 85°。可選擇從面的前面、中間或背面起算。 |
| 排列對齊 | 剩餘高度可留在末端、平均分配，或留在起點。 |

共用元件的編輯範圍會影響多個實例。要只改一個實例，先將該實例及共用的上層設為唯一。一次「復原」可撤銷整批生成。若一個面的高度排不下一整列，完成視窗會列出該面。

## 在 SketchUp 裡更新

只安裝格柵／百葉也可開啟「擴充功能 → StudioX4 → 檢查外掛更新…」。想加裝其他 X4 外掛時，按該列的「安裝」。若找到較新版本，查看發行說明、按「立即更新」，完成後儲存模型並重啟 SketchUp。

## 幾何與效能

每列由外輪廓、洞口和葉片截面共同決定。程式在輪廓或截面斜率改變的高度分段建殼，保留正確的洞口、斜面與尖端。相切處會分成各自封閉的實體，避免同一條邊有四個接面。接近 SketchUp 併點精度的細節會建在等比例群組中，群組在模型中的尺寸仍是指定值。

超過 2,000 列或輪廓複雜時會先提示。單批上限為 20,000 列與 300,000 個葉片面。使用者可在寫入前取消。寫入中途失敗時整批回復。

## 驗證

在 SketchUp 中建立沒有任何實體的空白未儲存模型，由 Ruby Console 載入下列測試檔。測試會在此模型建立及清理測試幾何。

```ruby
folder = UI.select_directory(title: '選擇 extensions/louvres 資料夾')
load File.join(folder, 'test_louvres.rb')
load File.join(folder, 'test_louvres_quality.rb')
model = Sketchup.active_model
puts JSON.pretty_generate(X4LV01.run(model))
puts JSON.pretty_generate(X4LV01.benchmark(model, iterations: 5))
puts JSON.pretty_generate(X4LouvresQuality.run(model))
```

在此資料夾執行 `ruby test_section_mesh.rb` 和 `ruby test_louvres_logic.rb` 可重跑幾何演算法與輸入測試。2026-12-01 的正式版驗證包含環形 90 列、正負傾角、孔洞、切線尖點、巢狀編輯、寫入失敗與復原。
