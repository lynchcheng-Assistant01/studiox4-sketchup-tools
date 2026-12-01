# frozen_string_literal: true
# A deliberately narrow substitute for SketchUp extension registration and menus.
# It supplies no Geom classes and never invokes a modeling command.

class Numeric
  def mm
    to_f / 25.4
  end

  def degrees
    to_f * Math::PI / 180.0
  end
end

module WindowsAPIProbe
  extend self
  attr_reader :registered, :requires, :features, :menus, :timers, :messages

  def reset
    @registered = []
    @requires = []
    @features = {}
    @menus = {}
    @timers = []
    @messages = []
  end

  def flush_timers
    timers.shift.call until timers.empty?
  end

  class Menu
    attr_reader :items, :submenus, :name

    def initialize(name)
      @name = name
      @submenus = []
      @items = []
    end

    def add_submenu(name)
      menu = self.class.new(name)
      @submenus << menu
      menu
    end

    def add_item(label, &handler)
      @items << [label, handler]
      @items.length
    end

    def add_separator
      @items << [nil, nil]
    end
  end
  reset
end

module Sketchup
  class ModelObserver; end

  def self.platform
    :platform_win
  end

  def self.require(relative)
    raise "Product used path with extension: #{relative}" unless File.extname(relative).empty?

    WindowsAPIProbe.requires << relative
    path = File.expand_path(relative + '.rb')
    raise LoadError, "Missing extension dependency #{path}" unless File.file?(path)

    Kernel.require(path)
  end

  def self.register_extension(ext, enabled)
    WindowsAPIProbe.registered << [ext, enabled]
    self.require(ext.entry) if enabled
    true
  end
end

class SketchupExtension
  attr_reader :name, :entry
  attr_accessor :version, :creator, :description, :copyright

  def initialize(name, entry)
    @name = name
    @entry = entry
  end
end

module UI
  def self.menu(name)
    WindowsAPIProbe.menus[name] ||= WindowsAPIProbe::Menu.new(name)
  end

  def self.start_timer(_delay, repeating, &block)
    raise 'Unexpected repeating menu timer' if repeating

    WindowsAPIProbe.timers << block
    WindowsAPIProbe.timers.length
  end

  def self.messagebox(text, *_)
    WindowsAPIProbe.messages << text
    1
  end
end

MB_OK = 0

def file_loaded?(path)
  WindowsAPIProbe.features.key?(File.expand_path(path))
end

def file_loaded(path)
  WindowsAPIProbe.features[File.expand_path(path)] = true
end
