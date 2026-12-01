# Run outside SketchUp with `ruby test_louvres_logic.rb`.
require 'minitest/autorun'

module Sketchup
  def self.require(_path); end
  def self.active_model; end
  class Face
    attr_reader :parent

    def initialize(parent)
      @parent = parent
    end

    def valid?
      true
    end
  end
end

module StudioX4
  def self.gname(*parts)
    parts.compact.join(' ')
  end

  def self.title(*); end
  def self.say_error(*); end
  def self.say(*); end

  def self.done_text(head, *_details)
    head
  end
end

module UI
  def self.inputbox(*); end
end

class Numeric
  def mm
    to_f / 25.4
  end
end

def file_loaded?(_path)
  true
end

require_relative 'studiox4_louvres/section_mesh'
load ENV.fetch('X4_LOUVRES_MAIN', File.join(__dir__, 'studiox4_louvres', 'main.rb'))

class LouvresLogicTest < Minitest::Test
  LV = StudioX4::Louvres

  class TransactionModel
    attr_reader :commits, :aborts

    def initialize
      @commits = 0
      @aborts = 0
    end

    def active_path; nil; end

    def active_entities
      self
    end

    def parent
      self
    end

    def add_group
      Struct.new(:name, :entities).new(nil, [])
    end

    def start_operation(*)
      true
    end

    def commit_operation
      @commits += 1
      true
    end

    def abort_operation
      @aborts += 1
      true
    end
  end

  def test_partial_options_keep_standard_dimensions
    opts = LV.sanitize(dir: :vertical)
    assert_equal [20.0, 40.0, 20.0, 90.0], opts.values_at(:width_mm, :depth_mm, :gap_mm, :dir_deg)
  end

  def test_rejects_invalid_or_nonfinite_dimensions
    ['20 mm', '', Float::INFINITY, Float::NAN, 0.49, 10_001].each do |value|
      error = assert_raises(ArgumentError) { LV.sanitize(width: value) }
      assert_includes error.message, '面寬'
    end
  end

  def test_accepts_decimal_values_and_normalizes_custom_angles
    opts = LV.sanitize(width: '20.5', depth: 10_000, gap: 0, tilt: -85, dir: :custom, dir_deg: '-15.5')
    assert_equal [20.5, 10_000.0, 0.0, -85.0, 164.5],
                 opts.values_at(:width_mm, :depth_mm, :gap_mm, :tilt, :dir_deg)
    assert_raises(ArgumentError) { LV.sanitize(dir: :custom, dir_deg: 'foo') }
  end

  def test_discards_empty_output
    model = TransactionModel.new
    plan = Struct.new(:rows).new(0)
    result = Sketchup.stub(:active_model, model) do
      LV.stub(:face_plan, plan) { LV.generate([Sketchup::Face.new(model)], LV::DEF, true) }
    end
    refute result[:ok]
    assert_includes result[:msg], '沒有產生'
    assert_equal [0, 0], [model.commits, model.aborts]
  end

  def test_oversized_plan_stops_before_mutation
    model = TransactionModel.new
    plan = Struct.new(:rows).new(20_001)
    result = Sketchup.stub(:active_model, model) do
      LV.stub(:face_plan, plan) { LV.generate([Sketchup::Face.new(model)], LV::DEF, true) }
    end
    refute result[:ok]
    assert_includes result[:msg], '20000'
    assert_equal [0, 0], [model.commits, model.aborts]
  end

  def test_rejects_faces_from_another_edit_context
    model = TransactionModel.new
    result = Sketchup.stub(:active_model, model) do
      LV.generate([Sketchup::Face.new(Object.new)], LV::DEF, true)
    end
    refute result[:ok]
    assert_includes result[:msg], '編輯範圍'
    assert_equal [0, 0], [model.commits, model.aborts]
  end

  def test_row_layout_shifts_only_the_remainder
    assert_equal [2, 10], LV.row_layout(10, 85, 20, 40, :start, 0.05)
    assert_equal [2, 17.5], LV.row_layout(10, 85, 20, 40, :center, 0.05)
    assert_equal [2, 25], LV.row_layout(10, 85, 20, 40, :end, 0.05)
    assert_equal [0, 10], LV.row_layout(10, 29.9, 20, 40, :end, 0.05)
    assert_equal [2, 10], LV.row_layout(10, 69.999999, 20, 40, :center, 0.05)
    assert_equal :start, LV.sanitize({})[:align]
    assert_equal :center, LV.sanitize(align: :center)[:align]
  end

  def test_bad_width_remains_editable_and_cancel_does_not_generate
    model = TransactionModel.new
    def model.selection; [Sketchup::Face.new(self)]; end
    responses = 0
    shown = []
    errors = []
    entry = lambda do |_caption, values, *_|
      shown << values.dup
      responses += 1
      responses == 1 ? values.dup.tap { |fields| fields[2] = -1.0 } : false
    end
    Sketchup.stub(:active_model, model) do
      UI.stub(:inputbox, entry) do
        StudioX4.stub(:say_error, ->(_tool, message) { errors << message }) { LV.prompt }
      end
    end
    assert_equal 2, responses
    assert_equal(-1.0, shown.last[2])
    assert_includes errors.first, '面寬'
    assert_equal 0, model.commits
  end

  def test_prompt_keeps_last_valid_settings_and_quietly_cancels
    model = TransactionModel.new
    def model.selection; [Sketchup::Face.new(self)]; end
    fields = [LV::DIR_MODES.first.last, 45.0, 28.0, 40.0, 20.0, 0.0, LV::SIDE_MODES.first.last, '從起點排']
    defaults = []
    dialogs = [fields, fields, fields, false]
    show = lambda do |_labels, current, *_other|
      defaults << current
      dialogs.shift
    end
    errors = []
    summaries = []
    results = [
      { ok: false, msg: '資料有問題' },
      { ok: false, cancelled: true, msg: '使用者取消' },
      { ok: true, rows: 2, blades: 3, pitch_mm: 48.0, blade_h_mm: 28.0 }
    ]
    Sketchup.stub(:active_model, model) do
      UI.stub(:inputbox, show) do
        LV.stub(:generate, ->(*) { results.shift }) do
          StudioX4.stub(:say_error, ->(_tool, message) { errors << message }) do
            StudioX4.stub(:say, ->(_tool, message) { summaries << message }) do
              4.times { LV.prompt }
            end
          end
        end
      end
    end
    assert_equal ['資料有問題'], errors
    assert_equal [20.0, 20.0, 20.0, 28.0], defaults.map { |values| values[2] }
    assert_includes summaries.first, '2 列、3 段'
  ensure
    LV.remove_instance_variable(:@last) if LV.instance_variable_defined?(:@last)
  end
end
