# frozen_string_literal: true

require 'minitest/autorun'
require 'minitest/mock'
require_relative 'test_tubes_geometry_fixture'
require_relative 'studiox4_tubes/main'
require_relative 'studiox4_tubes/request'

class TubesNextVersionsTest < Minitest::Test
  Tubes = StudioX4::Tubes
  Fixture = TubesFixture

  def setup
    @model = Sketchup::Model.new
    Sketchup.active_model = @model
    Sketchup.preferences = {}
    Sketchup.preference_writes = []
    UI.inputs = []
    UI.screens = []
    UI.confirm = ->(_) { IDOK }
    StudioX4.messages = []
    Tubes.instance_variable_set(:@last, nil)
  end

  def test_generated_tube_geometry_is_not_recaptured_as_centerlines
    source = Fixture.edge(@model, [0, 0, 0], [600, 0, 0])
    continuation = Fixture.edge(@model, [600, 0, 0], [1200, 0, 0])
    skin_ridge = Fixture.edge(@model, [0, 25, 0], [600, 25, 0])
    generated = Sketchup::Group.new(@model, [skin_ridge])
    generated.set_attribute('StudioX4', 'tool', Tubes::TOOLNAME)
    wrapper = Sketchup::Group.new(@model, [continuation, generated])

    segments = Tubes.collect_segments([source, generated, wrapper])
    assert_equal 2, segments.size
    result = Tubes.build(segments, Tubes.sanitize(shape: :square))
    assert_equal 1, result[:straight]
    assert_in_delta 1200, result[:path_mm]
    assert_in_delta 3_000_000, Fixture.volume_mm3(result), 0.01
    assert_empty Tubes.collect_segments([generated])
  end

  def test_rectangular_miter_baseline_is_a_closed_solid_of_exact_volume
    segments = Fixture.segments(@model, [[[0, 0, 0], [600, 0, 0]], [[600, 600, 0], [600, 0, 0]]])
    result = Tubes.build(segments, Tubes.sanitize(shape: :rect))
    assert_equal [1, 10, 0, 0], result.values_at(:miters, :nfaces, :joints, :expected_boundary)
    assert_in_delta 6_000_000, Fixture.volume_mm3(result), 0.01
    assert_equal [2], Fixture.edge_incidence(result).values.uniq
  end

  def test_mixed_profile_units_build_expected_rectangular_stock
    options = Tubes.sanitize(shape: :rect, size_a: '20 cm', size_b: '2 in')
    assert_equal [200.0, 50.8], options.values_at(:size_a_mm, :size_b_mm)
    assert_equal '20×5.08 cm', Tubes.size_label(options)
    path = Fixture.segments(@model, [[[0, 0, 0], [500, 0, 0]]])
    result = Tubes.build(path, options)
    assert_in_delta 10_160, result[:area_mm2], 0.001
    assert_in_delta 5_080_000, Fixture.volume_mm3(result), 0.001
    assert_equal 25.5, Tubes.sanitize(size_a: '25,5')[:size_a_mm]
    assert_equal [25.5, 100.0], Tubes.sanitize({ size_a: '2,55' }, 'cm').values_at(:size_a_mm, :size_b_mm)
    assert_equal 50.0, Tubes.sanitize(size_a: '5e1')[:size_a_mm]
    assert_raises(ArgumentError) { Tubes.sanitize(size_a: '50mmx') }
  end

  def test_exact_straight_trunk_wins_over_a_near_parallel_branch_in_any_order
    center = [0, 0, 0]
    endpoints = [[1000, 8, 0], [-1000, 0, 0], [1000, 0, 0]]
    options = Tubes.sanitize(shape: :rect, joint: :miter)
    [endpoints, endpoints.rotate(1)].each do |order|
      segments = Fixture.segments(@model, order.map { |point| [center, point] })
      result = Tubes.build(segments, options)
      assert_equal [1, 1, 16, 0], result.values_at(:straight, :miters, :nfaces, :expected_boundary)
      assert_equal [2], Fixture.edge_incidence(result).values.uniq
      length = 2000 + Math.hypot(1000, 8)
      assert_in_delta 5000 * length, Fixture.volume_mm3(result), 0.01
    end
  end

  def test_circle_segments_respect_the_host_weld_tolerance
    error = assert_raises(ArgumentError) { Tubes.sanitize(size_a: 0.1, segs: 96) }
    assert_includes error.message, '最多 12 段'
    assert_includes error.message, '0.00254 cm'
    options = Tubes.sanitize(size_a: 0.1, segs: 12)
    assert_equal 12, options[:segs]
    path = Fixture.segments(@model, [[[0, 0, 0], [100, 0, 0]]])
    result = Tubes.build(path, options)
    assert_equal 14, result[:nfaces]
    assert_equal [2], Fixture.edge_incidence(result).values.uniq
    assert_equal :rect, Tubes.sanitize(shape: :rect, size_a: 0.1, segs: 96)[:shape]
  end

  def test_short_bridge_between_two_branch_nodes_keeps_valid_end_rings
    first = [0, 0, 0]
    second = [0.11, 0, 0]
    paths = [[first, second], [first, [0, 200, 0]], [first, [0, -200, 0]],
             [second, [0.11, 200, 0]], [second, [0.11, -200, 0]]]
    segments = Fixture.segments(@model, paths)
    closed = Tubes.build(segments, Tubes.sanitize(size_a: 0.1, segs: 8))
    assert_equal [5, 2, 2, 110, 0], closed.values_at(:segs_n, :joints, :straight, :nfaces, :expected_boundary)
    assert_empty closed[:bad]
    assert_equal [2], Fixture.edge_incidence(closed).values.uniq
    assert_in_delta 800.11, closed[:path_mm], 0.00001
    section = 4 * 0.05**2 * Math.sin(Math::PI / 4)
    assert_in_delta section * 800.056, Fixture.volume_mm3(closed), 0.000001

    open = Tubes.build(segments, Tubes.sanitize(size_a: 0.1, segs: 8, cap: :open))
    assert_empty open[:caps]
    assert_equal 48, open[:expected_boundary]
    assert_equal 48, Fixture.edge_incidence(open).values.count(1)
  end

  def test_read_only_plan_reports_count_and_open_ends_then_returns_to_dialog
    @model.selection = [Fixture.edge(@model, [0, 0, 0], [500, 0, 0])]
    UI.inputs = [lambda do |_captions, values, *_|
      entered = values.dup
      entered[0] = Tubes::SHAPE_MODES.to_h[:rect]
      entered[1] = '2 in'
      entered[7] = Tubes::CAP_MODES.to_h[:open]
      entered[8] = '預先檢查'
      entered
    end, nil]
    Tubes.prompt

    assert_empty @model.operations
    assert_empty @model.observers
    assert_empty Sketchup.preference_writes
    assert_equal 2, UI.screens.size
    assert_equal '5', UI.screens.first[1][1]
    assert_equal '建立管件', UI.screens.last[1][8]
    assert_includes StudioX4.messages.last, '4 個面'
    assert_includes StudioX4.messages.last, '8 條開口邊'
    assert_includes StudioX4.messages.last, '尚未寫入模型'
  end

  def test_same_model_selection_change_cancels_build_from_either_dialog
    other = Fixture.edge(@model, [0, 100, 0], [100, 100, 0])
    %i[settings face_budget].each do |stage|
      size = stage == :settings ? 1 : 200
      @model.selection = Array.new(size) { |i| Fixture.edge(@model, [i * 100, 0, 0], [(i + 1) * 100, 0, 0]) }
      StudioX4.messages.clear
      UI.inputs = [lambda do |_, defaults, *_|
        @model.selection = [other] if stage == :settings
        defaults
      end]
      UI.confirm = ->(_) { @model.selection = [other]; IDOK }
      Tubes.stub(:build, ->(*) { flunk "#{stage} reused the old selection" }) { Tubes.prompt }

      assert_includes StudioX4.messages.last, '選取已變更'
      assert_equal [other], @model.selection
      assert_empty @model.observers
      assert_empty @model.operations
    end
  end

  def test_committed_profile_options_survive_restart_and_cancel_does_not_change_them
    @model.selection = [Fixture.edge(@model, [0, 0, 0], [500, 0, 0])]
    UI.inputs = [lambda do |_, defaults, *_|
      defaults.dup.tap do |values|
        values[0] = Tubes::SHAPE_MODES.to_h[:rect]
        values[1] = '2 in'
        values[2] = '10 cm'
        values[3] = 15
        values[7] = Tubes::CAP_MODES.to_h[:open]
      end
    end]
    writer = ->(_, geometry, options, request) { Fixture.completed_result(geometry, options, request) }
    Tubes.stub(:write_result, writer) { Tubes.prompt }
    assert_equal 1, Sketchup.preference_writes.size
    stored = Sketchup.preferences.dup

    Tubes.instance_variable_set(:@last, nil)
    UI.inputs = [nil]
    Tubes.prompt
    defaults = UI.screens.last[1]
    assert_equal ['5.08', '10', 15.0], defaults[1..3]
    assert_equal Tubes::CAP_MODES.to_h[:open], defaults[7]
    assert_equal stored, Sketchup.preferences
    assert_equal 1, Sketchup.preference_writes.size

    saved_key = Sketchup.preference_writes.first[0]
    Sketchup.preferences[saved_key] = '[]'
    Tubes.instance_variable_set(:@last, nil)
    Tubes.prompt
    assert_equal '5', UI.screens.last[1][1]
    assert_equal 1, Sketchup.preference_writes.size
  end

  def test_over_budget_or_declined_plan_can_reduce_segments_without_reselecting
    scenarios = [[2084, 96, 3, 6254], [210, 16, 8, 1682]]
    scenarios.each do |count, initial, revised, faces|
      selected = Array.new(count) { |i| Fixture.edge(@model, [i * 100, 0, 0], [(i + 1) * 100, 0, 0]) }
      @model.selection = selected
      UI.screens.clear
      StudioX4.messages.clear
      candidates = []
      confirmations = []
      UI.confirm = lambda do |message|
        confirmations << message
        count == 210 ? IDCANCEL : IDOK
      end
      UI.inputs = [->(_, defaults, *) { defaults.dup.tap { |values| values[4] = initial } },
                   ->(_, defaults, *) { defaults.dup.tap { |values| values[4] = revised } }]
      writer = lambda do |_, geometry, options, request|
        candidates << geometry[:nfaces]
        Fixture.completed_result(geometry, options, request)
      end
      Tubes.stub(:write_result, writer) { Tubes.prompt }

      assert_equal 2, UI.screens.size
      assert_equal initial, UI.screens.last[1][4]
      assert_equal 1, confirmations.size
      assert_equal [faces], candidates
      assert_equal selected, @model.selection
      assert_includes StudioX4.messages.last, "建立 #{faces} 個面"
      assert_empty @model.observers
    end
  end

  def test_downgraded_miter_can_be_located_before_build_and_in_output_stamp
    paths = [[[1000, 220, 30], [1400, 220, 30]], [[1400, 220, 30], [1380, 250, 30]]]
    @model.selection = paths.map { |a, b| Fixture.edge(@model, a, b) }
    UI.inputs = [->(_, defaults, *) { defaults.dup.tap { |values| values[8] = Tubes::PLAN_ACTION } }, nil]
    Tubes.prompt
    assert_includes StudioX4.messages.last, '(140, 22, 3)'
    assert_includes StudioX4.messages.last, '平切'
    assert_empty @model.operations

    options = Tubes.sanitize({})
    geometry = Tubes.build(Tubes.collect_segments(@model.selection), options)
    assert_equal 36, geometry[:nfaces]
    assert_equal [2], Fixture.edge_incidence(geometry).values.uniq
    output = Sketchup::Group.new(@model, [])
    Tubes.stamp_result(@model, output, options, geometry)
    assert_equal 1, output.get_attribute('StudioX4', 'downgraded_junctions')
    assert_equal [[1400.0, 220.0, 30.0]], JSON.parse(output.get_attribute('StudioX4', 'downgraded_positions_mm'))
  end

  def test_downgrade_report_keeps_total_count_while_limiting_displayed_points
    paths = Array.new(10) do |i|
      o = i * 1000
      [[[o, 0, 0], [o + 400, 0, 0]], [[o + 400, 0, 0], [o + 380, 30, 0]]]
    end.flatten(1)
    geometry = Tubes.build(Fixture.segments(@model, paths), Tubes.sanitize({}))
    assert_equal 10, geometry[:down].length
    assert_equal 8, geometry[:downgraded_positions_mm].length
    assert_includes Tubes.downgrade_note(geometry), '有 10 個斜接'
    assert_includes Tubes.downgrade_note(geometry), '前 8 處座標'
  end
end
