# 在 SketchUp 的 Ruby Console 載入，再於空白、未儲存的模型呼叫 run。
module X4FilletReleaseTests
  FILLET = StudioX4::Fillet
  SOLID = FILLET::Solid

  def self.verify(condition, message)
    raise RuntimeError, message unless condition
  end

  def self.assert_scratch(model)
    verify(model == Sketchup.active_model && model.path.empty? &&
           Array(model.active_path).empty? && model.entities.length.zero?,
           '請在未儲存、空白的 SketchUp 測試模型內執行')
  end

  def self.exercise(model, results, name)
    results[name] = { ok: true, detail: yield }
  rescue StandardError => error
    results[name] = { ok: false, detail: "#{error.class}: #{error.message}",
                      location: error.backtrace.first }
  ensure
    model.selection.clear
    remaining = model.entities.to_a
    model.entities.erase_entities(remaining) unless remaining.empty?
  end

  def self.solid_box(entities, offset: 0, size: 1_000, height: 700)
    x = offset
    points = [[x, 0, 0], [x + size, 0, 0], [x + size, size, 0], [x, size, 0]].map do |point|
      Geom::Point3d.new(point.map(&:mm))
    end
    face = entities.add_face(points)
    face.reverse! if face.normal.z > 0
    face.pushpull(height.mm)
    entities.grep(Sketchup::Face).select { |f| f.vertices.all? { |v| v.position.x.between?(x.mm, (x + size).mm) } }
  end

  def self.edges_of(faces)
    faces.flat_map(&:edges).uniq
  end

  def self.assert_solid(group, count = nil)
    verify(group && group.valid? && group.volume > 0, '應產生正體積的有效實體')
    entities = group.definition.entities
    faces = entities.grep(Sketchup::Face)
    verify(!count || faces.length == count, "面數：#{faces.length}，預期 #{count}")
    verify(entities.grep(Sketchup::Edge).all? { |e| e.faces.length == 2 }, '有開放邊')
    faces
  end

  def self.run(model, debug: false)
    assert_scratch(model)
    results = {}
    diagnostics = []
    if debug
      previous = FILLET.instance_variable_get(:@dbg)
      FILLET.dbg = ->(line) { diagnostics << line }
    end
    exercise(model, results, '01_dimensions') do
      units = FILLET.sanitize(kind: :fillet, size: '2.5 cm', segs: '8')
      verify((units[:size_mm] - 25.0).abs < 1.0e-8, "尺寸不是 25 mm：#{units.inspect}")
      verify(FILLET.sanitize(kind: :fillet, size: '25', segs: '8') == units,
             '純數字應採用 mm')
      rejected = [
        { kind: :fillet, size: 'abc', segs: 8 },
        { kind: :fillet, size: 0, segs: 8 },
        { kind: :fillet, size: 30, segs: 1.5 },
        { kind: :fillet, size: 30, segs: 97 },
        { kind: :fillet, size: Float::INFINITY, segs: 8 },
        { kind: :other, size: 30, segs: 8 }
      ].count do |options|
        begin
          FILLET.sanitize(options)
          false
        rescue ArgumentError
          true
        end
      end
      verify(rejected == 6, "只有 #{rejected} 個錯誤被拒絕")
      verify(FILLET.sanitize(kind: :chamfer, size: 25, segs: '')[:segs] == 1, '倒角應固定一段')
      { equivalent_mm: units[:size_mm], rejected: rejected }
    end
    exercise(model, results, '02_one_closed_shell') do
      first = solid_box(model.entities)
      second = solid_box(model.entities, offset: 1_500)
      edge = edges_of(first).first
      opts = { kind: :fillet, size: 30, segs: 4 }
      before = model.entities.map(&:persistent_id).sort
      partial = SOLID.apply(first.first(1), [edge], opts, true)
      disjoint = SOLID.apply(first + second, edges_of(first + second), opts, true)
      foreign = SOLID.apply(first, [edge, edges_of(second).first], opts, true)
      [partial, disjoint, foreign].each { |r| verify(!r[:ok], '接受了不完整或不相連的範圍') }
      verify(before == model.entities.map(&:persistent_id).sort, '拒絕後不應更動任一個實體')
      model.selection.add([edge, edges_of(second).first])
      verify(!FILLET.selected_geometry(model)[:ok], '選單入口接受了不相連的稜線')
      model.selection.clear
      model.selection.add(edge)
      scope = FILLET.selected_geometry(model)
      verify(scope[:ok] && scope[:faces].length == 6, '選單入口未找到稜線所在的完整實體')
      good = SOLID.apply(first + [first.first], [edge, edge], opts, true)
      verify(good[:ok] && good[:edges] == 1 && second.all?(&:valid?), good[:msg] || '重複選取處理錯誤')
      { rejected: 3, selected_edges_processed: good[:edges], neighbor_faces: second.length }
    end
    exercise(model, results, '03_component_isolation_and_scale') do
      definition = model.definitions.add('X4 Fillet Component Test')
      original_faces = solid_box(definition.entities)
      top_z = original_faces.map { |face| face.bounds.max.z }.max
      transform = Geom::Transformation.scaling(2, 2, 2)
      chosen = model.entities.add_instance(definition, transform)
      chosen.name = 'Selected instance'
      sibling = model.entities.add_instance(definition, Geom::Transformation.translation([2_500.mm, 0, 0]))
      locked = model.entities.add_instance(definition, Geom::Transformation.new)
      locked.locked = true
      distorted = model.entities.add_instance(definition, Geom::Transformation.scaling(2, 3, 1))
      opts = { kind: :fillet, size: 80, segs: 8 }
      verify(!SOLID.apply_instance(locked, opts, true)[:ok], '鎖定實例應拒絕')
      verify(!SOLID.apply_instance(distorted, opts, true)[:ok], '非等比例縮放應拒絕')
      locked.locked = false
      model.selection.add(chosen)
      scope = FILLET.selected_geometry(model)
      verify(scope[:ok] && scope[:target] == chosen, '選單入口未辨識選中的元件實例')
      result = SOLID.apply(scope[:faces], scope[:edges], opts, true, target: scope[:target])
      verify(result[:ok] && result[:group] == chosen, result[:msg] || '原實例被替換')
      verify(chosen.definition != sibling.definition, '選中實例須獨立於副本')
      verify(chosen.transformation.to_a == transform.to_a && chosen.name == 'Selected instance', '原實例的位置或名稱變動')
      assert_solid(chosen, 614)
      assert_solid(sibling, 6)
      plane = chosen.definition.entities.grep(Sketchup::Face).find { |face| face.normal.z > 0.999 &&
        face.vertices.all? { |v| (v.position.z - top_z).abs < 0.01.mm } }
      verify(plane, '找不到原頂面')
      in_model_mm = FILLET.to_mm(plane.bounds.min.x) * 2
      verify((in_model_mm - 80).abs < 0.01, "世界座標退縮應為 80 mm，實測 #{in_model_mm}")
      chosen_closes = chosen.definition.entities.grep(Sketchup::Group).empty?
      verify(chosen_closes, '實體元件內不應新增另一層結果群組')
      { selected_faces: 614, sibling_faces: 6, world_inset_mm: in_model_mm.round(5) }
    end
    exercise(model, results, '04_face_appearance') do
      faces = solid_box(model.entities)
      painted = faces.find { |face| face.normal.z > 0.999 }
      verify(painted, '找不到頂面')
      top_z = painted.bounds.max.z
      tag = model.layers.add('X4 Painted Face')
      front = model.materials.add('X4 Front Test')
      front.color = Sketchup::Color.new(42, 137, 183)
      back = model.materials.add('X4 Back Test')
      back.color = Sketchup::Color.new(175, 81, 42)
      painted.layer = tag
      painted.material = front
      painted.back_material = back
      painted.hidden = true
      result = SOLID.apply(faces, edges_of(faces), { kind: :fillet, size: 50, segs: 5 }, true)
      verify(result[:ok], result[:msg])
      output = assert_solid(result[:group], 266)
      top = output.find { |f| f.normal.z > 0.999 && f.vertices.all? { |v| (v.position.z - top_z).abs < 0.01.mm } }
      verify(top && top.layer == tag && top.material == front && top.back_material == back && top.hidden?,
             '頂面材質、標籤或可見性遺失')
      { front: top.material.name, back: top.back_material.name, tag: top.layer.name, hidden: top.hidden? }
    end
    exercise(model, results, '05_reversed_face_winding') do
      options = { kind: :fillet, size: 40, segs: 8 }
      volumes = [[], :all, [0, 2, 5]].each_with_index.map do |reverse, index|
        faces = solid_box(model.entities, offset: 1_500 * index)
        faces.each_with_index { |f, i| f.reverse! if reverse == :all || reverse.include?(i) }
        result = SOLID.apply(faces, edges_of(faces), options, true)
        verify(result[:ok], result[:msg])
        assert_solid(result[:group], 614)
        balanced = result[:group].entities.grep(Sketchup::Edge).all? do |edge|
          f1, f2 = edge.faces
          edge.reversed_in?(f1) != edge.reversed_in?(f2)
        end
        verify(balanced, '結果的相鄰面環方向不一致')
        result[:group].volume / 1.mm**3
      end
      verify(volumes.all? { |value| (value - volumes.first).abs < 0.05 }, "翻面前後的體積不同：#{volumes}")
      { volume_mm3: volumes.map { |v| v.round(3) }, faces_each: 614 }
    end
    exercise(model, results, '06_collinear_boundary') do
      original = solid_box(model.entities)
      z_max = original.map { |face| face.bounds.max.z }.max
      z_min = original.map { |face| face.bounds.min.z }.min
      z_mid = (z_min + z_max) / 2
      model.entities.add_line([0, 0, z_mid], [1_000.mm, 0, z_mid])
      faces = model.entities.grep(Sketchup::Face)
      verify(faces.length == 7, "帶分割線的方盒應有 7 個面，實際 #{faces.length}")
      ridge = edges_of(faces).find { |e| e.vertices.all? { |v|
        v.position.y.abs < 0.01.mm && (v.position.z - z_max).abs < 0.01.mm
      } }
      verify(ridge, '找不到要處理的頂緣')
      segments = 5
      radius = 60
      result = SOLID.apply(faces, [ridge], { kind: :fillet, size: radius, segs: segments }, true)
      verify(result[:ok], result[:msg])
      assert_solid(result[:group], 7 + segments)
      cut = 1_000 * radius**2 * (1 - segments * Math.sin(Math::PI / (2 * segments)) / 2)
      expected = 700_000_000 - cut
      actual = result[:group].volume / 1.mm**3
      verify((actual - expected).abs < 2, "單稜圓角體積錯誤：#{actual}，應為 #{expected}")
      { expected_mm3: expected.round(3), volume_mm3: actual.round(3) }
    end
    exercise(model, results, '07_cancel_before_meshing') do
      faces = solid_box(model.entities)
      edges = edges_of(faces)
      before = model.entities.map(&:persistent_id).sort
      built = false
      estimate = nil
      trace = TracePoint.new(:call) do |event|
        built = true if event.self.equal?(SOLID) && event.method_id == :build
      end
      response = trace.enable do
        SOLID.apply(faces, edges, { kind: :fillet, size: 50, segs: 96 }) do |predicted|
          estimate = predicted
          false
        end
      end
      verify(response[:cancelled] && estimate == 74_886, "面數預估或取消狀態不符：#{response.inspect}")
      verify(!built, '取消前已開始建立幾何')
      verify(before == model.entities.map(&:persistent_id).sort, '取消後模型有變動')
      chamfer = SOLID.apply(faces, edges, { kind: :chamfer, size: 50, segs: 96 }) do
        raise RuntimeError, '倒角不應顯示高分段警告'
      end
      verify(chamfer[:ok], chamfer[:msg])
      assert_solid(chamfer[:group], 26)
      { estimated_faces: estimate, build_invoked: built, chamfer_faces: 26 }
    end
    exercise(model, results, '08_sphere_samples') do
      source = solid_box(model.entities, height: 1_000)
      n = 12
      z_min = source.map { |face| face.bounds.min.z }.min
      z_max = source.map { |face| face.bounds.max.z }.max
      center = Geom::Point3d.new(500.mm, 500.mm, (z_min + z_max) / 2)
      result = SOLID.apply(source, edges_of(source), { kind: :fillet, size: 500, segs: n }, true)
      verify(result[:ok], result[:msg])
      count = 8 * n**2
      faces = assert_solid(result[:group], count)
      max_error = faces.flat_map(&:vertices).uniq.map { |v| (v.position.distance(center) - 500.mm).abs }.max
      verify(max_error < 0.001.mm, '球面採樣離開指定半徑')
      { faces: count, maximum_radius_error_mm: FILLET.to_mm(max_error).round(9) }
    end
    exercise(model, results, '09_preserve_unselected_ridges') do
      points = 8.times.map do |i|
        angle = i * Math::PI / 4
        Geom::Point3d.new(500.mm * Math.cos(angle), 500.mm * Math.sin(angle), 0)
      end
      bottom = model.entities.add_face(points)
      bottom.reverse! if bottom.normal.z > 0
      bottom.pushpull(600.mm)
      faces = model.entities.grep(Sketchup::Face)
      z_max = faces.map { |f| f.bounds.max.z }.max
      edges = edges_of(faces)
      ring = edges.select { |edge| edge.vertices.all? { |v| (v.position.z - z_max).abs < 0.01.mm } }
      upright = edges.find { |edge| (edge.start.position.z - edge.end.position.z).abs > 500.mm }
      verify(ring.length == 8 && upright, '八角柱的測試幾何不完整')
      upright.soft = true
      upright.smooth = true
      marked_ridge = edges.find { |edge| edge != upright && (edge.start.position.z - edge.end.position.z).abs > 500.mm }
      verify(marked_ridge, '未找到可檢查的未選原稜線')
      ridge_tag = model.layers.add('X4 Fillet QA - Ridge')
      marked_ridge.layer = ridge_tag
      marked_ridge.hidden = true
      result = SOLID.apply(faces, ring, { kind: :fillet, size: 40, segs: 8 }, true)
      verify(result[:ok], result[:msg])
      assert_solid(result[:group], 74)
      verticals = result[:group].entities.grep(Sketchup::Edge).select do |edge|
        a, b = edge.vertices.map(&:position)
        (a.z - b.z).abs > 500.mm && (a.x - b.x).abs < 0.01.mm && (a.y - b.y).abs < 0.01.mm
      end
      soft = verticals.count { |e| e.soft? && e.smooth? }
      verify(verticals.length == 8 && soft == 1, "應有 7 條未選銳邊與 1 條原平滑邊，實測 #{verticals.length}／#{soft}")
      tagged = verticals.select { |edge| edge.layer == ridge_tag }
      verify(tagged.length == 1 && tagged.first.hidden?, '未選稜線的標籤或隱藏狀態遺失')
      { vertical_ridges: verticals.length, preserved_hard: verticals.length - soft, preserved_soft: soft,
        hidden_tagged_ridges: tagged.length }
    end
    exercise(model, results, '10_transaction_and_undo') do
      model.start_operation('X4 Fillet Test Fixture', true)
      faces = solid_box(model.entities, height: 1_000)
      model.commit_operation
      edge_ids_before = model.entities.map(&:persistent_id).sort
      excessive = SOLID.apply(faces, edges_of(faces), { kind: :fillet, size: 510, segs: 8 }, true)
      verify(!excessive[:ok], '超過半邊長的半徑應拒絕')
      verify(model.entities.map(&:persistent_id).sort == edge_ids_before, '拒絕後原始面或邊已被更動')
      nested_failure = false
      failing_writer = TracePoint.new(:call) do |event|
        next unless !nested_failure && event.self.equal?(SOLID) && event.method_id == :style_edges
        nested_failure = true
        raise RuntimeError, 'injected write failure'
      end
      failed = failing_writer.enable do
        SOLID.apply(faces, edges_of(faces), { kind: :fillet, size: 60, segs: 8 }, true)
      end
      verify(nested_failure && !failed[:ok], '寫入中失敗測試未啟動')
      verify(model.entities.map(&:persistent_id).sort == edge_ids_before, '復原後原面或邊已被更動')
      faces = model.entities.grep(Sketchup::Face)
      made = SOLID.apply(faces, edges_of(faces), { kind: :fillet, size: 60, segs: 8 }, true)
      verify(made[:ok], made[:msg])
      assert_solid(made[:group], 614)
      Sketchup.undo
      verify(model.entities.map(&:persistent_id).sort == edge_ids_before, '單次復原未完整還原原始實體')
      { excessive_radius_rejected: true, rollback_after_write_failure: true,
        entities_restored_with_one_undo: edge_ids_before.length }
    end
    { version: FILLET::VERSION, sketchup: Sketchup.version, ruby: RUBY_VERSION,
      ok: results.values.all? { |item| item[:ok] }, checks: results, diagnostics: diagnostics }
  ensure
    FILLET.dbg = previous if debug && diagnostics
  end
end
