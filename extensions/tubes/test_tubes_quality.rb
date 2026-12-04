# 原生驗證。只在呼叫 run 時使用指定的空白測試檔。
require_relative 'test_tubes_v120'

module X4TubesQuality
  extend self
  R = X4TubesRegression

  def ui(input: nil, message: nil)
    original_input = UI.method(:inputbox)
    original_message = UI.method(:messagebox)
    UI.define_singleton_method(:inputbox) { |*args| input ? input.call(*args) : false }
    UI.define_singleton_method(:messagebox) { |*args| message ? message.call(*args) : IDOK }
    yield
  ensure
    UI.define_singleton_method(:inputbox, original_input)
    UI.define_singleton_method(:messagebox, original_message)
  end

  def selection(model, items)
    model.selection.clear
    model.selection.add(items)
  end

  def with_defaults(tool)
    previous = tool.instance_variable_get(:@last)
    previous_read = Sketchup.method(:read_default)
    previous_write = Sketchup.method(:write_default)
    preferences = {}
    Sketchup.define_singleton_method(:read_default) do |section, key, fallback = nil|
      section == tool::PREFERENCES ? preferences.fetch(key, fallback) : previous_read.call(section, key, fallback)
    end
    Sketchup.define_singleton_method(:write_default) do |section, key, value|
      if section == tool::PREFERENCES
        preferences[key] = value
        true
      else
        previous_write.call(section, key, value)
      end
    end
    tool.instance_variable_set(:@last, nil)
    yield
  ensure
    Sketchup.define_singleton_method(:read_default, previous_read)
    Sketchup.define_singleton_method(:write_default, previous_write)
    tool.instance_variable_set(:@last, previous)
  end

  def xyz(point)
    point.to_a.map { |value| (value.to_f / 1.mm).round(4) }
  end

  def bounds(group, parents = [])
    transform = Geom::Transformation.new
    (parents + [group]).each { |instance| transform *= instance.transformation }
    box = Geom::BoundingBox.new
    group.entities.grep(Sketchup::Edge).each do |edge|
      [edge.start, edge.end].each { |vertex| box.add(vertex.position.transform(transform)) }
    end
    [xyz(box.min), xyz(box.max)]
  end

  def affine_fixture(model)
    p = R.method(:point)
    R.source(model) do |ents|
      d = model.definitions.add('X4 測試中心線')
      edge = d.entities.add_line(p.call(0, 0, 0), p.call(600, 0, 0))
      placement = Geom::Transformation.translation([800.mm, 1000.mm, 600.mm]) *
                  Geom::Transformation.rotation(ORIGIN, Z_AXIS, Math::PI / 2) *
                  Geom::Transformation.scaling(2, -0.25, 3)
      outer = ents.add_group
      inner = outer.entities.add_instance(d, placement)
      [outer, inner, edge]
    end
  end

  def transformed_component(tool, model, editing)
    name = editing ? '縮放、鏡像及旋轉後的目前編輯路徑' : '選取縮放、鏡像及旋轉的巢狀元件'
    R.fixture(model, name) do
      outer, inner, edge = affine_fixture(model)
      if editing
        model.active_path = Sketchup::InstancePath.new([outer, inner])
      end
      result = tool.apply(editing ? [edge] : [outer], tool::DEF.merge(shape: :rect, align: :upright), true)
      R.expect(result[:ok], result[:msg])
      group = result[:group]
      source_length = result[:path_mm]
      model.active_path = nil if editing
      box = bounds(group, editing ? [outer, inner] : [])
      R.expect(box == [[775.0, 1000.0, 550.0], [825.0, 2200.0, 650.0]],
               "應使用模型尺寸和世界 Z；實際範圍 #{box.inspect}，中心線長 #{source_length} mm")
      R.expect((source_length - 1200).abs < 0.001, "中心線長應為 1200 mm，實際為 #{source_length}")
      { bounds_mm: box, faces: result[:faces_made], path_mm: source_length }
    end
  end

  def shared_path(tool, model)
    R.fixture(model, '共用元件中的轉換不會連帶改動其他實例') do
      first, second, edge = R.source(model) do |ents|
        d = model.definitions.add('X4 測試共用中心線')
        edge = d.entities.add_line(R.point(0, 0, 0), R.point(700, 0, 0))
        [ents.add_instance(d, Geom::Transformation.new),
         ents.add_instance(d, Geom::Transformation.translation([0, 2000.mm, 0])), edge]
      end
      model.active_path = Sketchup::InstancePath.new([first])
      result = tool.apply([edge], tool::DEF, true)
      model.active_path = nil
      sibling = second.definition.entities.grep(Sketchup::Group).length
      R.expect(!result[:ok] && sibling.zero? && edge.valid?,
               "應提示先設為唯一且保留原始兩實例，實際成功 #{result[:ok]}、另一實例群組 #{sibling}")
      { sibling_output: sibling, message: result[:msg] }
    end
  end

  def stale_prompt(tool, model, switch_context)
    name = switch_context ? '輸入視窗期間換編輯路徑' : '輸入視窗期間來源線被移動'
    R.fixture(model, name) do
      outer = nil
      edge = R.source(model) do |ents|
        if switch_context
          outer = ents.add_group
          outer.entities.add_line(R.point(0, 0, 0), R.point(600, 0, 0))
        else
          ents.add_line(R.point(0, 0, 0), R.point(600, 0, 0))
        end
      end
      model.active_path = Sketchup::InstancePath.new([outer]) if switch_context
      selection(model, [edge])
      records = []
      input = lambda do |_, defaults, *_|
        if switch_context
          model.active_path = nil
        else
          R.source(model) do |ents|
            ents.transform_entities(Geom::Transformation.translation([800.mm, 0, 0]), [edge])
          end
        end
        defaults
      end
      message = ->(text, *) { records << text; IDOK }
      with_defaults(tool) { ui(input: input, message: message) { tool.prompt } }
      produced = model.entities.grep(Sketchup::Group).reject { |group| group == outer }.length
      produced += outer.entities.grep(Sketchup::Group).length if outer
      R.expect(produced.zero? && records.any? { |text| text.include?('變更') } && edge.valid?,
               "應拒絕過時的座標並保留來源，實際產生 #{produced} 組。訊息 #{records.inspect}")
      { output_groups: produced, source_start_mm: xyz(edge.start.position), message: records.last }
    end
  end

  def foreign_entity(tool, model)
    R.fixture(model, '目前編輯路徑拒絕其他層級的線條') do
      edge, group = R.source(model) do |ents|
        e = ents.add_line(R.point(0, 0, 0), R.point(600, 0, 0))
        g = ents.add_group
        g.entities.add_line(R.point(900, 0, 0), R.point(2000, 0, 0))
        [e, g]
      end
      model.active_path = Sketchup::InstancePath.new([group])
      result = tool.apply([edge], tool::DEF, true)
      output = group.entities.grep(Sketchup::Group).length
      R.expect(!result[:ok] && output.zero? && edge.valid?, "其他編輯層級的線段產生了 #{output} 組管件")
      { output_groups: output, message: result[:msg] }
    end
  end

  def entry_dialogs(tool, model)
    R.fixture(model, '命令入口的空選取、無效設定修正、成功提示與取消') do
      messages = []
      inputs = []
      accepted = 0
      message = ->(text, *) { messages << text; IDOK }
      with_defaults(tool) do
        ui(message: message) { tool.prompt }
        R.expect(messages.last && messages.last.include?('請先選好'), '空選取需顯示提示')
        edge = R.source(model) { |ents| ents.add_line(R.point(0, 0, 0), R.point(630, 0, 0)) }
        selection(model, [edge])
        input = lambda do |captions, defaults, lists, title|
          accepted += 1
          inputs << { units: captions.grep(/mm/).length, title: title, default_a: defaults[1], list: lists[6] }
          values = defaults.dup
          values[1] = accepted == 1 ? '錯字' : 63.5
          values
        end
        ui(input: input, message: message) { tool.prompt }
        groups = model.entities.grep(Sketchup::Group)
        R.expect(accepted == 2 && inputs.first[:default_a] == '50.0' && inputs.first[:units] == 2 &&
                 inputs.first[:list].include?('只做斜接'), '應顯示預設、單位和模式，並容許改正尺寸')
        R.expect(groups.length == 1 && groups.first.name.include?('63.5') &&
                 messages.any? { |text| text.include?('已轉換 1 段') && text.include?('630.0 mm') } &&
                 messages.any? { |text| text.include?('請輸入') }, '需要錯誤提示、正確群組和成功摘要')
        ui(message: message) { tool.prompt }
        R.expect(model.entities.grep(Sketchup::Group) == groups && edge.valid?, '取消輸入不可增加物件')
        { dialogs: inputs, summary: messages.last, output: groups.first.name }
      end
    end
  end

  def preview_dialog(tool, model)
    R.fixture(model, '先檢查端部和面數，取消保留原始線') do
      edge = R.source(model) { |ents| ents.add_line(R.point(0, 0, 0), R.point(500, 0, 0)) }
      selection(model, [edge])
      screens = 0
      messages = []
      input = lambda do |_, defaults, *_|
        screens += 1
        next nil unless screens == 1

        defaults.dup.tap do |entry|
          entry[0] = tool::SHAPE_MODES.to_h[:rect]
          entry[1] = '2 in'
          entry[7] = tool::CAP_MODES.to_h[:open]
          entry[8] = tool::PLAN_ACTION
        end
      end
      with_defaults(tool) { ui(input: input, message: ->(text, *) { messages << text; IDOK }) { tool.prompt } }
      R.expect(screens == 2 && edge.valid? && model.entities.grep(Sketchup::Group).empty?, '預先檢查或取消改動了模型')
      R.expect(messages.any? { |m| m.include?('4 個面') && m.include?('8 條開口邊') }, '預先檢查未回報端部與面數')
      { faces: 4, open_edges: 8, geometries_written: 0 }
    end
  end

  def warning_cancel(tool, model)
    R.fixture(model, '重負載提示取消後原始線全部保留') do
      edges = make_path(model, 210)
      announcements = []
      result = ui(message: ->(text, *) { announcements << text; IDCANCEL }) do
        tool.apply(edges, tool::DEF)
      end
      R.expect(result[:cancelled] && announcements.length == 1 &&
               model.entities.grep(Sketchup::Group).empty? && edges.all?(&:valid?),
               '需要取消結果、無輸出且原始線全部有效')
      { source_edges: edges.length, output_groups: 0, prompt: announcements.first }
    end
  end

  def model_stamp_failure(tool, model)
    R.fixture(model, '戳印中途發現寫入失敗須復原群組及模型屬性') do
      before = 'quality-test-before-write'
      edge = R.source(model) do |ents|
        model.set_attribute('StudioX4', 'version', before)
        ents.add_line(R.point(0, 0, 0), R.point(600, 0, 0))
      end
      original = StudioX4.method(:stamp_model!)
      calls = 0
      written = nil
      StudioX4.define_singleton_method(:stamp_model!) do |*args|
        calls += 1
        original.call(*args)
        written = model.get_attribute('StudioX4', 'version')
        false
      end
      begin
        result = tool.apply([edge], tool::DEF, true)
      ensure
        StudioX4.define_singleton_method(:stamp_model!, original)
      end
      R.expect(calls == 1 && written == tool::VERSION && !result[:ok] && edge.valid? &&
               model.entities.grep(Sketchup::Group).empty? && model.get_attribute('StudioX4', 'version') == before,
               '戳印回報失敗後不可留群組或改動原屬性')
      { attempted_version: written, restored_version: before, output_groups: 0, source_edges: 1 }
    end
  end

  def topology_fault(tool, model)
    R.fixture(model, '端面數正確但接面異常時須取消整批') do
      edge = R.source(model) { |ents| ents.add_line(R.point(0, 0, 0), R.point(680, 0, 0)) }
      original = tool.method(:finish_edges)
      tool.define_singleton_method(:finish_edges) do |ents|
        ents.add_line(R.point(10, 500, 0), R.point(150, 500, 0))
        original.call(ents)
      end
      begin
        result = tool.apply([edge], tool::DEF, true)
      ensure
        tool.define_singleton_method(:finish_edges, original)
      end
      R.expect(!result[:ok] && edge.valid? && model.entities.grep(Sketchup::Group).empty?,
               '孤立邊會令拓撲不成立，不能留下群組或回報成功')
      { failure: result[:msg], output_groups: 0 }
    end
  end

  def undo_repeat(tool, model)
    R.fixture(model, '重複轉換及分別一次復原') do
      edge = R.source(model) { |ents| ents.add_line(R.point(0, 0, 0), R.point(600, 0, 0)) }
      a, b = Array.new(2) { tool.apply([edge], tool::DEF.merge(shape: :square, size_a: 60), true) }
      results = [a, b].map { |result| R.volume_mm3(result, 6, 2_160_000.0) }
      Sketchup.undo
      R.expect(edge.valid? && model.entities.grep(Sketchup::Group).length == 1,
               '第一次復原只移除最後一次產物')
      Sketchup.undo
      R.expect(edge.valid? && model.entities.grep(Sketchup::Group).empty?, '第二次復原保留中心線')
      { repeated: results, undo_count: 2, remaining_source_edges: 1 }
    end
  end

  def make_path(model, count)
    pts = (0..count).map { |i| R.point(i * 100, 120 * Math.sin(i * 0.10), 0) }
    R.source(model) { |ents| ents.add_edges(pts) }
  end

  def benchmark(tool, model, samples = 5)
    count = 64
    sides = 24
    edges = make_path(model, count)
    length = edges.sum { |edge| edge.length.to_f / 1.mm }
    volume = sides * 25**2 * Math.sin(2 * Math::PI / sides) * length / 2
    results = Array.new(samples + 1) do
      GC.start
      time = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      result = tool.apply(edges, tool::DEF.merge(segs: sides), true)
      duration = 1000 * (Process.clock_gettime(Process::CLOCK_MONOTONIC) - time)
      evidence = R.volume_mm3(result, count * sides + 2, volume)
      R.expect(result[:miters] == count - 1, '每次都應有 63 個斜接')
      R.source(model) { result[:group].erase! }
      [duration.round(2), evidence]
    end.drop(1)
    times = results.map(&:first)
    { full_median_ms: times.sort[times.length / 2], full_samples_ms: times,
      faces: count * sides + 2, miters: count - 1, volume_mm3: results.last[1][:volume_mm3] }
  ensure
    R.clean(model)
  end

  def run(model = Sketchup.active_model, scratch_path: nil, tool: StudioX4::Tubes, bench_only: false)
    permitted = model && (scratch_path ? model.path == scratch_path : model.path.empty?)
    unless permitted && model == Sketchup.active_model && !model.active_path && model.entities.length.zero?
      return { ok: false, error: '請使用指定的空白測試模型。' }
    end

    planned = R.benchmark(tool: tool)
    full = R.check('五次完整寫入計時與獨立體積') { benchmark(tool, model) }
    basic = if bench_only
              []
            else
              [transformed_component(tool, model, false), transformed_component(tool, model, true),
               shared_path(tool, model), stale_prompt(tool, model, false), stale_prompt(tool, model, true),
               foreign_entity(tool, model), entry_dialogs(tool, model), preview_dialog(tool, model), warning_cancel(tool, model),
               model_stamp_failure(tool, model), topology_fault(tool, model), undo_repeat(tool, model)]
            end
    { version: tool::VERSION, fingerprint: tool.fingerprint, planned: planned,
      full: full, checks: basic, ok: full[:ok] && basic.all? { |item| item[:ok] } }
  end

  private :ui, :selection, :with_defaults, :xyz, :bounds, :affine_fixture, :transformed_component,
          :shared_path, :stale_prompt, :foreign_entity, :entry_dialogs, :preview_dialog, :warning_cancel,
          :model_stamp_failure, :topology_fault, :undo_repeat, :make_path, :benchmark
end
