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

    def loops
      []
    end

    def normal
      Geom::Vector3d.new(0, 0, 1)
    end
  end

  class Group
    attr_reader :parent

    def initialize(parent, attributes)
      @parent, @attributes = parent, attributes
    end

    def get_attribute(_dictionary, key)
      @attributes[key]
    end
  end
end

module Geom
  Vector3d = Struct.new(:x, :y, :z) do
    def %(other)
      x * other.x + y * other.y + z * other.z
    end

    def *(other)
      self.class.new(y * other.z - z * other.y, z * other.x - x * other.z, x * other.y - y * other.x)
    end

    def length
      Math.sqrt(self % self)
    end

    def to_a
      [x, y, z]
    end
  end

  Point3d = Struct.new(:x, :y, :z) do
    def -(other)
      Vector3d.new(x - other.x, y - other.y, z - other.z)
    end

    def project_to_plane(plane)
      a, b, c, d = plane
      distance = (a * x + b * y + c * z + d) / (a * a + b * b + c * c)
      self.class.new(x - a * distance, y - b * distance, z - c * distance)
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

  def self.stamp_model!(model, tool, version)
    model.set_attribute('StudioX4', 'tool', tool)
    model.set_attribute('StudioX4', 'version', version)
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
  Vertex = Struct.new(:position)
  FrameEdge = Struct.new(:start, :end) do
    def length
      (self.end.position - start.position).length
    end
  end
  FrameLoop = Struct.new(:edges, :vertices)
  FrameBounds = Struct.new(:center)
  PlanarFace = Struct.new(:normal, :plane, :bounds, :outer_loop, :loops)

  class FaceSelection < Array
    def add(items)
      concat(Array(items))
    end
  end

  OutputGroup = Struct.new(:name, :entities, :attributes) do
    def set_attribute(dictionary, key, value)
      attributes[[dictionary, key]] = value
    end
  end

  class TransactionModel
    attr_reader :commits, :aborts, :groups
    attr_accessor :edit_transform

    def initialize
      @commits = 0
      @aborts = 0
      @groups = 0
      @edit_transform = [1.0]
      @attributes = {}
    end

    def active_path; nil; end

    def active_entities
      self
    end

    def parent
      self
    end

    def add_group
      @groups += 1
      OutputGroup.new(nil, [], {})
    end

    def set_attribute(dictionary, key, value)
      @attributes[[dictionary, key]] = value
    end

    def get_attribute(dictionary, key)
      @attributes[[dictionary, key]]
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
    ['20 mm²', '', Float::INFINITY, Float::NAN, 0.49, 10_001].each do |value|
      error = assert_raises(ArgumentError) { LV.sanitize(width: value) }
      assert_includes error.message, '面寬'
    end
  end

  def test_copied_metric_dimensions_and_degree_labels_preserve_the_section
    plain = LV.sanitize(width: 25, depth: 40, gap: 17.5, tilt: -30, dir: :custom, dir_deg: 12.5)
    copied = LV.sanitize(width: '２５㎜', depth: '4 cm', gap: '0.0175 m', tilt: '−３０°', dir: :custom, dir_deg: '12.5 度')
    assert_equal plain, copied
    assert_equal LV.blade_section(plain), LV.blade_section(copied)
    assert_raises(ArgumentError) { LV.sanitize(tilt: '30 mm') }
    assert_raises(ArgumentError) { LV.sanitize(width: '20°') }
  end

  def test_accepts_decimal_values_and_normalizes_custom_angles
    opts = LV.sanitize(width: '20.5', depth: 10_000, gap: 0, tilt: -85, dir: :custom, dir_deg: '-15.5')
    assert_equal [20.5, 10_000.0, 0.0, -85.0, 164.5],
                 opts.values_at(:width_mm, :depth_mm, :gap_mm, :tilt, :dir_deg)
    assert_raises(ArgumentError) { LV.sanitize(dir: :custom, dir_deg: 'foo') }
  end

  def test_square_roof_axis_is_repeatable_through_all_outer_loop_orders
    polygon = [[0, 0], [800, 0], [800, 800], [0, 800]]
    frames = [polygon, polygon.reverse].flat_map do |order|
      4.times.map { |offset| LV.frame(roof_face(order.rotate(offset)))[:hh].to_a }
    end
    assert_equal [[1.0, 0.0, 0.0]], frames.uniq
    long = LV.frame(roof_face([[0, 0], [300, 0], [300, 800], [0, 800]].reverse))
    assert_equal [0.0, 1.0, 0.0], long[:hh].to_a
  end

  def roof_face(points)
    vertices = points.map { |x, y| Vertex.new(Geom::Point3d.new(x.mm, y.mm, 0)) }
    edges = vertices.each_index.map { |i| FrameEdge.new(vertices[i], vertices[(i + 1) % vertices.length]) }
    loop = FrameLoop.new(edges, vertices)
    PlanarFace.new(Geom::Vector3d.new(0, 0, 1), [0, 0, 1, 0], FrameBounds.new(Geom::Point3d.new(0, 0, 0)), loop, [loop])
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

  def test_too_short_sources_are_selected_without_committing_an_empty_group
    model = TransactionModel.new
    face = Sketchup::Face.new(model)
    items = FaceSelection.new([face, :unrelated_edge])
    model.define_singleton_method(:selection) { items }
    plan = Struct.new(:rows).new(0)
    values = [LV::DIR_MODES.first.last, 0, 2, 4, 2, 0,
              LV::SIDE_MODES.first.last, LV::ALIGN_MODES.first.last]
    errors = []
    Sketchup.stub(:active_model, model) do
      LV.stub(:face_plan, plan) do
        UI.stub(:inputbox, values) do
          StudioX4.stub(:say_error, ->(_tool, message) { errors << message }) { LV.prompt }
        end
      end
    end
    assert_equal [face], model.selection
    assert_equal [0, 0], [model.commits, model.aborts]
    assert_match(/至少需要 2 cm/, errors.last)
    assert_match(/已選取 1 個面/, errors.last)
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

  def test_pending_host_edit_cannot_write_while_opening_the_undo_operation
    model = TransactionModel.new
    def model.start_operation(*)
      edit_transform[0] = 2.0
      true
    end
    plan = Struct.new(:rows).new(1)
    result = Sketchup.stub(:active_model, model) do
      LV.stub(:face_plan, plan) { LV.generate([Sketchup::Face.new(model)], LV::DEF, true) }
    end

    refute result[:ok]
    assert_equal [0, 0, 1], [model.groups, model.commits, model.aborts]
    assert_match(/模型或來源面已變更/, result[:msg])
  end

  def test_preview_reports_actual_rows_and_returns_to_settings_without_writing
    model = TransactionModel.new
    roof = roof_face([[0, 0], [800, 0], [800, 200], [0, 200]])
    face = Sketchup::Face.new(model)
    %i[normal outer_loop loops bounds plane].each do |name|
      face.define_singleton_method(name) { roof.public_send(name) }
    end
    model.define_singleton_method(:selection) { [face] }
    chosen = [LV::DIR_MODES.first.last, 0, 2, 4, 2, 0,
              LV::SIDE_MODES.first.last, LV::ALIGN_MODES.first.last, '只檢查列數']
    dialogs = [chosen, false]
    defaults = []
    summaries = []
    show_settings = lambda do |_labels, values, *_args|
      defaults << values
      dialogs.shift
    end
    Sketchup.stub(:active_model, model) do
      UI.stub(:inputbox, show_settings) do
        StudioX4.stub(:say, ->(_tool, message) { summaries << message }) { LV.prompt }
      end
    end

    assert_equal [0, 0, 0], [model.groups, model.commits, model.aborts]
    assert_match(/預計 5 列/, summaries.last)
    assert_match(/中心距 4 cm/, summaries.last)
    assert_equal 2, defaults.size
    assert_equal '產生實體', defaults.last.last
  end

  def test_output_keeps_actual_segment_counts_and_exact_dimensions_in_the_model
    model = TransactionModel.new
    plan = Struct.new(:rows).new(2)
    options = { width: 20.1234, depth: 40.5089, gap: 0.0499 }
    result = Sketchup.stub(:active_model, model) do
      LV.stub(:face_plan, plan) do
        LV.stub(:material, nil) do
          LV.stub(:write_face_rows, [3, 299_982]) { LV.generate([Sketchup::Face.new(model)], options, true) }
        end
      end
    end
    assert result[:ok], result[:msg]
    record = result.fetch(:group).attributes
    area_counts = %w[row_count segment_count].map { |key| record[['StudioX4', key]] }
    assert_equal [2, 3], area_counts
    assert_equal [20.1234, 40.5089, 0.0499], %w[width_mm depth_mm gap_mm].map { |key| record[['StudioX4', key]] }
    assert_in_delta 20.1733, record.fetch(['StudioX4', 'pitch_mm']), 1e-8
    assert_in_delta 20.1234, record.fetch(['StudioX4', 'projected_width_mm']), 1e-8
    assert_equal 1, model.commits
  end

  def test_tangent_opening_row_uses_the_original_parts_once_after_the_builder_releases_parent
    loops = [[[0, 0], [1000, 0], [1000, 1000], [0, 1000]], [[500, 500], [700, 700], [500, 900], [300, 700]]]
    section = [[0, 0], [40, 0], [40, 450], [0, 450]]
    mesh = LV::SectionMesh.new(loops)
    row_scans = []
    scan = mesh.method(:row)
    mesh.define_singleton_method(:row) do |position, shape, **options|
      row_scans << position
      scan.call(position, shape, **options)
    end
    plan = LV::FacePlan.new(nil, nil, nil, nil, mesh, 0, 2, 0)
    builder_active = false
    groups = []
    build = lambda do |_entities, _mat, &write|
      builder_active = true
      write.call(nil)
    ensure
      builder_active = false
    end
    group = lambda do |_entities, _mat, _plan, row, polygons, _scale, **settings|
      groups << [row, polygons, settings.fetch(:parts, mesh.parts), builder_active]
    end
    result = LV.stub(:write_batch, build) do
      LV.stub(:write_polygons, nil) do
        LV.stub(:write_group, group) { LV.write_face_rows([], plan, section, 500, nil, false, 1000) }
      end
    end
    expected = LV::SectionMesh.new(loops)
    tangent = expected.row(500, section)

    assert_equal [0, 500], row_scans
    assert_equal [[2, tangent, expected.parts, false]], groups
    assert_operator expected.parts.length, :>, 1
    assert_equal 2, result.first
  end

  def test_selecting_a_tagged_result_with_new_faces_recalls_its_exact_settings
    model = TransactionModel.new
    face = Sketchup::Face.new(model)
    group = Sketchup::Group.new(model, { 'tool' => LV::TOOLNAME, 'direction' => 'custom', 'dir_deg' => 12.34567,
                                         'width_mm' => 21.2345, 'depth_mm' => 40.4321, 'gap_mm' => 0.0499,
                                         'tilt_deg' => -21.125, 'align' => 'center', 'side' => 'middle' })
    model.define_singleton_method(:selection) { [face, group] }
    defaults = []
    dialog = lambda do |_labels, options, *_args|
      defaults.replace(options)
      false
    end
    Sketchup.stub(:active_model, model) { UI.stub(:inputbox, dialog) { LV.prompt } }

    assert_equal LV::DIR_MODES.last.last, defaults[0]
    assert_equal %w[12.34567 2.12345 4.04321 0.00499 -21.125], defaults[1, 5]
    assert_equal [LV::SIDE_MODES[1].last, LV::ALIGN_MODES[1].last], defaults[6, 2]
    assert_equal [0, 0], [model.groups, model.commits]
  end

  def test_preview_opening_fraction_accounts_for_the_tilted_blade_projection
    model = TransactionModel.new
    roof = roof_face([[0, 0], [800, 0], [800, 200], [0, 200]])
    face = Sketchup::Face.new(model)
    %i[normal outer_loop loops bounds plane].each do |name|
      face.define_singleton_method(name) { roof.public_send(name) }
    end
    flat, sloped, closed = Sketchup.stub(:active_model, model) do
      [{}, { tilt: 30 }, { gap: 0 }].map { |options| LV.generate([face], options, true, :preview) }
    end
    assert_in_delta 50.0, flat.fetch(:projected_gap_percent), 1e-8
    expected = 100 * 20.0 / (20 + 20 * Math.sqrt(0.75) + 20)
    assert_in_delta expected, sloped.fetch(:projected_gap_percent), 1e-8
    assert_equal 0.0, closed.fetch(:projected_gap_percent)
    assert_includes LV.preview_text(sloped), '投影空隙 34.9%'
    assert_equal 0, model.groups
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

  def test_bare_centimetres_do_not_change_saved_millimetres_or_angle_units
    options = LV.sanitize({ width: '2.125', depth: '40 mm', gap: 2, tilt: '15°' }, 'cm')
    assert_equal [21.25, 40.0, 20.0, 15.0], options.values_at(:width_mm, :depth_mm, :gap_mm, :tilt)
    assert_equal 2.125, LV.sanitize(width: '2.125')[:width_mm]
  end

  def test_prompt_keeps_last_valid_settings_and_quietly_cancels
    model = TransactionModel.new
    def model.selection; [Sketchup::Face.new(self)]; end
    fields = [LV::DIR_MODES.first.last, 45.0, 2.8, 4.0, 2.0, 0.0, LV::SIDE_MODES.first.last, '從起點排']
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
    assert_equal [2.0, 2.0, 2.0, 2.8], defaults.map { |values| values[2].to_f }
    assert_includes summaries.first, '2 列、3 段'
  ensure
    LV.remove_instance_variable(:@last) if LV.instance_variable_defined?(:@last)
  end
end
