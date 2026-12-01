# Windows x64 外掛套件驗證

這組測試從四個正式 RBZ 實際解壓到含中文及空格的全新暫存目錄。它核對每個壓縮包和檔案的 SHA-256、重裝一致性、四款註冊、單一 StudioX4 子選單及延後載入，並執行 16 項純 Ruby 尺寸與數學檢查。SketchUp API 替身的覆蓋限於註冊及選單。模型網格的獨立重算請使用套件中的 `mesh_audit.rb`。

## 執行

將整份測試套件解壓到只含 ASCII 字元的路徑。路徑可以有空格。使用已安裝的 Windows x64 Ruby 3.0 以上版本及隨附的 Zlib、Fiddle 等標準程式庫。

從套件根目錄在 Windows PowerShell 執行。

```powershell
ruby -EUTF-8:UTF-8 .\windows\replay.rb --output .\windows-replay.json
```

在 Wine 可使用已存在的獨立 Windows 前綴及 x64 Ruby。將下列變數換成自己的路徑。此組合以 Wine 11.0 和 Windows Ruby 3.0.7 x64 實跑。

```sh
WINEPREFIX="$X4_TEST_PREFIX" wine "$X4_WINDOWS_RUBY" -EUTF-8:UTF-8 \
  "Z:$(pwd)/windows/replay.rb" --output "Z:$(pwd)/windows-replay.json"
```

預設從同一套件的 `assets/` 讀取四個 RBZ。若另外存放安裝包，用 `--assets DIR` 指定目錄。程式在暫存位置新裝並重裝，完成後清理該次暫存檔。JSON 報告以 `<TEMP>` 代替暫存根路徑。

## 可選的前版升級

已有四個前版 RBZ 的人可另外加入 `--previous DIR`。入口按整個 RBZ 的 SHA-256 辨識檔案，接受原始檔名與改名的副本。必須同時提供四個與清單吻合的封包。

| 外掛 | 可比對的前版 |
|---|---|
| 面磁磚分割 | v1.10.0 |
| 圓角倒角 | v2.3.0 |
| 格柵／百葉 | v2.1.0 |
| 線轉管 | v1.2.0 |

[版本、封包與檔案 SHA 清單](packages.json)同時記錄本次正式版和上述前版。發行套件提供當前四個正式 RBZ；前版路徑由使用者選填。
