# ============================================================================
#  X4格柵/百葉系統 (StudioX4 Louvres & Screens)
#  © 2026 StudioX4 乘四建築師事務所 — https://www.studiox4.com
#  作者：程禮譽 Lynch Cheng / StudioX4
#  本外掛與其產生的幾何均帶有 StudioX4 數位戳印（屬性字典 "StudioX4"）。
#  未經授權不得移除本標示或散布修改版本。
# ============================================================================
#
# 選一個面 → 長出格柵／百葉。方向可水平、垂直或任意角度；
# 葉片端部跟著面的真實形狀收邊（選圓形就收成圓形）。
#
# ⚠ Extension Warehouse 技術要求：**root .rb 只能註冊外掛，不可以載入任何程式**。
#   共用層（studiox4_shared）由 main.rb 載入，這樣外掛被停用時完全不會載入。
require 'sketchup.rb'
require 'extensions.rb'

module StudioX4
  module Louvres
    unless defined?(@loaded) && @loaded
      ROOT = File.join(File.dirname(__FILE__), 'studiox4_louvres')
      ext = SketchupExtension.new('X4格柵/百葉系統', File.join(ROOT, 'main'))
      ext.description = '選取一個或多個面生成 3D 格柵或百葉。' \
                        '可設定方向、面寬、深度、間隔、傾角、起始面和排列對齊。' \
                        '平葉片與傾斜葉片均依面輪廓收邊，遇到開口會自動斷開。' \
                        '產生的群組帶 StudioX4 數位戳印。https://www.studiox4.com'
      ext.version   = '2.4.1'
      ext.creator   = 'StudioX4 乘四建築師事務所（www.studiox4.com）'
      ext.copyright = '© 2026 StudioX4 — https://www.studiox4.com'
      Sketchup.register_extension(ext, true)
      @loaded = true
    end
  end
end
