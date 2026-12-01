# ============================================================================
#  X4線轉管系統 (StudioX4 Lines to Tube)
#  © 2026 StudioX4 乘四建築師事務所 — https://www.studiox4.com
#  作者：程禮譽 Lynch Cheng / StudioX4
#  本外掛與其產生的幾何均帶有 StudioX4 數位戳印（屬性字典 "StudioX4"）。
#  未經授權不得移除本標示或散布修改版本。
# ============================================================================
#
# 選任意線條 → 變成管件／型材。圓形給 MEP 管線，方形／矩形給格柵、屏風、帷幕骨架。
#
# ⚠ Extension Warehouse 技術要求：**root .rb 只能註冊外掛，不可以載入任何程式**。
require 'sketchup.rb'
require 'extensions.rb'

module StudioX4
  module Tubes
    unless defined?(@loaded) && @loaded
      ROOT = File.join(File.dirname(__FILE__), 'studiox4_tubes')
      ext = SketchupExtension.new('X4線轉管系統', File.join(ROOT, 'main'))
      ext.description = '選任意線條（直線、曲線、交叉、網狀都可以）一鍵變成管件或型材。' \
                        '圓形斷面做水電管線 MEP 示意；方形／矩形做格柵、屏風、帷幕外牆骨架。' \
                        '轉角可斜接，三條以上交會可選擇加節點。' \
                        '有自動接頭、只做斜接、只保留直通三種模式。' \
                        '斷面可沿路徑平行移送或鎖垂直，支援封口和保留開口。' \
                        '產生的群組帶 StudioX4 數位戳印。https://www.studiox4.com'
      ext.version   = '1.3.0'
      ext.creator   = 'StudioX4 乘四建築師事務所（www.studiox4.com）'
      ext.copyright = '© 2026 StudioX4 — https://www.studiox4.com'
      Sketchup.register_extension(ext, true)
      @loaded = true
    end
  end
end
