# ============================================================================
#  StudioX4 圓角倒角 (StudioX4 Fillet & Chamfer)
#  © 2026 StudioX4 乘四建築師事務所 — https://www.studiox4.com
#  作者：程禮譽 Lynch Cheng / StudioX4
#  本外掛與其產生的幾何均帶有 StudioX4 數位戳印（屬性字典 "StudioX4"）。
#  未經授權不得移除本標示或散布修改版本。
# ============================================================================
#
# 選實體上的邊 → 做 3D 圓角（滾球法）或倒角。可以只選部分邊。
#
# ⚠ Extension Warehouse 技術要求：root .rb 只能註冊外掛，不可載入任何程式。
require 'sketchup.rb'
require 'extensions.rb'

module StudioX4
  module Fillet
    unless defined?(@loaded) && @loaded
      ROOT = File.join(File.dirname(__FILE__), 'studiox4_fillet')
      ext = SketchupExtension.new('X4圓角倒角系統', File.join(ROOT, 'main'))
      ext.description = '在封閉實體上製作 3D 圓角與倒角。可指定稜線，也可選取整個群組或元件。' \
                        '支援帶單位的尺寸輸入、凹邊、部分近似轉角及已選元件實例的個別處理。' \
                        '成功時會驗證封閉性與體積，並在結果上寫入 StudioX4 數位戳印。https://www.studiox4.com'
      ext.version   = '2.4.0'
      ext.creator   = 'StudioX4 乘四建築師事務所（www.studiox4.com）'
      ext.copyright = '© 2026 StudioX4 — https://www.studiox4.com'
      Sketchup.register_extension(ext, true)
      @loaded = true
    end
  end
end
