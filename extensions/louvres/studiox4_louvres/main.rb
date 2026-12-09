# ============================================================================
#  X4格柵/百葉系統 (StudioX4 Louvres & Screens)
#  © 2026 StudioX4 乘四建築師事務所 — https://www.studiox4.com
#  作者：程禮譽 Lynch Cheng / StudioX4
# ============================================================================
#
# 選一個（或多個）面 → 設定參數 → 長出格柵／百葉。葉片是 3D 實體。
#
# 依來源面的外輪廓與洞口，裁切水平或傾斜的葉片截面。
# 只建封閉外殼，截面計算見 section_mesh.rb。

# ⚠ 一律用 Sketchup.require 且不帶副檔名 —— Extension Warehouse 加密後檔案會變 .rbe。
Sketchup.require(File.join(File.dirname(__FILE__), 'studiox4_shared'))
Sketchup.require(File.join(File.dirname(__FILE__), 'update_entry'))
Sketchup.require(File.join(File.dirname(__FILE__), 'section_mesh'))

module StudioX4
module Louvres

  VERSION    = '2.5.0'
  TOOLNAME   = 'X4格柵/百葉系統'
  AUTHOR     = defined?(StudioX4::AUTHOR)     ? StudioX4::AUTHOR     : 'StudioX4 乘四建築師事務所'
  URL        = defined?(StudioX4::URL)        ? StudioX4::URL        : 'https://www.studiox4.com'
  COPYRIGHT  = defined?(StudioX4::COPYRIGHT)  ? StudioX4::COPYRIGHT  : '© 2026 StudioX4'
  STAMP_DICT = defined?(StudioX4::STAMP_DICT) ? StudioX4::STAMP_DICT : 'StudioX4'

  MIN_MM   = 0.5
  MAX_MM   = 10_000.0
  MAX_TILT = 85.0        # 再大就快跟面平行了
  WARN_N   = 2000        # 葉片數量提醒
  MAX_ROWS = 20_000
  PRECISE_CACHE_FACES = 2_000
  DIMENSION_FIELDS = %i[width depth gap].freeze
  METRIC_UNITS_MM = { 'mm' => 1.0, 'cm' => 10.0, 'm' => 1000.0 }.freeze
  PROMPT_ACTIONS = ['產生實體', '只檢查列數'].freeze

  MAT_KEY = '格柵'
  MAT_RGB = [196, 198, 200]

  # 方向：水平 0°、垂直 90°、中間任意角度
  DIR_MODES = [
    [:horizontal, '水平（0 度）'],
    [:vertical,   '垂直（90 度）'],
    [:custom,     '自訂角度（用下面那格填）']
  ]
  SIDE_MODES = [
    [:front,  '面的前面'],
    [:middle, '面的中間'],
    [:back,   '面的背面']
  ]
  ALIGN_MODES = [
    [:start,  '從起點排'],
    [:center, '置中'],
    [:end,    '貼終點']
  ]
  FIELD_LABELS = {
    dir: '方向',
    dir_deg: '自訂方向角度（°）',
    width: '格柵面寬（cm）',
    depth: '格柵深度（cm）',
    gap: '格柵淨間隔（cm）',
    tilt: '葉片傾角（°）',
    side: '格柵起始面',
    align: '格柵排列對齊'
  }.freeze

  DEF = { dir: :horizontal, dir_deg: 0.0, width: 20.0, depth: 40.0,
          gap: 20.0, tilt: 0.0, side: :front, align: :start }.freeze

  FacePlan = Struct.new(:origin, :run, :span, :normal, :mesh, :start, :rows, :work_estimate)

  # ---- 除錯掛勾（測試腳本用）----
  def self.dbg=(pr); @dbg = pr; end
  def self.dbg(m); @dbg.call(m) if @dbg; end

  def self.mm(v); v.to_f.mm; end
  def self.to_mm(len); len.to_f / 1.mm; end
  def self.cm_text(millimetres); format('%.12g', millimetres.to_f / 10.0); end
  def self.vscale(v, k); Geom::Vector3d.new(v.x * k, v.y * k, v.z * k); end
  def self.vsub(a, b);   Geom::Vector3d.new(a.x - b.x, a.y - b.y, a.z - b.z); end

  def self.unit(v)
    return nil unless v
    l = v.length.to_f
    return nil if l < 1e-9
    Geom::Vector3d.new(v.x / l, v.y / l, v.z / l)
  end

  def self.material(model)
    StudioX4.material(model, MAT_KEY, MAT_RGB)
  end

  def self.roof_axis(face, normal)
    preferred = nil
    best_rank = nil
    face.outer_loop.edges.each do |edge|
      vector = vsub(edge.end.position, edge.start.position)
      direction = unit(vsub(vector, vscale(normal, vector % normal)))
      next unless direction

      sign = direction.x.abs < 1e-9 ? direction.y : direction.x
      direction = vscale(direction, -1.0) if sign.negative?
      rank = [edge.length.to_f.round(9), direction.x.abs.round(9), direction.y.round(9)]
      next if best_rank && (rank <=> best_rank) <= 0

      preferred = direction
      best_rank = rank
    end
    preferred || unit(vsub(Geom::Vector3d.new(1, 0, 0), vscale(normal, normal.x)))
  end

  # ============================ 面的座標系 ============================
  # n = 面的法向（＝「前」）／hh = 面內的水平軸／vv = 面內的「上」
  # 水平面（棚架那種）沒有「上」可言 → 用最長邊當 hh。
  def self.frame(face)
    n = face.normal
    z = Geom::Vector3d.new(0, 0, 1)
    hh = n.z.abs > 0.999 ? roof_axis(face, n) : unit(z * n)
    return nil unless hh
    vv = unit(n * hh)
    return nil unless vv
    { n: n, hh: hh, vv: vv, org: face.bounds.center.project_to_plane(face.plane) }
  end

  # 方向角 θ：葉片長向 run = cosθ·hh + sinθ·vv；排列方向 span 與它垂直。
  # θ=0 → 水平葉片、往上排；θ=90 → 垂直葉片、往側邊排。
  def self.axes(fr, deg)
    t = deg * Math::PI / 180.0
    c = Math.cos(t); s = Math.sin(t)
    run  = unit(Geom::Vector3d.new(fr[:hh].x * c + fr[:vv].x * s,
                                   fr[:hh].y * c + fr[:vv].y * s,
                                   fr[:hh].z * c + fr[:vv].z * s))
    span = unit(fr[:n] * run)
    [run, span]
  end

  # ============================ 葉片斷面 ============================
  # 回傳 [斷面多邊形 [[x(法向), y(span)], …], 沿 span 佔的高度 bh]
  #   矩形 = 深度 × 面寬，繞葉片長軸轉 tilt 度，再依「起始面」前後位移。
  def self.blade_section(o)
    a  = o[:tilt] * Math::PI / 180.0
    ca = Math.cos(a); sa = Math.sin(a)
    dp = o[:depth]
    wd = o[:width]
    return nil if dp <= mm(0.05) || wd <= mm(0.05)
    rect = [[0.0, 0.0], [dp, 0.0], [dp, wd], [0.0, wd]]
    rot = rect.map { |x, y| [x * ca + y * sa, -x * sa + y * ca] }
    xs = rot.map { |p| p[0] }
    ys = rot.map { |p| p[1] }
    shift = case o[:side]
            when :front  then -xs.min
            when :back   then -xs.max
            else              -(xs.min + xs.max) * 0.5
            end
    [rot.map { |x, y| [x + shift, y - ys.min] }, ys.max - ys.min]
  end

  def self.row_layout(qmin, qmax, height, pitch, align, tol)
    available = qmax - qmin - height
    return [0, qmin] if available < -tol

    count = ((available + tol) / pitch).floor + 1
    margin = [available - (count - 1) * pitch, 0.0].max
    offset = case align
             when :center then margin * 0.5
             when :end    then margin
             else              0.0
             end
    [count, qmin + offset]
  end

  def self.face_plan(face, options, height, pitch)
    fr = frame(face)
    raise '無法取得來源面的排列方向。' unless fr
    run, span = axes(fr, options[:dir_deg])
    loops = face.loops.map do |loop|
      loop.vertices.map do |vertex|
        d = vertex.position - fr[:org]
        [(d % run).to_f, (d % span).to_f]
      end
    end
    low, high = loops.flat_map { |points| points.map(&:last) }.minmax
    rows, start = row_layout(low, high, height, pitch, options[:align], mm(0.05).to_f)
    # Overlapping aperture bands can have far more faces than the row count.
    # This conservative estimate is used only for a cancellable UI warning.
    estimate = rows * 6 + loops.sum(&:length) * loops.length * 4
    FacePlan.new(fr[:org], run, span, fr[:n], SectionMesh.new(loops), start, rows, estimate)
  end

  def self.solid_face(writer, points)
    vertices = points.uniq
    raise '裁切面小於可建模的精度。' if vertices.length < 3
    face = writer.add_face(vertices)
    raise 'SketchUp 無法寫入裁切面。' unless face && face.valid?
    # SketchUp can reverse newly inserted bottom faces on the ground plane.
    # Match the orientation of our closed shell, including collinear outline points.
    origin = vertices.first
    nx = ny = nz = 0.0
    vertices.drop(1).each_cons(2) do |a, b|
      cross = (a - origin) * (b - origin)
      nx += cross.x
      ny += cross.y
      nz += cross.z
    end
    normal = Geom::Vector3d.new(nx, ny, nz)
    raise '葉片輪廓沒有可用面積。' if normal.length.to_f <= 1e-12
    face.reverse! if (face.normal % normal).negative?
    face
  end

  def self.write_polygons(writer, polygons, plan, origin, scale)
    points = {}
    polygons.each do |polygon|
      vertices = polygon.map do |key|
        points[key] ||= begin
          s, q, d = key
          Geom::Point3d.new(origin.x + scale * (plan.run.x * s + plan.span.x * q + plan.normal.x * d),
                            origin.y + scale * (plan.run.y * s + plan.span.y * q + plan.normal.y * d),
                            origin.z + scale * (plan.run.z * s + plan.span.z * q + plan.normal.z * d))
        end
      end
      solid_face(writer, vertices)
    end
  end

  def self.write_group(entities, material, plan, row, polygons, scale, parts: plan.mesh.parts)
    group = entities.add_group
    group.name = StudioX4.gname('葉片', row.to_s)
    origin = scale == 1.0 ? plan.origin : ORIGIN
    if parts
      parts.each_with_index do |part, i|
        solid = group.entities.add_group
        solid.name = "分件 #{i + 1}"
        write_batch(solid.entities, material) { |writer| write_polygons(writer, part, plan, origin, scale) }
      end
    else
      write_batch(group.entities, material) { |writer| write_polygons(writer, polygons, plan, origin, scale) }
    end
    if scale > 1.0
      group.transformation = Geom::Transformation.translation(plan.origin) * Geom::Transformation.scaling(1.0 / scale)
    end
  end

  def self.write_face_rows(entities, plan, section, pitch, material, separate, budget)
    precise = []
    cached_faces = 0
    segments = 0
    emit = lambda do |writer|
      plan.rows.times do |i|
        polygons = plan.mesh.row(plan.start + i * pitch, section, remaining: budget)
        raise "第 #{i + 1} 列與來源面沒有可建模的交集。" if polygons.empty?
        parts = plan.mesh.parts
        part_faces = parts&.sum(&:length)
        budget -= part_faces || polygons.length
        segments += plan.mesh.pieces
        # SketchUp welds nearby vertices when they are first written. A
        # scaled definition preserves small details at the real model size.
        size = plan.mesh.detail_size
        scale = size < mm(0.1).to_f ? [1.0 / size, 1.0].max : 1.0
        if separate
          write_group(entities, material, plan, i + 1, polygons, scale)
        elsif scale > 1.0 || parts
          # Wait until the current EntitiesBuilder releases the parent.
          cost = polygons.length + part_faces.to_i
          if cached_faces + cost <= PRECISE_CACHE_FACES
            precise << [i, scale, polygons, parts]
            cached_faces += cost
          else
            precise << [i, scale]
          end
        else
          write_polygons(writer, polygons, plan, plan.origin, 1.0)
        end
      end
    end
    separate ? emit.call(nil) : write_batch(entities, material, &emit)
    precise.each do |index, scale, polygons, parts|
      unless polygons
        polygons = plan.mesh.row(plan.start + index * pitch, section)
        parts = plan.mesh.parts
      end
      write_group(entities, material, plan, index + 1, polygons, scale, parts: parts)
    end
    [segments, budget]
  end

  def self.write_batch(entities, material, &block)
    entities.respond_to?(:build) ? entities.build(&block) : block.call(entities)
    entities.grep(Sketchup::Face).each { |face| face.material = material } if material
    entities.grep(Sketchup::Edge).each do |edge|
      faces = edge.faces
      unless faces.length == 2 && edge.reversed_in?(faces[0]) != edge.reversed_in?(faces[1])
        raise '葉片出現開口或面方向不一致。'
      end
      next unless (faces[0].normal % faces[1].normal) > 1.0 - 1e-9
      edge.soft = true
      edge.smooth = true
    end
  end

  def self.edit_problem(model, faces)
    return '使用中的模型已切換，請重新選取來源面。' unless model == Sketchup.active_model
    path = Array(model.active_path)
    return '目前的編輯範圍已鎖定。' if path.any?(&:locked?)
    if path.any? { |instance| instance.definition.instances.length > 1 }
      return '目前正在編輯共用元件。請先將該實例及共用的上層設為唯一，再生成格柵。'
    end
    unless faces.all? { |face| face.valid? && face.parent == model.active_entities.parent }
      return '請在目前編輯範圍內選取所有來源面。'
    end
    nil
  end

  def self.source_signature(model, faces)
    geometry = faces.map do |face|
      [face.normal.to_a, face.loops.map { |loop| loop.vertices.map { |vertex| vertex.position.to_a } }]
    end
    [Array(model.active_path).dup, model.edit_transform.to_a.dup, geometry]
  end

  def self.generate(faces, opts = {}, silent = false, mode = :write)
    model = Sketchup.active_model
    return { ok: false, msg: '找不到開啟中的 SketchUp 模型。' } unless model
    o = sanitize(opts)
    faces = Array(faces).uniq
    if faces.empty? || faces.any? { |f| !f.is_a?(Sketchup::Face) || !f.valid? }
      return { ok: false, msg: '請重新選取有效的面。' }
    end
    problem = edit_problem(model, faces)
    return { ok: false, msg: problem } if problem
    before = source_signature(model, faces)
    sec, height = blade_section(o)
    pitch = height + o[:gap]
    dimensions = { pitch_mm: to_mm(pitch), blade_h_mm: to_mm(height),
                   projected_gap_percent: 100.0 * o[:gap].to_f / pitch.to_f }
    plans = faces.map { |face| face_plan(face, o, height, pitch) }
    total = plans.sum(&:rows)
    skipped_faces = faces.each_index.select { |i| plans[i].rows.zero? }.map { |i| faces[i] }
    if mode == :preview
      return { ok: true, rows: total, source_count: faces.length, skipped_faces: skipped_faces }.merge(dimensions)
    end
    if total.zero?
      return { ok: false, skipped_faces: skipped_faces,
               msg: format('沒有產生葉片。每列沿排列方向至少需要 %g cm。', (to_mm(height) / 10.0).round(3)) }
    end
    return { ok: false, msg: "單批上限為 #{MAX_ROWS} 列。請加大間距或分區生成。" } if total > MAX_ROWS
    if !silent && (total > WARN_N || plans.sum(&:work_estimate) > 40_000)
      answer = UI.messagebox("將生成 #{total} 列格柵。列數或輪廓較複雜，寫入時需等待。要繼續嗎？", MB_OKCANCEL)
      return { ok: false, cancelled: true, msg: '使用者取消' } if answer == IDCANCEL
      return { ok: false, msg: '模型或來源面已變更，請重新選面。' } if edit_problem(model, faces) || source_signature(model, faces) != before
    end

    operation_open = model.start_operation(TOOLNAME, true)
    return { ok: false, msg: '無法開始 SketchUp 操作。' } unless operation_open
    if edit_problem(model, faces) || source_signature(model, faces) != before
      return { ok: false, msg: '模型或來源面已變更，請重新選面。' }
    end
    box = model.active_entities.add_group
    box.name = StudioX4.gname(dir_label(o),
                              "d#{cm_text(o[:depth_mm])}×w#{cm_text(o[:width_mm])} @#{cm_text(o[:gap_mm])} cm",
                              o[:tilt].zero? ? nil : format('傾%g°', o[:tilt]))
    mat = material(model)
    notes = []
    segments = 0
    budget = SectionMesh::MAX_FACES
    plans.each_with_index do |plan, index|
      if plan.rows.zero?
        notes << "第 #{index + 1} 個面的高度排不下一列葉片。"
        next
      end
      entities = box.entities
      if plans.length > 1
        layer = entities.add_group
        layer.name = "面 #{index + 1}"
        entities = layer.entities
      end
      begin
        count, budget = write_face_rows(entities, plan, sec, pitch, mat, o[:gap].to_f < mm(0.05).to_f, budget)
        segments += count
      rescue StandardError => error
        raise "第 #{index + 1} 個面：#{error.message}"
      end
    end
    layout = { rows: total, segments: segments }.merge(dimensions)
    stamp!(box, o, layout)
    StudioX4.stamp_model!(model, TOOLNAME, VERSION)
    unless model.get_attribute(STAMP_DICT, 'tool') == TOOLNAME &&
           model.get_attribute(STAMP_DICT, 'version') == VERSION
      raise '無法寫入模型版本紀錄，本批已取消。'
    end
    notes << '材質建立失敗，葉片使用預設顏色。' unless mat
    raise '無法完成 SketchUp 操作。' unless model.commit_operation
    operation_open = false
    { ok: true, group: box, blades: o[:tilt].zero? ? total : segments,
      fails: [], notes: notes, skipped_faces: skipped_faces }.merge(layout)
  rescue StandardError => error
    { ok: false, msg: error.message }
  ensure
    model.abort_operation if operation_open
  end

  def self.dir_label(o)
    case o[:dir]
    when :horizontal then '水平格柵'
    when :vertical   then '垂直格柵'
    else                  format('格柵%.0f°', o[:dir_deg])
    end
  end

  def self.sanitize(opts, default_unit = 'mm')
    raise ArgumentError, '請提供格柵設定。' unless opts.is_a?(Hash)
    w = number_option(opts, :width, '格柵面寬', MIN_MM..MAX_MM, default_unit)
    d = number_option(opts, :depth, '格柵深度', MIN_MM..MAX_MM, default_unit)
    g = number_option(opts, :gap, '格柵間隔', 0.0..MAX_MM, default_unit)
    tl = number_option(opts, :tilt, '格柵傾角', -MAX_TILT..MAX_TILT)
    dr = DIR_MODES.any? { |k, _| k == opts[:dir] } ? opts[:dir] : :horizontal
    dg = case dr
         when :horizontal then 0.0
         when :vertical   then 90.0
         else                  number_option(opts, :dir_deg, '自訂角度') % 180.0
         end
    sd = SIDE_MODES.any? { |k, _| k == opts[:side] } ? opts[:side] : :front
    al = ALIGN_MODES.any? { |k, _| k == opts[:align] } ? opts[:align] : :start
    { dir: dr, dir_deg: dg, width: mm(w), depth: mm(d), gap: mm(g), tilt: tl, side: sd,
      width_mm: w, depth_mm: d, gap_mm: g, align: al }
  end

  def self.number_option(opts, key, label, range = nil, default_unit = 'mm')
    number = begin
      numeric_field(opts.fetch(key, DEF.fetch(key)), key, opts.key?(key) ? default_unit : 'mm')
    rescue ArgumentError, TypeError, EncodingError
      nil
    end
    raise ArgumentError, "#{label}請輸入有效的數字" unless number && number.finite?
    if range && !range.cover?(number)
      text = if DIMENSION_FIELDS.include?(key)
               format('%s需介於 %g 到 %g cm', label, range.begin / 10.0, range.end / 10.0)
             else
               format('%s需介於 %g 到 %g', label, range.begin, range.end)
             end
      raise ArgumentError, text
    end
    number
  end

  def self.numeric_field(value, key, default_unit = 'mm')
    text = value.to_s.unicode_normalize(:nfkc).tr('−', '-').strip
    unless DIMENSION_FIELDS.include?(key)
      return Float(text.sub(/\s*(?:°|度)\z/, ''))
    end

    suffix = /\A(.+?)\s*(mm|cm|m)\z/i.match(text)
    length, units = suffix ? suffix.captures : [text, default_unit]
    Float(length) * METRIC_UNITS_MM.fetch(units.downcase)
  end

  # ============================ 數位戳印 ============================
  def self.stamp!(ent, o = nil, layout = nil)
    return unless ent && ent.respond_to?(:set_attribute)
    h = if defined?(StudioX4.stamp_base)
          StudioX4.stamp_base(TOOLNAME, VERSION)
        else
          { 'tool' => TOOLNAME, 'version' => VERSION, 'author' => AUTHOR,
            'url' => URL, 'copyright' => COPYRIGHT,
            'stamped_at' => Time.now.strftime('%Y-%m-%d %H:%M:%S %z') }
        end
    h['build'] = fingerprint if fingerprint
    if o
      h['direction'] = o[:dir].to_s
      h['dir_deg']   = o[:dir_deg]
      h['width_mm']  = o[:width_mm]
      h['depth_mm']  = o[:depth_mm]
      h['gap_mm']    = o[:gap_mm]
      h['tilt_deg']  = o[:tilt]
      h['side']      = o[:side].to_s
      h['align']     = o[:align].to_s
    end
    if layout
      h['row_count'] = layout[:rows]
      h['segment_count'] = layout[:segments]
      h['pitch_mm'] = layout[:pitch_mm]
      h['projected_width_mm'] = layout[:blade_h_mm]
      h['projected_gap_percent'] = layout[:projected_gap_percent]
    end
    h.each { |k, v| ent.set_attribute(STAMP_DICT, k, v) }
  end

  def self.fingerprint
    @fingerprint ||= begin
      if defined?(StudioX4.fingerprint)
        StudioX4.fingerprint(__FILE__)
      else
        require 'digest'
        Digest::SHA256.file(__FILE__).hexdigest[0, 16]
      end
    rescue StandardError, LoadError
      nil
    end
  end

  def self.build_info
    "#{TOOLNAME} v#{VERSION}  build #{fingerprint || '?'}  (#{__FILE__})"
  end

  def self.about_text
    "#{TOOLNAME}　v#{VERSION}\n\n" \
    "選一個面，一鍵長出格柵或百葉。葉片是 3D 實體。\n" \
    "方向可以是水平、垂直，或中間任意角度。\n" \
    "葉片端部依來源面的輪廓收邊。\n" \
    "面上有開口也會自動斷開。\n\n" \
    "#{AUTHOR}\n#{URL}\n#{COPYRIGHT}\n\n" \
    "產生的群組都會記錄本次使用的參數，方便日後查對。"
  end

  # ============================ UI ============================
  def self.selected_template(model)
    groups = model.selection.grep(Sketchup::Group).select do |group|
      group.parent == model.active_entities.parent && group.get_attribute(STAMP_DICT, 'tool') == TOOLNAME
    end
    return unless groups.one?

    group = groups.first
    record = { width: 'width_mm', depth: 'depth_mm', gap: 'gap_mm', tilt: 'tilt_deg', dir_deg: 'dir_deg' }
    values = record.transform_values { |key| group.get_attribute(STAMP_DICT, key) }.compact
    return unless DIMENSION_FIELDS.all? { |key| values.key?(key) }

    { dir: ['direction', DIR_MODES], side: ['side', SIDE_MODES], align: ['align', ALIGN_MODES] }.each do |key, (attribute, choices)|
      value = group.get_attribute(STAMP_DICT, attribute)
      values[key] = choices.find { |item, _| item.to_s == value }&.first || DEF.fetch(key)
    end
    seed = DEF.merge(values)
    sanitize(seed)
    seed
  rescue ArgumentError, TypeError
    nil
  end

  def self.select_skipped_faces(model, result)
    return 0 unless model == Sketchup.active_model

    faces = Array(result[:skipped_faces]).select { |face| face.valid? && face.parent == model.active_entities.parent }
    unless faces.empty?
      model.selection.clear
      model.selection.add(faces)
    end
    faces.length
  end

  def self.preview_text(result)
    skipped = result[:skipped_faces].length
    text = format("預計 %d 列，%d 個面可排列。\n列中心距 %s cm，每列沿排列方向佔 %s cm。",
                  result[:rows], result[:source_count] - skipped, cm_text(result[:pitch_mm].round(2)), cm_text(result[:blade_h_mm].round(2)))
    text += format("\n按列距計算的投影空隙 %.1f%%。", result.fetch(:projected_gap_percent))
    text += "\n有 #{skipped} 個面排不下一整列。" if skipped.positive?
    text += "\n單批上限 #{MAX_ROWS} 列，請分區生成。" if result[:rows] > MAX_ROWS
    text
  end

  def self.prompt
    model = Sketchup.active_model
    return unless model

    faces = model.selection.grep(Sketchup::Face).select(&:valid?)
    if faces.empty?
      StudioX4.need_selection(TOOLNAME,
        "• 選一個面 —— 就是你要長格柵的那個面\n\n" \
        "（可以一次選多個面，會一起做。）")
      return
    end
    choices = { dir: DIR_MODES, side: SIDE_MODES, align: ALIGN_MODES }
    fields = FIELD_LABELS.keys
    template = selected_template(model)
    last = template || @last || DEF.merge(dir_deg: 45.0)
    defaults = fields.map do |key|
      modes = choices[key]
      if modes
        modes.assoc(last[key]).last
      elsif DIMENSION_FIELDS.include?(key)
        cm_text(last[key])
      else
        last[key].to_s
      end
    end
    defaults << PROMPT_ACTIONS.first
    lists = fields.map { |key| choices.fetch(key, []).map(&:last).join('|') }
    lists << PROMPT_ACTIONS.join('|')
    caption = "已選 #{faces.length} 個面"
    caption += '，採用已選格柵設定' if template
    loop do
      res = UI.inputbox(FIELD_LABELS.values + ['操作'], defaults, lists,
                        StudioX4.title(TOOLNAME, VERSION, caption))
      return unless res
      opts = fields.zip(res).to_h
      choices.each { |key, modes| opts[key] = (modes.rassoc(opts[key].to_s) || modes.first).first }
      begin
        options = sanitize(opts, 'cm')
        DIMENSION_FIELDS.each { |key| opts[key] = options.fetch(:"#{key}_mm") }
      rescue ArgumentError => error
        defaults = res
        StudioX4.say_error(TOOLNAME, error.message)
        next
      end
      if model != Sketchup.active_model || (problem = edit_problem(model, faces))
        StudioX4.say_error(TOOLNAME, problem || '模型已切換，請重新選面。')
        return
      end
      if res[fields.length] == PROMPT_ACTIONS.last
        preview = generate(faces, opts, true, :preview)
        if preview[:ok]
          StudioX4.say(TOOLNAME, preview_text(preview))
        else
          StudioX4.say_error(TOOLNAME, preview[:msg])
        end
        defaults = res.dup
        defaults[fields.length] = PROMPT_ACTIONS.first
        next
      end
      r = generate(faces, opts)
      return if r[:cancelled]

      selected = select_skipped_faces(model, r)
      selection_note = "\n已選取 #{selected} 個面供檢查。" if selected.positive?
      unless r[:ok]
        StudioX4.say_error(TOOLNAME, r[:msg].to_s + selection_note.to_s)
        return
      end
      @last = opts
      summary = "完成，共 #{r[:rows]} 列"
      pieces = r[:segments] || r[:blades]
      summary += "、#{pieces} 段葉片" if pieces != r[:rows]
      head = "#{summary}。\n\n" \
             "列中心距 #{cm_text(r[:pitch_mm].round(2))} cm\n" \
             "每列沿排列方向佔 #{cm_text(r[:blade_h_mm].round(2))} cm"
      if r.key?(:projected_gap_percent)
        head += format("\n按列距計算的投影空隙 %.1f%%。", r[:projected_gap_percent])
      end
      head += selection_note.to_s
      StudioX4.say(TOOLNAME, StudioX4.done_text(head, r[:notes], r[:fails]))
      return
    end
  end

  unless file_loaded?(__FILE__)
    label = '格柵/百葉…'
    action = proc { StudioX4.with_plugins_modeling_command('louvres') { prompt } }
    command = UI::Command.new(label, &action)
    command.tooltip = '格柵／百葉'
    command.status_bar_text = '選取一個或多個面，依面輪廓與開口生成實體葉片。'
    icon_path = File.join(__dir__, 'icons', 'louvres.svg')
    vector = icon_path if Sketchup.version.to_i >= 27 && File.file?(icon_path)
    command.small_icon = vector || File.join(__dir__, 'icons', 'louvres_24.png')
    command.large_icon = vector || File.join(__dir__, 'icons', 'louvres_32.png')
    StudioX4.register_plugin_action('louvres', 'launch', label, &action)

    @toolbar = UI::Toolbar.new(TOOLNAME)
    @toolbar.add_item(command)
    @toolbar.get_last_state == TB_NEVER_SHOWN ? @toolbar.show : @toolbar.restore
    # 「關於」由共用層統一放在分頁最後，每支外掛不要各放一個
    StudioX4.register_tool(TOOLNAME, VERSION) if StudioX4.respond_to?(:register_tool)
    file_loaded(__FILE__)
  end

end
end
