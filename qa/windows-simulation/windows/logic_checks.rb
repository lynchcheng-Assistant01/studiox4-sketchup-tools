# frozen_string_literal: true
# Only numeric Ruby methods. There is intentionally no Geom substitute.
module WindowsLogic
  extend self

  def number(value, expected, tolerance = 1e-8)
    raise "Expected #{expected}, received #{value}" unless (value - expected).abs <= tolerance

    value
  end

  def case_result(plugin, title)
    { plugin: plugin, case: title, ok: true, details: yield }
  rescue StandardError => error
    { plugin: plugin, case: title, ok: false, error: error.message, type: error.class.name }
  end

  def rejection(error)
    yield
    raise 'Invalid value was accepted'
  rescue error => failure
    failure.message
  end

  def tiles
    tile = StudioX4::FaceTiles
    [
      case_result('tiles', '模數、勾縫調整與毫米數') do
        options = tile.sanitize(mod_u: '600.5', mod_v: '300', grout: '100', tile_t: 10, base_t: 20)
        number(options[:mod_u_mm], 600.5)
        number(options[:grout_mm], 30.0)
        raise 'Missing grout adjustment' unless options[:adjustments].any? { |text| text.include?('勾縫') }

        options[:adjustments]
      end,
      case_result('tiles', '無效文字與非有限數值') do
        values = ['75abc', Float::NAN, Float::INFINITY]
        values.map { |v| rejection(tile::GenerationError) { tile.sanitize(mod_u: v, mod_v: 600) } }
      end,
      case_result('tiles', '矩形裁切與半平面面積') do
        source = [[0.0, 0.0], [10.0, 0.0], [10.0, 10.0], [0.0, 10.0]]
        clipped = tile.sh_clip(source, 2, 3, 7, 8)
        cut = tile.clip_halfplane(clipped, 0, 1, 0, 5)
        { intersect_area: number(tile.area2d(clipped), 25), clipped_area: number(tile.area2d(cut), 10) }
      end,
      case_result('tiles', '空輪廓和方形辨識') do
        raise 'Empty clipping produced points' unless tile.clip_halfplane([], 0, 1, 0, 2).empty?

        rect = tile.aligned_bounds([[2, 3], [5, 3], [5, 9], [2, 9]])
        raise 'Wrong rectangle bounds' unless rect == [2, 3, 5, 9]

        rect
      end
    ]
  end

  def fillet
    fillet = StudioX4::Fillet
    [
      case_result('fillet', '圓角科學記號與整數分段') do
        opts = fillet.sanitize(kind: :fillet, size: '2.55e1', segs: '8')
        number(opts[:size_mm], 25.5)
        number(opts[:segs], 8)
        opts.values_at(:size_mm, :segs)
      end,
      case_result('fillet', '倒角僅需一個平面分段') do
        opts = fillet.sanitize(kind: :chamfer, size: '100.25', segs: 'ignored')
        raise 'Wrong chamfer mode' unless opts[:kind] == :chamfer && opts[:segs] == 1

        number(opts[:size_mm], 100.25)
      end,
      case_result('fillet', '零尺寸、過大尺寸與小數分段拒絕') do
        checks = [{ size: '0' }, { size: '100001' }, { size: '1e309' }, { segs: '8.5' }, { segs: '97' }]
        checks.map do |opts|
          rejection(ArgumentError) { fillet.sanitize({kind: :fillet, size: '50', segs: '8'}.merge(opts)) }
        end
      end,
      case_result('fillet', '奇異的三元聯立拒絕') do
        value = fillet::Solid.solve3([1.0, 1, 1, 1, 1, 1, 1, 1, 1], [1, 2, 3])
        raise 'Singular matrix returned a point' unless value.nil?

        { singular: true }
      end
    ]
  end

  def louvres
    louvres = StudioX4::Louvres
    [
      case_result('louvres', '自訂角度正規化及尺寸') do
        opts = louvres.sanitize(dir: :custom, dir_deg: -15, width: '20.5', depth: '40')
        number(opts[:dir_deg], 165.0)
        number(opts[:width_mm], 20.5)
        opts.values_at(:dir_deg, :width_mm, :depth_mm)
      end,
      case_result('louvres', '旋轉葉片斷面的數學面積與高度') do
        opts = louvres.sanitize(width: 20, depth: 40, tilt: 30, side: :middle)
        points, height = louvres.blade_section(opts)
        area = points.each_with_index.sum do |(x, y), i|
          x2, y2 = points[(i + 1) % points.length]
          x * y2 - x2 * y
        end.abs * 0.5 * 25.4**2
        expected_height = 40 * Math.sin(Math::PI / 6) + 20 * Math.cos(Math::PI / 6)
        { cross_section_area_mm2: number(area, 800), height_mm: number(height * 25.4, expected_height) }
      end,
      case_result('louvres', '起點、置中、終點及放不下的排數') do
        starts = [:start, :center, :end].map { |side| louvres.row_layout(10, 110, 20, 30, side, 0.001) }
        raise 'Wrong row alignment' unless starts == [[3, 10], [3, 20.0], [3, 30.0]]
        raise 'Narrow opening allows a row' unless louvres.row_layout(0, 19, 20, 30, :start, 0.001)[0].zero?

        starts
      end,
      case_result('louvres', '非有限、傾角或間距超界') do
        [{ width: Float::NAN }, { gap: -1 }, { tilt: 86 }, { depth: 'abc' }].map do |opts|
          rejection(ArgumentError) { louvres.sanitize(opts) }
        end
      end
    ]
  end

  def tubes
    tubes = StudioX4::Tubes
    [
      case_result('tubes', '部分設定帶入預設尺寸和分段') do
        opts = tubes.sanitize(shape: :rect, joint: :miter)
        values = opts.values_at(:size_a_mm, :size_b_mm, :segs, :joint)
        raise 'Unexpected defaults' unless values == [50.0, 100.0, 16, :miter]

        values
      end,
      case_result('tubes', '矩形旋轉與圓斷面面積') do
        rectangle = tubes.sanitize(shape: :rect, size_a: 63.5, size_b: 40, rot: 73)
        circle = tubes.sanitize(shape: :circle, size_a: 50, segs: 16)
        expected = 16 * 25**2 * Math.sin(2 * Math::PI / 16) / 2
        { rectangle: number(tubes.profile_area(rectangle) * 25.4**2, 2540),
          circle: number(tubes.profile_area(circle) * 25.4**2, expected) }
      end,
      case_result('tubes', '圓形分段、長度與非法模式') do
        inputs = [{ segs: 5.5 }, { segs: 97 }, { size_a: -1 }, { size_a: Float::NAN }, { align: :unknown }]
        inputs.map { |opts| rejection(ArgumentError) { tubes.sanitize(opts) } }
      end,
      case_result('tubes', '封口與開口的規劃面數上界') do
        edges = Array.new(5)
        graph = { junction: [1, 2, 3], other: [1, 2] }
        auto = tubes.face_estimate(edges, tubes.sanitize(shape: :square), graph)
        uncapped = tubes.face_estimate(edges, tubes.sanitize(shape: :square, cap: :open, joint: :miter), graph)
        raise 'Wrong estimate' unless auto == [26, 36] && uncapped == [20, 20]

        [auto, uncapped]
      end
    ]
  end

  def run
    tiles + fillet + louvres + tubes
  end
end
