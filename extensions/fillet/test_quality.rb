# 載入 test_release.rb 後，在空白測試模型呼叫 X4FilletQualityTests.run。
module X4FilletQualityTests
  BASIC = X4FilletReleaseTests
  FILLET = BASIC::FILLET
  SOLID = BASIC::SOLID
  OPTIONS = { kind: :fillet, size: 60, segs: 8 }.freeze

  def self.positions(entities)
    entities.grep(Sketchup::Edge).flat_map(&:vertices).uniq.map(&:position)
  end

  def self.ids(entities)
    entities.map(&:persistent_id).sort
  end

  def self.bounds_mm(points)
    [:x, :y, :z].map do |axis|
      points.map { |point| FILLET.to_mm(point.public_send(axis)).round(5) }.minmax
    end
  end

  def self.top_inset_mm(points, coordinate)
    top = points.map(&:z).max
    points.select { |point| (point.z.to_f - top.to_f).abs < 0.001.mm.to_f }
          .map { |point| FILLET.to_mm(point.public_send(coordinate)).round(5) }.min
  end

  def self.same_transform?(first, second)
    first.zip(second).all? { |a, b| (a - b).abs < 1.0e-9 }
  end

  def self.with_path(model, path)
    model.active_path = Sketchup::InstancePath.new(path)
    BASIC.verify(model.active_path == path, '無法進入測試容器')
    yield
  ensure
    model.active_path = nil
  end

  def self.transform(offset, angle, scale)
    Geom::Transformation.translation(offset.map(&:mm)) *
      Geom::Transformation.rotation(ORIGIN, Z_AXIS, angle.degrees) *
      Geom::Transformation.scaling(*scale)
  end

  def self.run(model)
    BASIC.assert_scratch(model)
    cases = {}
    BASIC.exercise(model, cases, 'nested_raw_rotated_scaled') do
      outer = model.entities.add_group
      inner = outer.entities.add_group
      faces = BASIC.solid_box(inner.entities)
      input_bounds = bounds_mm(positions(inner.entities))
      top_z = faces.map { |face| face.bounds.max.z }.max.to_f
      edge = BASIC.edges_of(faces).find do |ridge|
        ridge.vertices.all? do |vertex|
          point = vertex.position
          point.y.to_f.abs < 0.001.mm.to_f && (point.z.to_f - top_z).abs < 0.001.mm.to_f
        end
      end
      BASIC.verify(edge, '未找到方盒頂緣')
      outer.transformation = transform([2_200, -1_400, 880], 29, [2, 2, 2])
      inner.transformation = transform([230, 510, 170], 11, [1, 1, 1])
      preserved = inner.transformation.to_a
      path = [outer, inner]
      result = with_path(model, path) do
        model.selection.add(edge)
        selection = FILLET.selected_geometry(model)
        BASIC.verify(selection[:ok], selection[:msg])
        answer = SOLID.apply(selection[:faces], selection[:edges], OPTIONS, true)
        BASIC.verify(Array(model.active_path) == path, '處理時改變了目前的巢狀編輯路徑')
        answer
      end
      BASIC.verify(result[:ok], result[:msg])
      group = result[:group]
      correct_container = inner.entities.grep(Sketchup::Group).include?(group)
      transform_held = same_transform?(inner.transformation.to_a, preserved)
      BASIC.verify(correct_container && transform_held,
                   "在原容器：#{correct_container}，變換保留：#{transform_held}，前後 #{preserved}／#{inner.transformation.to_a}")
      BASIC.assert_solid(group, 14)
      points = positions(group.entities).map { |point| point.transform(group.transformation) }
      output_bounds = bounds_mm(points)
      inset = top_inset_mm(points, :y)
      BASIC.verify(output_bounds == input_bounds && (inset - 30).abs < 0.01,
                   "巢狀結果應維持原框 #{input_bounds} 和退縮 30 局部 mm，實際 #{output_bounds}／#{inset}")
      { local_bounds_mm: output_bounds, world_inset_mm: inset * 2, faces: 14 }
    end

    BASIC.exercise(model, cases, 'nested_whole_mirrored_shared') do
      definition = model.definitions.add('Fillet mirrored test')
      BASIC.solid_box(definition.entities)
      outer = model.entities.add_group
      selected = outer.entities.add_instance(definition, transform([120, 300, 40], 12, [-1.5, 1.5, 1.5]))
      sibling = outer.entities.add_instance(definition, transform([3_200, 0, 0], 9, [1, 1, 1]))
      outer.transformation = transform([-400, 200, 650], 27, [2, 2, 2])
      original = selected.transformation.to_a
      original_sibling = ids(sibling.definition.entities)
      scope = nil
      result = with_path(model, [outer]) do
        model.selection.add(selected)
        scope = FILLET.selected_geometry(model)
        BASIC.verify(scope[:ok], scope[:msg])
        SOLID.apply(scope[:faces], scope[:edges], OPTIONS.merge(size: 90), true, target: selected)
      end
      BASIC.verify(result[:ok], result[:msg])
      BASIC.verify(result[:group] == selected && same_transform?(selected.transformation.to_a, original), '變換或元件實例被替換')
      BASIC.verify(selected.definition != sibling.definition && ids(sibling.definition.entities) == original_sibling, '其他實例的幾何被改動')
      BASIC.assert_solid(selected, 614)
      BASIC.assert_solid(sibling, 6)
      inset = top_inset_mm(positions(selected.definition.entities), :x)
      BASIC.verify((inset - 30).abs < 0.01, "鏡射縮放實例應退縮 30 局部 mm，實際 #{inset}；辨識比例 #{scope[:scale]}")
      { scale: scope[:scale], world_inset_mm: inset * 3, selected_faces: 614, sibling_faces: 6 }
    end

    BASIC.exercise(model, cases, 'inactive_child_of_shared_definition') do
      definition = model.definitions.add('Fillet shared outer')
      inner = definition.entities.add_group
      faces = BASIC.solid_box(inner.entities)
      outer = model.entities.add_instance(definition, Geom::Transformation.new)
      sibling = model.entities.add_instance(definition, Geom::Transformation.translation([2_000.mm, 0, 0]))
      original = ids(inner.entities)
      response = SOLID.apply(faces, BASIC.edges_of(faces), OPTIONS, true)
      BASIC.verify(!response[:ok] && ids(inner.entities) == original && outer.definition == sibling.definition,
                   '從外部直接呼叫時修改了共有外層定義裡的子實體')
      sibling.erase!
      outer.locked = true
      begin
        locked = SOLID.apply(faces, BASIC.edges_of(faces), OPTIONS, true)
        BASIC.verify(!locked[:ok] && locked[:msg].include?('鎖定') && ids(inner.entities) == original,
                     '由外部呼叫時忽略了已鎖定的外層元件')
      ensure
        outer.locked = false
      end
      { status: response[:msg], original_entities: original.length, locked_ancestor_rejected: true }
    end

    BASIC.exercise(model, cases, 'scope_change_during_confirmation') do
      faces = BASIC.solid_box(model.entities)
      scope = model.entities.add_group
      scope.entities.add_cpoint([0, 0, 20.mm])
      original = ids(model.entities)
      built = false
      confirmed = false
      trace = TracePoint.new(:call) do |event|
        next unless event.self.equal?(SOLID) && event.method_id == :build

        built = true
        raise '測試攔住了舊範圍的建面'
      end
      begin
        result = trace.enable do
          SOLID.apply(faces, BASIC.edges_of(faces), OPTIONS.merge(segs: 96)) do
            confirmed = true
            model.active_path = Sketchup::InstancePath.new([scope])
            true
          end
        end
        BASIC.verify(confirmed && Array(model.active_path) == [scope], '未模擬成功切換編輯層級')
        BASIC.verify(!built && !result[:ok] && result[:msg].include?('編輯範圍') &&
                     ids(model.entities) == original, '切換編輯層級後還沿用舊選取建面')
      ensure
        model.active_path = nil
      end
      { confirmation_received: confirmed, build_invoked: built, root_entities_preserved: original.length }
    end

    BASIC.exercise(model, cases, 'whole_solid_with_guides') do
      group = model.entities.add_group
      BASIC.solid_box(group.entities)
      point = group.entities.add_cpoint([500.mm, 500.mm, 0])
      line = group.entities.add_cline([0, 1_500.mm, 100.mm], [0, 1_500.mm, 900.mm])
      native_volume = group.volume.to_f
      before = ids([point, line])
      model.selection.add(group)
      scope = FILLET.selected_geometry(model)
      BASIC.verify(scope[:ok], "帶參考線與點的實體讀取失敗。原生體積 #{native_volume}：#{scope[:msg]}")
      result = SOLID.apply(scope[:faces], scope[:edges], OPTIONS, true, target: group)
      BASIC.verify(result[:ok], result[:msg])
      BASIC.assert_solid(group, 614)
      BASIC.verify(ids([point, line]) == before && point.valid? && line.valid?, '參考線或參考點遺失')
      { input_volume_mm3: native_volume / 1.mm**3, preserved_guides: before.length }
    end

    BASIC.exercise(model, cases, 'foreign_geometry_unchanged') do
      group = model.entities.add_group
      faces = BASIC.solid_box(group.entities)
      wire = group.entities.add_line([0, 1_300.mm, 50.mm], [35.mm, 1_300.mm, 50.mm])
      nested = group.entities.add_group
      nested.entities.add_cpoint([0, 0, 25.mm])
      original = ids(group.entities)
      whole = SOLID.apply_instance(group, OPTIONS, true)
      BASIC.verify(!whole[:ok] && ids(group.entities) == original, '將含額外幾何的整組替換了')
      raw = SOLID.apply(faces, BASIC.edges_of(faces), OPTIONS, true)
      BASIC.verify(raw[:ok], raw[:msg])
      BASIC.assert_solid(raw[:group], 614)
      BASIC.verify(wire.valid? && nested.valid? && wire.parent == nested.parent, '按稜線操作時額外幾何被修改')
      { whole_rejected: true, selected_shell_faces: 614, unrelated_entities_preserved: 2 }
    end

    BASIC.exercise(model, cases, 'shared_instance_failure_retry_undo') do
      model.start_operation('Fillet quality fixture', true)
      definition = model.definitions.add('Fillet rollback test')
      BASIC.solid_box(definition.entities)
      chosen = model.entities.add_instance(definition, Geom::Transformation.new)
      sibling = model.entities.add_instance(definition, Geom::Transformation.translation([2_000.mm, 0, 0]))
      chosen.name = 'Undo target'
      chosen.set_attribute('FilletQualityFixture', 'untouched', true)
      model.commit_operation
      original = ids(definition.entities)
      original_root = ids(model.entities)
      model.selection.add(chosen)
      injected = false
      fail_after_replace = TracePoint.new(:call) do |event|
        next unless !injected && event.self.equal?(SOLID) && event.method_id == :style_edges

        injected = true
        raise '模擬建面後的寫入失敗'
      end
      result = fail_after_replace.enable { SOLID.apply_instance(chosen, OPTIONS, true) }
      BASIC.verify(injected && !result[:ok], '沒有進到建面後的失敗路徑')
      BASIC.verify(ids(model.entities) == original_root && chosen.definition == sibling.definition &&
                   ids(sibling.definition.entities) == original, '失敗復原後，定義、實例或原面不完整')
      BASIC.verify(model.selection.to_a == [chosen], '中途失敗清除了原選取')
      applied = SOLID.apply_instance(chosen, OPTIONS, true)
      BASIC.verify(applied[:ok] && chosen.definition != sibling.definition, applied[:msg] || '重試未隔離實例')
      BASIC.assert_solid(chosen, 614)
      Sketchup.undo
      BASIC.verify(ids(model.entities) == original_root && chosen.definition == sibling.definition &&
                   ids(sibling.definition.entities) == original && chosen.name == 'Undo target' &&
                   chosen.get_attribute('FilletQualityFixture', 'untouched'), '一次復原未還原共享定義或原資料')
      { rolled_back_then_retried: true, original_geometry_entities: original.length, original_instances: original_root.length }
    end
    { ok: cases.values.all? { |test| test[:ok] }, version: FILLET::VERSION,
      model_api: Sketchup.version, checks: cases }
  end

  def self.intercept_dialogs(input, messages, screens, defaults, writes, fail_preferences: false)
    prefs_section = FILLET::PREFERENCES
    previous_read = Sketchup.method(:read_default)
    previous_write = Sketchup.method(:write_default)
    replacements = [
      [UI, :inputbox, lambda { |labels, values, choices, title|
        screens << { labels: labels, defaults: values.dup, choices: choices, title: title }
        input.shift
      }],
      [UI, :messagebox, lambda { |message, *options|
        messages << message
        options.first == MB_OKCANCEL ? IDCANCEL : IDOK
      }],
      [Sketchup, :read_default, lambda { |section, key, fallback = nil|
        section == prefs_section ? defaults.fetch(key, fallback) : previous_read.call(section, key, fallback)
      }],
      [Sketchup, :write_default, lambda { |section, key, value|
        if section == prefs_section
          raise IOError, 'injected test failure saving preferences' if fail_preferences

          defaults[key] = value
          writes << [key, value]
          true
        else
          previous_write.call(section, key, value)
        end
      }]
    ]
    originals = replacements.map { |object, name, _| [object.singleton_class, name, object.method(name)] }
    replacements.each { |object, name, body| object.singleton_class.define_method(name, body) }
    yield
  ensure
    originals&.each { |klass, name, body| klass.define_method(name, body) }
  end

  def self.run_ui(model)
    BASIC.assert_scratch(model)
    cases = {}
    BASIC.exercise(model, cases, 'menu_scope_validation_retry_and_success') do
      label = FILLET::KIND_MODES[:fillet]
      input = [[label, '無效', '6'], [label, '2.5 cm', '6']]
      messages, screens, writes = [], [], []
      preferences = {}
      intercept_dialogs(input, messages, screens, preferences, writes) do
        FILLET.prompt_solid
        BASIC.verify(screens.empty? && messages.last.include?('稜線'), '未選取時缺少選取操作提示')
        faces = BASIC.solid_box(model.entities)
        model.selection.add(BASIC.edges_of(faces))
        FILLET.prompt_solid
        BASIC.verify(screens.length == 2 && screens.first[:defaults] == [label, '100', '8', FILLET::APPLY_ACTION], '初始預設或修正流程錯誤')
        BASIC.verify(screens.first[:labels].any? { |label| label.include?('mm') } &&
                     screens.first[:choices].first.include?(FILLET::KIND_MODES[:chamfer]), '欄位缺少單位或另一模式')
        BASIC.verify(messages.any? { |m| m.include?('尺寸請輸入') } &&
                     screens.last[:defaults][1] == '無效', '錯誤提示或回填有誤')
        BASIC.verify(messages.last.include?('12 條稜線') && messages.last.include?('366 個面') &&
                     messages.last.include?('封閉實體'), '成功摘要的稜線數或面數不符')
        result = model.entities.grep(Sketchup::Group).first
        BASIC.assert_solid(result, 366)
        BASIC.verify(preferences['kind'] == 'fillet' && preferences['size_mm'] == '25.0' &&
                     preferences['segments'] == '6', '成功後未記住經過單位轉換的設定')
        model.selection.clear
        model.selection.add(result)
        FILLET.prompt_solid
        BASIC.verify(screens.last[:defaults] == [label, '25.0', '6', FILLET::APPLY_ACTION] && writes.length == 3, '重開或取消時的設定不符')
      end
      { no_selection_notice: true, invalid_then_success: true, output_faces: 366,
        reopened_defaults: screens.last[:defaults] }
    end

    BASIC.exercise(model, cases, 'estimate_cancel_and_chamfer_defaults') do
      fillet = FILLET::KIND_MODES[:fillet]
      chamfer = FILLET::KIND_MODES[:chamfer]
      input = [[fillet, '50', '96'], nil, [chamfer, '40', '不用'], nil]
      messages, screens, writes = [], [], []
      preferences = { 'kind' => 'fillet', 'size_mm' => '25.0', 'segments' => '6' }
      faces = BASIC.solid_box(model.entities)
      original = ids(model.entities)
      model.selection.add(BASIC.edges_of(faces))
      intercept_dialogs(input, messages, screens, preferences, writes) do
        FILLET.prompt_solid
        BASIC.verify(messages.length == 1 && messages.first.include?('74886'), '未顯示建面預估')
        BASIC.verify(screens.length == 2 && ids(model.entities) == original && writes.empty?, '取消預估後還有變更')
        FILLET.prompt_solid
        group = model.entities.grep(Sketchup::Group).first
        BASIC.assert_solid(group, 26)
        BASIC.verify(messages.last.include?('26 個面') && preferences['segments'] == '6', '倒角摘要或上次圓弧分段遺失')
        model.selection.clear
        model.selection.add(group)
        FILLET.prompt_solid
        BASIC.verify(screens.last[:defaults] == [chamfer, '40.0', '6', FILLET::APPLY_ACTION] && writes.length == 2, '倒角設定或取消行為有誤')
      end
      { cancelled_face_estimate: 74_886, chamfer_faces: 26, reopened_defaults: screens.last[:defaults] }
    end
    BASIC.exercise(model, cases, 'oversized_radius_retry') do
      label = FILLET::KIND_MODES[:fillet]
      input = [[label, '600', '8'], [label, '60', '8']]
      messages, screens, writes = [], [], []
      preferences = {}
      faces = BASIC.solid_box(model.entities)
      model.selection.add(BASIC.edges_of(faces))
      intercept_dialogs(input, messages, screens, preferences, writes) do
        FILLET.prompt_solid
      end
      BASIC.verify(screens.length == 2 && screens.last[:defaults] == [label, '600', '8', FILLET::APPLY_ACTION],
                   '過大半徑未在原對話框中提供調整機會')
      BASIC.verify(messages.first.include?('調小半徑') && messages.last.include?('614 個面') &&
                   preferences['size_mm'] == '60.0' && writes.length == 3,
                   '錯誤修正的訊息、結果或記憶設定錯誤')
      BASIC.assert_solid(model.entities.grep(Sketchup::Group).first, 614)
      { attempts: screens.length, successful_faces: 614, saved_radius_mm: preferences['size_mm'] }
    end
    BASIC.exercise(model, cases, 'preview_then_cancel_preserves_model') do
      input = [[FILLET::KIND_MODES[:fillet], '60', '8', FILLET::CHECK_ACTION], nil]
      messages, screens, writes = [], [], []
      faces = BASIC.solid_box(model.entities)
      model.selection.add(BASIC.edges_of(faces))
      original_ids = ids(model.entities)
      intercept_dialogs(input, messages, screens, {}, writes) { FILLET.prompt_solid }
      BASIC.verify(screens.length == 2 && screens.last[:defaults].last == FILLET::APPLY_ACTION, '預先檢查後未回到套用選項')
      BASIC.verify(messages.last.include?('614 個面') && messages.last.include?('尚未寫入模型'), '預先檢查摘要有誤')
      BASIC.verify(ids(model.entities) == original_ids && writes.empty?, '預先檢查或取消改動了模型或偏好')
      { checked_faces: 614, original_model_and_preferences_preserved: true }
    end
    BASIC.exercise(model, cases, 'preferences_write_failure_reports_completed_geometry') do
      input = [[FILLET::KIND_MODES[:fillet], '60', '8']]
      messages, screens, writes = [], [], []
      faces = BASIC.solid_box(model.entities)
      model.selection.add(BASIC.edges_of(faces))
      intercept_dialogs(input, messages, screens, {}, writes, fail_preferences: true) { FILLET.prompt_solid }
      result = model.entities.grep(Sketchup::Group).first
      BASIC.assert_solid(result, 614)
      BASIC.verify(messages.last.include?('614 個面') && messages.last.include?('未能儲存下次的預設參數'), '偏好寫入失敗掩蓋了已完成的建模結果')
      { faces: 614, completed_despite_preference_write_failure: true }
    end
    { ok: cases.values.all? { |test| test[:ok] }, version: FILLET::VERSION,
      drive: 'scripted_dialog_responses', checks: cases }
  end

end
