# frozen_string_literal: true

require 'minitest/autorun'
require 'minitest/mock'
require_relative 'test_geometry_fixture'
require_relative 'studiox4_fillet/main'
require_relative 'studiox4_fillet/solid'

class FilletNextVersionsTest < Minitest::Test
  Fillet = StudioX4::Fillet
  Solid = Fillet::Solid
  Fixture = FilletGeometryFixture

  def setup
    @model = Sketchup::Model.new
    Sketchup.active_model = @model
    Sketchup.preferences = {}
    Sketchup.preference_writes = []
    UI.inputs = []
    UI.screens = []
    StudioX4.messages = []
  end

  def test_outer_face_selection_rounds_only_its_boundary
    faces, _ = Fixture.box(@model)
    top = faces.find { |face| face.normal.z > 0.9 }
    @model.selection = [top]
    source = Fillet.selected_geometry(@model)
    assert source[:ok], source[:msg]
    assert_equal top.outer_loop.edges, source[:edges]
    assert_equal [top], @model.selection
    settings = Fillet.sanitize(kind: :fillet, size: '60', segs: '8')
    result = Solid.build(source.fetch(:faces), source.fetch(:edges), settings)
    assert result[:ok], result[:msg]
    assert_equal 4, result[:edges]
    assert_equal [2], Fixture.edge_incidence(result).values.uniq
  end

  def test_default_box_geometry_and_volume_baseline
    faces, edges = Fixture.box(@model)
    options = Fillet.sanitize(kind: :fillet, size: '90', segs: '24')
    result = Solid.build(faces, edges, options)
    assert result[:ok], result[:msg]
    assert_equal 4902, result[:nfaces]
    assert_equal [2], Fixture.edge_incidence(result).values.uniq
    assert_in_delta 682_156_046.61, Fixture.volume_mm3(result), 1.0
  end

  def test_topology_distinguishes_a_missing_face_from_an_internal_partition
    open_faces, open_edges = Fixture.box(@model, omit: [:top])
    open_result = Solid.shell(open_faces, open_edges, @model)
    refute open_result[:ok]
    assert_includes open_result[:msg], '4 條開口邊'
    refute_includes open_result[:msg], '共用超過兩面'

    faces, edges = Fixture.box(@model, partitions: [[0, 1, 6, 7]])
    partition_result = Solid.shell(faces, edges, @model)
    refute partition_result[:ok]
    assert_includes partition_result[:msg], '2 條邊共用超過兩面'
    assert_includes partition_result[:msg], '內部面'

    subset = Solid.shell([faces.first], [faces.first.edges[1]], @model)
    refute subset[:ok]
    assert_includes subset[:msg], '相鄰面超出本次範圍'
  end

  def test_drawing_dimension_prefixes_respect_the_chosen_operation_and_units
    mm = Fillet.sanitize(kind: :fillet, size: '25', segs: '8')
    assert_equal mm, Fillet.sanitize(kind: :fillet, size: 'R2.5 cm', segs: '8')
    assert_equal mm, Fillet.sanitize({ kind: :fillet, size: 'R2.5', segs: '8' }, 'cm')
    assert_equal mm, Fillet.sanitize({ kind: :fillet, size: 'R25 mm', segs: '8' }, 'cm')
    assert_equal mm, Fillet.sanitize({ kind: :fillet, size: 'Ｒ２ １/２', segs: '8' }, 'cm')
    assert_equal mm, Fillet.sanitize({ kind: :fillet, size: 'R2,5', segs: '8' }, 'cm')
    assert_raises(ArgumentError) { Fillet.sanitize({ kind: :fillet, size: 'R2/0', segs: '8' }, 'cm') }
    bevel = Fillet.sanitize(kind: :chamfer, size: 'd 1"', segs: 'ignored')
    assert_in_delta 25.4, bevel[:size_mm]
    assert_equal 1, bevel[:segs]
    mismatch = assert_raises(ArgumentError) { Fillet.sanitize(kind: :chamfer, size: 'R25', segs: '8') }
    assert_includes mismatch.message, '標註 R 與目前方式不符'
    assert_raises(ArgumentError) { Fillet.sanitize(kind: :fillet, size: 'D25', segs: '8') }
    assert_equal 25.0, Fillet.sanitize(kind: :fillet, size: '25,0', segs: '8')[:size_mm]
  end

  def test_automatic_segments_meet_the_arc_sagitta_target_with_closed_output
    small = Fillet.sanitize(kind: :fillet, size: 5, segs: '自動')
    large = Fillet.sanitize(kind: :fillet, size: 90, segs: 'auto')
    assert_equal 8, small[:segs]
    assert_equal 34, large[:segs]
    [small, large].each do |option|
      exponent = Math::PI / (2 * option[:segs])
      assert_operator option[:size_mm] * (1.0 - Math.cos(exponent)), :<=, 0.1
    end
    faces, edges = Fixture.box(@model)
    output = Solid.build(faces, edges, large)
    assert output[:ok], output[:msg]
    assert_equal 9662, output[:nfaces]
    assert_equal [2], Fixture.edge_incidence(output).values.uniq
    assert_raises(ArgumentError) { Fillet.sanitize(kind: :fillet, size: 10_000, segs: '自動') }
    assert_equal 8, Fillet.sanitize(kind: :fillet, size: 90, segs: '8')[:segs]
    assert_equal 1, Fillet.sanitize(kind: :chamfer, size: 90, segs: '自動')[:segs]
  end

  def test_read_only_check_reports_geometry_and_allows_cancellation_without_preferences
    _faces, all_edges = Fixture.box(@model)
    @model.selection = all_edges.dup
    original_ids = @model.entities.map(&:entityID)
    { fillet: 614, chamfer: 26 }.each do |kind, expected_faces|
      UI.inputs = [[Fillet::KIND_MODES.fetch(kind), '6', '8', '預先檢查'], nil]
      UI.screens.clear
      StudioX4.messages.clear
      Fillet.prompt_solid
      assert_empty @model.operations
      assert_empty Sketchup.preference_writes
      assert_equal original_ids, @model.entities.map(&:entityID)
      assert_equal 2, UI.screens.size
      assert_equal '套用', UI.screens.last.fetch(1).last
      assert_includes StudioX4.messages.last, "#{expected_faces} 個面"
      assert_includes StudioX4.messages.last, '尚未寫入模型'
    end
  end

  def test_rescaled_ancestor_invalidates_confirmed_world_dimensions_before_build
    outer_definition = Sketchup::ComponentDefinition.new
    outer = Sketchup::Group.new(@model, @model, outer_definition, Fixture::Scale.new(2))
    child_definition = Sketchup::ComponentDefinition.new
    target = Sketchup::Group.new(@model, outer_definition, child_definition, Fixture::Scale.new(1))
    faces, edges = Fixture.box(@model, parent: child_definition)
    @model.active_path = [outer]
    checked = false
    building = false
    tracked_build = ->(*) { building = true; { ok: false, msg: 'would build stale geometry' } }
    result = Solid.stub(:build, tracked_build) do
      Solid.apply(faces, edges, { kind: :fillet, size: 60, segs: 96 }, target: target) do |estimate|
        assert_operator estimate, :>, 20_000
        checked = true
        outer.transformation = Fixture::Scale.new(3)
        true
      end
    end
    assert checked
    refute building
    refute result[:ok]
    assert_includes result[:msg], '實體的變換已改變'
    assert_empty @model.operations
    assert_equal faces + edges, child_definition.entities
  end

  def test_replacing_selection_in_any_dialog_stops_before_build
    _faces, edges = Fixture.box(@model)
    _other_faces, other_edges = Fixture.box(@model, width: 800, height: 550)
    original_ids = @model.entities.map(&:entityID)
    %i[parameters confirmation].each do |stage|
      @model.selection = edges
      options = [Fillet::KIND_MODES[:fillet], '60', stage == :confirmation ? '96' : '8']
      UI.inputs = [lambda do
        @model.selection = other_edges if stage == :parameters
        options
      end]
      StudioX4.messages.clear
      confirm = ->(_faces) { @model.selection = other_edges; true }
      build = ->(*) { flunk "#{stage} still allowed the old subject to be built" }
      Solid.stub(:confirm_large_mesh, confirm) do
        Solid.stub(:build, build) { Fillet.prompt_solid }
      end
      assert_includes StudioX4.messages.last, '選取已改變', stage
      assert_equal other_edges, @model.selection
      assert_equal original_ids, @model.entities.map(&:entityID)
      assert_empty @model.operations
    end
  end

  def test_unselected_ridge_preserves_hidden_tag_and_resolves_conflicting_segments_safely
    _faces, edges = Fixture.box(@model)
    _rebuilt_faces, rebuilt_edges = Fixture.box(@model)
    source = edges.first
    source.layer, source.hidden, source.soft, source.smooth = 'Joinery', true, true, true
    rebuilt = rebuilt_edges.first
    source_planes = rebuilt.faces.zip(source.faces).to_h { |new_face, old_face| [new_face.entityID, old_face.entityID] }
    settings = Fillet.sanitize(kind: :fillet, size: 60, segs: 8)
    Solid.style_edges([rebuilt], source_planes, Solid.source_edge_styles([source]), settings)
    assert rebuilt.hidden?
    assert_equal 'Joinery', rebuilt.layer
    assert rebuilt.soft? && rebuilt.smooth?

    second_segment = source.dup
    second_segment.layer, second_segment.hidden, second_segment.soft, second_segment.smooth = 'Hardware', false, false, false
    rebuilt.layer = 'Untagged'
    Solid.style_edges([rebuilt], source_planes, Solid.source_edge_styles([source, second_segment]), settings)
    refute rebuilt.hidden?
    refute rebuilt.soft? || rebuilt.smooth?
    assert_equal 'Untagged', rebuilt.layer
  end

  def test_completed_rounding_is_reported_when_preference_writes_fail
    _faces, edges = Fixture.box(@model)
    @model.selection = edges
    apply = Solid.method(:apply)
    checked = ->(source, selection, options, **keywords) { apply.call(source, selection, options, **keywords.merge(preview: true)) }
    [->(*) { raise IOError, 'settings store unavailable' }, ->(*) { false }].each do |fault|
      UI.inputs = [[Fillet::KIND_MODES[:fillet], '6', '8']]
      StudioX4.messages.clear
      Solid.stub(:apply, checked) do
        Sketchup.stub(:write_default, fault) { Fillet.prompt_solid }
      end
      assert_equal 1, StudioX4.messages.length
      assert_includes StudioX4.messages.last, '614 個面'
      assert_includes StudioX4.messages.last, '未能儲存下次的預設參數'
    end
  end

  def test_output_validation_reads_each_large_mesh_edge_once
    faces, edges = Fixture.box(@model)
    settings = Fillet.sanitize(kind: :fillet, size: 90, segs: 24)
    geometry = Solid.build(faces, edges, settings)
    group = Struct.new(:volume).new(Fixture.volume_mm3(geometry) / 25.4**3)
    result_model = Sketchup::Model.new
    rebuilt_faces, rebuilt_edges = Fixture.reconstruct(result_model, geometry)
    assert_equal 4902, rebuilt_faces.size
    assert_equal 7500, rebuilt_edges.size
    checked = Solid.check_output(result_model.entities, group, 4902)
    assert_equal rebuilt_edges, checked
    assert_equal 7500, rebuilt_edges.sum(&:face_queries)
    assert_in_delta 682_156_046.61, group.volume * 25.4**3, 0.01

    rebuilt_faces.first.reverse!
    rebuilt_edges.each(&:reset_face_queries)
    assert_equal rebuilt_edges, Solid.check_output(result_model.entities, group, 4902)
    assert_equal 7500, rebuilt_edges.sum(&:face_queries)
    assert rebuilt_edges.all? { |edge| edge.reversed_in?(edge.faces.first) != edge.reversed_in?(edge.faces.last) }

    rebuilt_edges.first.faces.pop
    error = assert_raises(RuntimeError) { Solid.check_output(result_model.entities, group, 4902) }
    assert_includes error.message, '1 條開放的邊'
  end
end
