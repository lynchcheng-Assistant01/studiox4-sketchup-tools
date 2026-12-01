# X4 線轉管 v1.2.0 的回歸與效能測試。
# 在 SketchUp 載入後，X4TubesRegression.run 只會使用全新、未儲存的空白模型。
# X4TubesRegression.benchmark 不修改模型，也可在 1.1.0 上執行。
require 'json'

module X4TubesRegression
  class Failure < StandardError; end

  def self.expect(condition, message)
    raise Failure, message unless condition
  end

  def self.check(name)
    { name: name, ok: true, evidence: yield }
  rescue StandardError => e
    { name: name, ok: false, problem: e.message, error: e.class.name,
      location: e.backtrace.first }
  end

  def self.report(tool, cases)
    { ok: cases.all? { |entry| entry[:ok] }, version: tool::VERSION, cases: cases }
  end

  def self.defaults(tool)
    check('部分參數的預設值') do
      result = tool.sanitize(shape: :rect)
      expect(result[:size_a_mm] == 50.0 && result[:size_b_mm] == 100.0 &&
             result[:segs] == 16 && result[:rot] == 0.0, '缺省尺寸應為 50×100 mm，分段數 16')
      result.values_at(:size_a_mm, :size_b_mm, :segs, :rot)
    end
  end

  def self.validation(tool)
    check('拒絕無效尺寸及分段') do
      inputs = [
        { size_a: '50mmx' }, { size_a: Float::NAN }, { size_b: -10, shape: :rect },
        { size_a: 1_000_000 }, { segs: 12.5 }, { segs: 97 }, { align: :missing }
      ]
      inputs.each do |input|
        rejected = false
        begin
          tool.sanitize(tool::DEF.merge(input))
        rescue ArgumentError
          rejected = true
        end
        expect(rejected, "參數 #{input.inspect} 應有明確的錯誤提示")
      end
      size = tool.sanitize(size_a: '63.5')[:size_a_mm]
      expect(size == 63.5, '應保留輸入的小數尺寸')
      inputs.length
    end
  end

  def self.point(x, y, z)
    Geom::Point3d.new(x.mm, y.mm, z.mm)
  end

  def self.source(model)
    model.start_operation('X4 線轉管測試輸入', true)
    response = yield model.active_entities
    model.commit_operation
    response
  rescue StandardError
    model.abort_operation
    raise
  end

  def self.clean(model)
    model.active_path = nil unless Array(model.active_path).empty?
    entities = model.entities
    return if entities.length.zero?

    model.start_operation('清除 X4 線轉管測試幾何', true)
    entities.erase_entities(entities.to_a)
    model.commit_operation
  rescue StandardError
    model.abort_operation
    raise
  end

  def self.fixture(model, name)
    check(name) do
      begin
        yield
      ensure
        clean(model)
      end
    end
  end

  def self.volume_mm3(result, faces, expected)
    expect(result[:ok], result[:msg])
    group = result.fetch(:group)
    actual_faces = group.entities.grep(Sketchup::Face).length
    expect(actual_faces == faces, "預期 #{faces} 個面，實際 #{actual_faces} 個")
    incidents = group.entities.grep(Sketchup::Edge).map { |edge| edge.faces.length }
    expect(incidents.all? { |count| count == 2 }, "有 #{incidents.count { |count| count != 2 }} 條邊未接兩面")
    volume = group.volume / (1.mm**3)
    expect((volume - expected).abs <= expected * 0.0005,
           "預期體積 #{expected} mm³，實際 #{volume} mm³")
    { faces: actual_faces, volume_mm3: volume.round(3) }
  end

  def self.nested_seam(tool, model)
    fixture(model, '巢狀群組的接點依容差焊接') do
      groups = source(model) do |ents|
        g1 = ents.add_group
        g1.entities.add_line(point(0, 0.010, 0), point(500, 0.010, 0))
        g2 = ents.add_group
        g2.transform!(Geom::Transformation.translation([500.mm, 0.027.mm, 0]))
        child = g2.entities.add_group
        child.entities.add_line(point(0, 0, 0), point(0, 500, 0))
        [g1, g2]
      end
      result = tool.apply(groups, tool::DEF.merge(shape: :rect), true)
      expect(result[:ok] && result[:miters] == 1, '座標跨量化格的 0.017 mm 端點差應視為同一接點')
      volume_mm3(result, 10, 5_000_000.0)
    end
  end

  def self.quantization_gap(tool, model)
    fixture(model, '保留超出 SketchUp 容差的微小空隙') do
      groups = source(model) do |ents|
        first = ents.add_group
        first.entities.add_line(point(-500, -0.012, -0.012), point(-0.012, -0.012, -0.012))
        second = ents.add_group
        second.entities.add_line(point(0.012, 0.012, 0.012), point(0.012, 600, 0.012))
        [first, second]
      end
      segments = tool.collect_segments(groups)
      expect(segments.length == 2 && (segments[0].drop(2) & segments[1].drop(2)).empty?,
             '同一量化格內實際相距 0.0416 mm 的兩點應保持分離')
      { segments: segments.length, endpoint_gap_mm: Math.sqrt(3) * 0.024 }
    end
  end

  def self.reversed_edge(tool, model)
    fixture(model, '逆向中心線的矩形接縫') do
      edges = source(model) do |ents|
        [ents.add_line(point(0, 0, 0), point(600, 0, 0)),
         ents.add_line(point(600, -600, 0), point(600, 0, 0))]
      end
      result = tool.apply(edges, tool::DEF.merge(shape: :rect, align: :upright), true)
      expect(result[:ok] && result[:miters] == 1, '方向相反的端點索引仍可形成同一斜接')
      volume_mm3(result, 10, 6_000_000.0)
    end
  end

  def self.straight_through(tool, model)
    fixture(model, '不加接頭的反向三角斷面仍保留直通') do
      edges = source(model) do |ents|
        [ents.add_line(point(0, 0, 0), point(-600, 0, 0)),
         ents.add_line(point(0, 0, 0), point(600, 0, 0))]
      end
      result = tool.apply(edges, tool::DEF.merge(segs: 3, joint: :none, align: :upright), true)
      # 正三角形面積 = 3√3 r²/4，兩段總長 1,200 mm。
      volume_mm3(result, 8, 3 * Math.sqrt(3) * 25**2 * 1_200 / 4.0)
    end
  end

  def self.plan_budget(tool, model)
    fixture(model, '大批次即使靜默執行也先拒絕') do
      edges = source(model) do |ents|
        pts = (0..2_084).map { |i| point(i * 100, 0, 0) }
        ents.add_edges(pts)
      end
      before = model.entities.length
      expect(edges.length == 2_084, '壓力測試的原始中心線數量有誤')
      result = tool.apply(edges, tool::DEF.merge(segs: 96), true)
      expect(!result[:ok] && model.entities.length == before, '超過 20 萬面應在產生幾何前拒絕')
      { centerlines: edges.length, minimum_faces: edges.length * 96 }
    end
  end

  def self.rollback(tool, model)
    fixture(model, '寫入中斷時回復整次轉換') do
      edge = source(model) { |ents| ents.add_line(point(0, 0, 0), point(600, 0, 0)) }
      before = model.entities.to_a
      original = tool.method(:add_oriented_face)
      count = 0
      tool.define_singleton_method(:add_oriented_face) do |*args|
        count += 1
        raise ArgumentError, '測試中止第三個面' if count == 3

        original.call(*args)
      end
      begin
        result = tool.apply([edge], tool::DEF, true)
      ensure
        tool.define_singleton_method(:add_oriented_face, original)
      end
      expect(count == 3 && !result[:ok] && model.entities.to_a == before && edge.valid?,
             '第三面中斷後應保留原始線條，並移除前兩個面與輸出群組')
      { attempted_face: count, original_entities: before.length }
    end
  end

  def self.miter_only(tool, model)
    fixture(model, '只做斜接且保留三通支管') do
      edges = source(model) do |ents|
        c = point(600, 0, 0)
        [ents.add_line(point(0, 0, 0), c),
         ents.add_line(c, point(1_200, 0, 0)),
         ents.add_line(c, point(600, 600, 0)),
         ents.add_line(point(1_200, 0, 0), point(1_200, -600, 0))]
      end
      result = tool.apply(edges, tool::DEF.merge(shape: :rect, joint: :miter), true)
      expect(result[:ok] && result[:miters] == 2 && result[:joints].zero?,
             '需要一直通、一斜接、無節點實體')
      volume_mm3(result, 20, 12_000_000.0)
    end
  end

  def self.open_pipe(tool, model)
    fixture(model, '開口結果分別呈列管壁、開口和中心線長度') do
      edge = source(model) { |ents| ents.add_line(point(0, 0, 0), point(630, 0, 0)) }
      result = tool.apply([edge], tool::DEF.merge(cap: :open, segs: 12, size_a: 63.5), true)
      expect(result[:ok], result[:msg])
      expect(result[:faces_made] == 12 && result[:boundary_edges] == 24 &&
             result[:nonmanifold_edges].zero? && (result[:path_mm] - 630).abs < 0.001,
             '12 段圓管需 12 側面、兩端合計 24 條開口邊、中心線 630 mm')
      text = tool.result_text(result)
      expect(text.include?('開口') && !text.include?('破邊') && result[:group].name.include?('63.5'),
             '刻意留開口不應被稱為破邊，名稱應保留 63.5 mm')
      { faces: result[:faces_made], open_edges: result[:boundary_edges],
        group: result[:group].name, message: text }
    end
  end

  def self.run(model = Sketchup.active_model, tool: StudioX4::Tubes)
    unless model && model == Sketchup.active_model && model.path.empty? &&
           Array(model.active_path).empty? && model.entities.length.zero?
      return { ok: false, problems: ['請開啟全新、未儲存的空白 SketchUp 模型。'] }
    end

    report(tool, [defaults(tool), validation(tool), nested_seam(tool, model),
                  quantization_gap(tool, model), reversed_edge(tool, model),
                  straight_through(tool, model), plan_budget(tool, model),
                  rollback(tool, model), miter_only(tool, model), open_pipe(tool, model)])
  end

  def self.benchmark(tool: StudioX4::Tubes, samples: 5, count: 240)
    points = (0..count).map { |i| point(i * 100, 130 * Math.sin(i * 0.03), 0) }
    segments = points.each_cons(2).map { |a, b| [a, b, tool.vkey(a), tool.vkey(b)] }
    options = tool.sanitize(tool::DEF.merge(segs: 64))
    last = tool.build(segments, options)
    times = Array.new(samples) do
      GC.start
      start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      last = tool.build(segments, options)
      ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - start) * 1_000).round(2)
    end
    { version: tool::VERSION, segments: count, planned_faces: last[:nfaces], miters: last[:miters],
      median_ms: times.sort[times.length / 2], samples_ms: times }
  end
end

# 純 Ruby 可檢查參數，幾何與 SketchUp 操作由上方整合測試驗證。
if $PROGRAM_NAME == __FILE__ && !defined?(Sketchup)
  module Sketchup
    def self.require(_); end
  end

  class Numeric
    def mm
      to_f / 25.4
    end
  end

  def file_loaded?(_)
    true
  end

  load ARGV.fetch(0, File.join(__dir__, 'studiox4_tubes', 'main.rb'))
  tool = StudioX4::Tubes
  result = X4TubesRegression.report(tool, [X4TubesRegression.defaults(tool), X4TubesRegression.validation(tool)])
  puts JSON.pretty_generate(result)
  exit(result[:ok] ? 0 : 1)
end
