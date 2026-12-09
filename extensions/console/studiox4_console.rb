# frozen_string_literal: true

require 'sketchup.rb'
require 'extensions.rb'

module StudioX4
  module ConsoleLauncher
    unless file_loaded?(__FILE__)
      extension = SketchupExtension.new('StudioX4 外掛主控台', 'studiox4_console/main')
      extension.creator = 'StudioX4 乘四建築師事務所'
      extension.description = '從同一個頁面啟動、安裝與更新 StudioX4 外掛。'
      extension.version = '1.0.0'
      Sketchup.register_extension(extension, true)
      file_loaded(__FILE__)
    end
  end
end
