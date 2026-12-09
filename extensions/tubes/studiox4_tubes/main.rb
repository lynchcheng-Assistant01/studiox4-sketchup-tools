# ============================================================================
#  X4線轉管系統 (StudioX4 Lines to Tube)
#  © 2026 StudioX4 乘四建築師事務所 — https://www.studiox4.com
#  作者：程禮譽 Lynch Cheng / StudioX4
# ============================================================================
#
# 選任意線條（直線、曲線、交叉、網狀都可以）→ 變成管件／型材。
#   圓形斷面 → MEP 水電管線示意
#   方形／矩形斷面 → 格柵、屏風、帷幕外牆骨架
#
# ── 跟「一條線做一根管」的作法差在哪 ──────────────────────────────────────
#   ① **轉角斜接（miter）**：兩條線相接的地方，兩根管子被同一個**角平分面**切開，
#      逐點共用同一批頂點 ⇒ 接縫剛好密合，不是兩根圓柱互相戳在一起。
#      副作用很漂亮：**只要接頭都是斜接，總體積 = 斷面積 × 路徑總長**（精確）。
#      因為斜切稜柱的體積 = 斷面積 × 形心到切面的距離，而形心軸剛好通過頂點。
#   ② **不扭轉**：沿著曲線走的時候用平行移送（parallel transport）帶著斷面走，
#      矩形型材不會沿路自己轉起來。JHS 那種逐段獨立建管的作法會扭。
#   ③ **網狀**：三條以上交會的節點，管子平切、另外放一顆節點（球或方塊）。
#   ④ 斷面可以鎖垂直（帷幕骨架的豎料要一直是直的），或跟著路徑不扭轉。

# ⚠ 一律用 Sketchup.require 且不帶副檔名 —— Extension Warehouse 加密後檔案會變 .rbe。
require 'json'
Sketchup.require(File.join(File.dirname(__FILE__), 'studiox4_shared'))
Sketchup.require(File.join(File.dirname(__FILE__), 'update_entry'))
Sketchup.require(File.join(File.dirname(__FILE__), 'request'))

module StudioX4
module Tubes

  VERSION  = '1.5.0'
  TOOLNAME = 'X4線轉管系統'
  PREFERENCES = 'StudioX4_Tubes'

  MIN_MM  = 0.1
  MAX_MM  = 100_000.0
  MIN_SEG = 3
  MAX_SEG = 96
  WARN_N  = 3000          # 面數提醒
  MAX_FACES = 200_000
  STRAIGHT_DOT = 1.0 - 1e-12
  MIN_PATH_MM = 0.05
  JUNCTION_LOCATION_LIMIT = 8
  LENGTH_UNITS = { 'mm' => 1.0, 'cm' => 10.0, 'm' => 1000.0,
                   'in' => 25.4, 'ft' => 304.8, '"' => 25.4, "'" => 304.8 }.freeze
  LENGTH_INPUT = /\A([+-]?(?:\d+(?:[.,]\d+)?|[.,]\d+)(?:e[+-]?\d+)?)(?:[ \t]*(mm|cm|m|in|ft|["']))?\z/i

  class GeometryError < StandardError; end

  MAT_KEY = '管件'
  MAT_RGB = [176, 180, 186]

  SHAPE_MODES = [
    [:circle, '圓形（水電管線 MEP）'],
    [:square, '正方形（格柵、屏風）'],
    [:rect,   '長方形（帷幕骨架、豎料橫料）']
  ]
  ALIGN_MODES = [
    [:notwist, '跟著路徑不扭轉（曲線、彎管用這個）'],
    [:upright, '鎖垂直（帷幕骨架：斷面的高一直朝上）']
  ]
  JOINT_MODES = [
    [:auto,  '自動斜接與節點'],
    [:miter, '只做斜接（不加節點）'],
    [:none,  '只保留直通（其餘管件各自平切）']
  ]
  CAP_MODES = [
    [:capped, '封閉管件端部'],
    [:open,   '保留管件端部開口']
  ]
  CREATE_ACTION = '建立管件'
  PLAN_ACTION = '預先檢查'

  DEF = { shape: :circle, size_a: 50.0, size_b: 100.0, rot: 0.0, segs: 16,
          align: :notwist, joint: :auto, cap: :capped }.freeze

  FIELDS = [
    [:shape,  '斷面形狀', SHAPE_MODES],
    [:size_a, '尺寸 A（cm，可填 2 in 或 50 mm）　圓直徑／方邊長／矩形寬'],
    [:size_b, '尺寸 B（cm）　矩形高'],
    [:rot,    '斷面旋轉（度）'],
    [:segs,   '圓形分段數（3–96）'],
    [:align,  '斷面方向', ALIGN_MODES],
    [:joint,  '接頭處理', JOINT_MODES],
    [:cap,    '端部處理', CAP_MODES]
  ].freeze

  def self.dbg=(pr); @dbg = pr; end
  def self.dbg(m); @dbg.call(m) if @dbg; end

  def self.mm(v); v.to_f.mm; end
  def self.to_mm(len); len.to_f / 1.mm; end
  def self.vadd(a, b); Geom::Vector3d.new(a.x + b.x, a.y + b.y, a.z + b.z); end
  def self.vsub(a, b); Geom::Vector3d.new(a.x - b.x, a.y - b.y, a.z - b.z); end
  def self.vscale(v, k); Geom::Vector3d.new(v.x * k, v.y * k, v.z * k); end

  def self.unit(v)
    return nil unless v
    l = v.length.to_f
    return nil if l < 1e-9
    Geom::Vector3d.new(v.x / l, v.y / l, v.z / l)
  end

  # 繞軸旋轉（Rodrigues）
  def self.rot_v(w, u, ang)
    c = Math.cos(ang); s = Math.sin(ang)
    cr = u * w
    dt = u % w
    Geom::Vector3d.new(w.x * c + cr.x * s + u.x * dt * (1 - c),
                       w.y * c + cr.y * s + u.y * dt * (1 - c),
                       w.z * c + cr.z * s + u.z * dt * (1 - c))
  end

  # 把 (u,v) 這組斷面軸從方向 d1 平行移送到 d2（最小旋轉，不引入扭轉）
  def self.transport(u, v, d1, d2)
    ax = d1 * d2
    l = ax.length.to_f
    return [u, v] if l < 1e-9                       # 同向或反向：不轉
    ax = vscale(ax, 1.0 / l)
    ang = Math.acos([[d1 % d2, 1.0].min, -1.0].max)
    [rot_v(u, ax, ang), rot_v(v, ax, ang)]
  end

  # ============================ 斷面 ============================
  # 回傳 [[a, b], …]（以路徑為中心），逆時針
  def self.profile(o)
    pts = case o[:shape]
          when :circle
            n = o[:segs]
            r = o[:size_a].to_f * 0.5
            (0...n).map { |i| t = 2.0 * Math::PI * i / n; [r * Math.cos(t), r * Math.sin(t)] }
          when :square
            s = o[:size_a].to_f * 0.5
            [[-s, -s], [s, -s], [s, s], [-s, s]]
          else
            w = o[:size_a].to_f * 0.5
            h = o[:size_b].to_f * 0.5
            [[-w, -h], [w, -h], [w, h], [-w, h]]
          end
    a = o[:rot] * Math::PI / 180.0
    return pts if a.abs < 1e-12
    ca = Math.cos(a); sa = Math.sin(a)
    pts.map { |x, y| [x * ca - y * sa, x * sa + y * ca] }
  end

  # 斷面各邊的朝外法向（逆時針多邊形 ⇒ (dy, −dx)）。
  # SketchUp 的反面是另一個顏色，管件面朝向亂跳會很難看，一定要顯式定向。
  def self.profile_normals(o, p = profile(o))
    m = p.length
    m.times.map { |i|
      a = p[i]; b = p[(i + 1) % m]
      dx = b[0] - a[0]; dy = b[1] - a[1]
      l = Math.hypot(dx, dy)
      l < 1e-12 ? [0.0, 0.0] : [dy / l, -dx / l] }
  end

  def self.profile_area(o, p = profile(o))
    s = 0.0
    m = p.length
    m.times { |i| a = p[i]; b = p[(i + 1) % m]; s += a[0] * b[1] - b[0] * a[1] }
    (s * 0.5).abs
  end

  # 外接半徑（節點球／方塊的大小、以及斜接合理性的判準都要用）
  def self.profile_radius(o, p = profile(o))
    p.map { |x, y| Math.hypot(x, y) }.max
  end

  # ============================ 線段圖 ============================
  KEYQ = 0.001  # SketchUp 併點容差，英吋
  ENDPOINT_CELL = 2 * KEYQ

  def self.vkey(p)
    [(p.x / KEYQ).round, (p.y / KEYQ).round, (p.z / KEYQ).round]
  end

  # 網格只用來找候選點，由實際距離決定是否焊接。格寬取兩倍容差，
  # 每個軸只需要查所在格和較近的鄰格。
  def self.endpoint(point, cells, exact)
    coordinates = [point.x.to_f, point.y.to_f, point.z.to_f]
    cached = exact[coordinates]
    return cached if cached

    grid = coordinates.map { |coordinate| coordinate / ENDPOINT_CELL }
    home = grid.map(&:floor)
    axes = grid.each_with_index.map do |coordinate, i|
      [home[i], home[i] + (coordinate - home[i] < 0.5 ? -1 : 1)]
    end
    nearest = nil
    nearest_distance = KEYQ
    axes[0].product(axes[1], axes[2]).each do |cell|
      next unless cells[cell]

      cells[cell].each do |candidate|
        distance = point.distance(candidate[0]).to_f
        next if distance >= nearest_distance

        nearest = candidate
        nearest_distance = distance
      end
    end
    unless nearest
      nearest = [point, exact.length]
      (cells[home] ||= []) << nearest
    end
    exact[coordinates] = nearest
  end

  def self.collect_segments(sel)
    segs = []
    seen = {}
    cells = {}
    exact = {}
    minimum = mm(MIN_PATH_MM).to_f
    stack = sel.to_a.reverse.map { |entity| [entity, nil] }
    until stack.empty?
      entity, transform = stack.pop
      next unless entity.respond_to?(:valid?) && entity.valid?

      case entity
      when Sketchup::Edge
        a = entity.start.position
        b = entity.end.position
        if transform
          a = a.transform(transform)
          b = b.transform(transform)
        end
        next if a.distance(b).to_f < minimum

        a, ka = endpoint(a, cells, exact)
        b, kb = endpoint(b, cells, exact)
        next if ka == kb || a.distance(b).to_f < minimum

        key = [ka, kb].sort
        next if seen[key]

        seen[key] = true
        segs << [a, b, ka, kb]
      when Sketchup::Group, Sketchup::ComponentInstance
        next if entity.get_attribute(StudioX4::STAMP_DICT, 'tool') == TOOLNAME

        children = entity.is_a?(Sketchup::Group) ? entity.entities : entity.definition.entities
        instance_transform = entity.transformation
        child_transform = transform ? transform * instance_transform : instance_transform
        children.to_a.reverse_each { |child| stack << [child, child_transform] }
      end
    end
    segs
  end

  def self.segment_graph(segs)
    vmap = {}                       # 頂點鍵 => [[段索引, 0或1], …]
    segs.each_with_index do |(_a, _b, ka, kb), i|
      (vmap[ka] ||= []) << [i, 0]
      (vmap[kb] ||= []) << [i, 1]
    end
    vmap
  end

  def self.node_facets(o)
    sides = [[o[:segs], 8].max, 24].min
    [sides, [sides / 2, 4].max]
  end

  def self.node_face_count(o)
    return 6 unless o[:shape] == :circle

    sides, bands = node_facets(o)
    sides * bands
  end

  def self.face_estimate(segs, o, vmap)
    sides = o[:shape] == :circle ? o[:segs] : 4
    nodes = o[:joint] == :auto ? vmap.count { |_, entries| entries.length >= 3 } : 0
    body_faces = segs.length * sides + nodes * node_face_count(o)
    cap_faces = o[:cap] == :capped ? 2 * segs.length : 0
    [body_faces, body_faces + cap_faces]
  end

  def self.opposed_pairs(directions, joint)
    pairs = {}
    limits = joint == :none ? [-STRAIGHT_DOT] : [-STRAIGHT_DOT, -0.9998]
    limits.each do |limit|
      directions.each do |first, axis|
        next if pairs.key?(first)

        mate = nil
        closest = limit
        directions.each do |second, other|
          next if second == first || pairs.key?(second)

          alignment = axis % other
          if alignment < closest
            closest = alignment
            mate = second
          end
        end
        next unless mate

        pairs[first] = mate
        pairs[mate] = first
      end
    end
    pairs
  end

  # ============================ 分析：接頭與斷面軸 ============================
  def self.analyse(segs, o, vmap = segment_graph(segs))
    dirs = segs.map { |a, b, _, _| unit(vsub(b, a)) }
    zz = Geom::Vector3d.new(0, 0, 1)

    # 起始斷面軸
    base_frame = lambda do |d|
      if o[:align] == :upright && d.z.abs < 0.999
        # 斷面的「高」盡量朝上：v = 世界 Z 投影到垂直於 d 的平面
        v = unit(vsub(zz, vscale(d, zz % d)))
        [unit(v * d), v]
      else
        u = unit(zz * d) || unit(Geom::Vector3d.new(1, 0, 0) * d)
        [u, unit(d * u)]
      end
    end

    # 頂點上「離開這個頂點」的方向
    away = lambda { |i, side| side.zero? ? dirs[i] : vscale(dirs[i], -1.0) }

    # ── 接頭：逐「對」配對，不是逐頂點一種 ─────────────────────────────
    #   pairs[[頂點鍵, 段]] = 對手段 ⇒ 這兩段在這裡斜接（接縫密合、不蓋封口）
    #   ⚠ 三條以上交會時，**共線對穿的那一對本來就是一根直管**（支管接在幹管上的
    #     T 接、十字交叉都是）。以前一律平切 + 蓋封口，直管中間就被切斷了。
    #     現在先把共線的配成對讓它直通，其餘的才平切、退縮、加節點。
    pairs = {}
    nodeat = {}
    vmap.each do |k, lst|
      if lst.length == 2 && o[:joint] != :none
        (i, _si), (j, _sj) = lst
        pairs[[k, i]] = j
        pairs[[k, j]] = i
      elsif lst.length >= 2
        nodeat[k] = true if lst.length >= 3 && o[:joint] == :auto
        directions = lst.map { |i, side| [i, away.call(i, side)] }.to_h
        # 先保留真正的直通幹管，再配仍未接合且接近共線的支管。
        opposed_pairs(directions, o[:joint]).each { |i, mate| pairs[[k, i]] = mate }
      end
    end

    # ── 斷面軸 ────────────────────────────────────────────────────────
    # ⚠ 「鎖垂直」與「平行移送」是互斥的：平行移送會把第一段的姿態帶著走，
    #   3D 折線走幾段之後斷面就不垂直了。所以鎖垂直時**每段各自算**，
    #   代價是斜接處兩個斷面環可能對不齊 —— 後面有逐點比對，對不齊就拆對。
    frames = Array.new(segs.length)
    if o[:align] == :upright
      segs.each_index do |i|
        direction = dirs[i]
        dominant = [direction.x, direction.y, direction.z].max_by(&:abs)
        direction = vscale(direction, -1.0) if dominant < 0
        frames[i] = base_frame.call(direction)
      end
      return { vmap: vmap, dirs: dirs, pairs: pairs, nodeat: nodeat,
               frames: frames, away: away }
    end
    segs.each_index do |i|
      next if frames[i]
      frames[i] = base_frame.call(dirs[i])
      queue = [i]
      until queue.empty?
        c = queue.shift
        [segs[c][2], segs[c][3]].each_with_index do |k, sc|
          j = pairs[[k, c]]
          next unless j
          next if frames[j]
          sj = segs[j][2] == k ? 0 : 1
          dc = away.call(c, sc)
          dj = vscale(away.call(j, sj), -1.0)     # 進入 j 的方向
          uc, vc = frames[c]
          u1, v1 = transport(uc, vc, dirs[c], dc)
          u2, v2 = transport(u1, v1, dc, dj)
          frames[j] = transport(u2, v2, dj, dirs[j])
          queue << j
        end
      end
    end

    { vmap: vmap, dirs: dirs, pairs: pairs, nodeat: nodeat, frames: frames, away: away }
  end

  # 端面平面 [點, 法向]
  def self.end_plane(segs, a, i, side, pb)
    k = side.zero? ? segs[i][2] : segs[i][3]
    p = side.zero? ? segs[i][0] : segs[i][1]
    d_away = a[:away].call(i, side)
    j = a[:pairs][[k, i]]
    if j
      sj = segs[j][2] == k ? 0 : 1
      return [p, unit(vsub(d_away, a[:away].call(j, sj)))]
    end
    # 沒有對手 ⇒ 平切。節點處往內退縮，封口才不會跟別根的封口／節點面重疊
    p = p.offset(a[:dirs][i], side.zero? ? pb : -pb) if a[:nodeat][k] && pb > 0
    [p, a[:dirs][i]]
  end

  # 一段管：回傳 [端點0 的斷面點, 端點1 的斷面點] 或 nil
  #
  # ⚠ 節點（三條以上交會）處要把管子**往內退縮**。不退的話，兩根共線對穿的管子
  #   （例：十字路口的 +X 與 −X）封口會落在同一個平面、同一個圓 ——
  #   SketchUp 把它們併成一片，那圈邊就變成 3 個面，實體破掉（實測 32 條破邊）。
  #   退縮量取斷面外接半徑，封口剛好縮進節點球裡，看不到。
  def self.seg_rings(segs, a, i, prof, radius)
    d = a[:dirs][i]
    u, v = a[:frames][i]
    return nil unless d && u && v
    seglen = segs[i][0].distance(segs[i][1]).to_f
    # Both ends may meet nodes. Reserve buildable axial length for the wall between them.
    available = [seglen - mm(MIN_PATH_MM).to_f, 0.0].max
    pullback = [radius, seglen * 0.4, available * 0.45].min
    [segs[i][2], segs[i][3]].each_with_index.map do |key, side|
      center, normal = end_plane(segs, a, i, side, pullback)
      x_axis = u
      y_axis = v
      if a[:pairs][[key, i]]
        # 沿中心線方向，把兩條斷面軸投影到斜切面，整圈共用這組投影。
        return nil unless normal

        denominator = normal % d
        return nil if denominator.abs < 1e-9

        x_axis = vsub(u, vscale(d, (normal % u) / denominator))
        y_axis = vsub(v, vscale(d, (normal % v) / denominator))
      end
      cx, cy, cz = center.to_a.map(&:to_f)
      ux, uy, uz = x_axis.to_a
      vx, vy, vz = y_axis.to_a
      prof.map do |x, y|
        Geom::Point3d.new(cx + ux * x + vx * y,
                          cy + uy * x + vy * y,
                          cz + uz * x + vz * y)
      end
    end
  end

  # 環的起點和順時針方向可能隨中心線方向改變。只要邊界一致就可焊接。
  def self.ring_order(first, second)
    size = first.length
    # Length 的比較帶有 SketchUp 容差，精確比較前換成 Float 英吋。
    start = second.index { |point| first[0].distance(point).to_f < KEYQ }
    return unless start

    [1, -1].each do |step|
      return [start, step] if size.times.all? do |i|
        first[i].distance(second[(start + i * step) % size]).to_f < KEYQ
      end
    end
    nil
  end

  def self.weld_rings(first, second)
    return false unless first && second

    order = ring_order(first, second)
    return false unless order

    start, step = order
    first.each_with_index { |point, i| second[(start + i * step) % second.length] = point }
    true
  end

  def self.valid_rings(rings, direction)
    return unless rings

    first, last = rings
    min_length = mm(MIN_PATH_MM).to_f
    return unless first.each_index.all? do |i|
      (first[i].vector_to(last[i]) % direction) > min_length
    end

    rings
  end

  # 拆掉不合的接點，再算受影響線段。每輪至少移除一組接點，直到斷面穩定。
  def self.settle_rings(segs, a, prof, radius)
    pairs = a[:pairs]
    rings = Array.new(segs.length)
    down = {}
    pending = {}
    segs.each_index { |i| pending[i] = true }

    until pending.empty?
      pending.each_key do |i|
        rings[i] = valid_rings(seg_rings(segs, a, i, prof, radius), a[:dirs][i])
      end

      changed = {}
      pending.each_key do |i|
        [segs[i][2], segs[i][3]].each_with_index do |key, side|
          j = pairs[[key, i]]
          next unless j
          next if j < i && pending[j]

          other_side = segs[j][2] == key ? 0 : 1
          first = rings[i] && rings[i][side]
          second = rings[j] && rings[j][other_side]
          first, second = second, first if j < i
          next if weld_rings(first, second)

          pairs.delete([key, i])
          pairs.delete([key, j])
          down[key] = true
          changed[i] = changed[j] = true
        end
      end
      pending = changed
    end

    [rings, down.keys]
  end

  # ============================ 建構 ============================
  def self.build(segs, o, vmap = segment_graph(segs), max_faces: nil)
    a = analyse(segs, o, vmap)
    prof = profile(o)
    radius = profile_radius(o, prof)
    rings, down = settle_rings(segs, a, prof, radius)
    m = prof.length
    pipe_count = rings.count { |ring| ring }
    unmatched_ends = 2 * pipe_count - a[:pairs].length
    cap_count = o[:cap] == :capped ? unmatched_ends : 0
    planned_faces = pipe_count * m + cap_count + a[:nodeat].length * node_face_count(o)
    return { nfaces: planned_faces, exceeded: true } if max_faces && planned_faces > max_faces

    quads = []
    caps = []
    nodes = []
    bad = []
    path_length = 0.0

    pn = profile_normals(o, prof)
    segs.each_index do |i|
      r = rings[i]
      unless r
        bad << i
        next
      end
      path_length += segs[i][0].distance(segs[i][1]).to_f
      r0, r1 = r
      u, v = a[:frames][i]
      d = a[:dirs][i]
      ux, uy, uz = u.to_a
      vx, vy, vz = v.to_a
      m.times do |t|
        n1 = (t + 1) % m
        nx, ny = pn[t]
        normal = Geom::Vector3d.new(ux * nx + vx * ny,
                                  uy * nx + vy * ny,
                                  uz * nx + vz * ny)
        quads << [[r0[t], r0[n1], r1[n1], r1[t]], normal]
      end
      next unless o[:cap] == :capped
      # ⚠ 有對手（斜接／直通）的那一端**不可以**蓋封口：兩段的斷面環是同一批點，
      #   再蓋一片就是夾在管子中間的內部面，邊會變成 3～4 個面，實體就破了。
      caps << [r0, vscale(d, -1.0)] unless a[:pairs][[segs[i][2], i]]
      caps << [r1, d] unless a[:pairs][[segs[i][3], i]]
    end

    # ---- 節點：三條以上交會的地方放一顆，把平切留下的缺口蓋掉 ----
    if o[:joint] == :auto
      # ⚠ 節點要比退縮量**大一點**（1.15×）。等於退縮量的話，方塊節點的面會跟
      #   管子的封口完全共平面 → SketchUp 併面 → 邊變 3 個面。球是相切只碰一點
      #   沒事，方塊會出事，所以統一放大。
      rad = radius * 1.15
      a[:vmap].each do |k, lst|
        next unless a[:nodeat][k]
        p = lst.first[1].zero? ? segs[lst.first[0]][0] : segs[lst.first[0]][1]
        nodes << [p, rad]
      end
    end

    straight = a[:pairs].count { |(_, i), j| i < j && (a[:dirs][i] % a[:dirs][j]).abs > STRAIGHT_DOT }
    down_positions = down.first(JUNCTION_LOCATION_LIMIT).map do |key|
      index, side = vmap.fetch(key).first
      segs[index][side].to_a.map { |value| to_mm(value).round(3) }
    end
    { quads: quads, caps: caps, nodes: nodes, bad: bad, down: down, straight: straight,
      downgraded_positions_mm: down_positions,
      expected_boundary: o[:cap] == :open ? unmatched_ends * m : 0,
      nfaces: planned_faces, segs_n: pipe_count, path_mm: to_mm(path_length),
      area_mm2: profile_area(o, prof) / (1.mm * 1.mm),
      miters: a[:pairs].length / 2, joints: a[:nodeat].length }
  end

  # 節點實體：圓形斷面 → 球；方形／矩形 → 方塊
  def self.node_solid(ents, ctr, rad, o)
    if o[:shape] == :circle
      n, st = node_facets(o)
      grid = (0..st).map { |i|
        ph = Math::PI * i / st
        (0...n).map { |j|
          th = 2.0 * Math::PI * j / n
          ctr.offset(Geom::Vector3d.new(Math.sin(ph) * Math.cos(th),
                                        Math.sin(ph) * Math.sin(th),
                                        Math.cos(ph)), rad) } }
      # ⚠ 兩極那一圈的四邊形會退化成三角形。以前用 uniq 去重、湊不到 3 點就 next，
      #   結果兩極各缺一圈面 → 球是破的（實測 32 條破邊）。改成明確分開處理。
      st.times do |i|
        n.times do |j|
          j2 = (j + 1) % n
          q = if i.zero?
                [grid[0][0], grid[1][j], grid[1][j2]]
              elsif i == st - 1
                [grid[st][0], grid[st - 1][j2], grid[st - 1][j]]
              else
                [grid[i][j], grid[i][j2], grid[i + 1][j2], grid[i + 1][j]]
              end
          mid = q.inject(Geom::Vector3d.new(0, 0, 0)) { |sum, p| vadd(sum, vsub(p, ctr)) }
          add_oriented_face(ents, q, mid)
        end
      end
    else
      s = rad
      c = [[-1, -1, -1], [1, -1, -1], [1, 1, -1], [-1, 1, -1],
           [-1, -1, 1], [1, -1, 1], [1, 1, 1], [-1, 1, 1]].map { |x, y, z|
        Geom::Point3d.new(ctr.x + x * s, ctr.y + y * s, ctr.z + z * s) }
      [[0, 1, 2, 3], [4, 7, 6, 5], [0, 4, 5, 1], [1, 5, 6, 2],
       [2, 6, 7, 3], [3, 7, 4, 0]].each { |ix|
        pts = ix.map { |x| c[x] }
        mid = pts.inject(Geom::Vector3d.new(0, 0, 0)) { |sum, p| vadd(sum, vsub(p, ctr)) }
        add_oriented_face(ents, pts, mid) }

    end
  end

  # ============================ 寫進模型 ============================
  def self.add_oriented_face(ents, points, outward)
    face = ents.add_face(points)
    raise GeometryError, 'SketchUp 無法建立其中一個面。請檢查斷面尺寸、分段數與重疊線條。' unless face&.valid?

    face.reverse! if (face.normal % outward) < 0
  end

  def self.finish_edges(ents)
    boundary = 0
    nonmanifold = 0
    limit = Math.cos(25.0 * Math::PI / 180.0)
    ents.grep(Sketchup::Edge).each do |edge|
      faces = edge.faces
      case faces.length
      when 1
        boundary += 1
      when 2
        if (faces[0].normal % faces[1].normal) > limit
          edge.soft = true
          edge.smooth = true
        end
      else
        nonmanifold += 1
      end
    end
    [boundary, nonmanifold]
  end

  def self.stamp_result(model, group, o, geometry = nil)
    h = StudioX4.stamp_base(TOOLNAME, VERSION)
    build = fingerprint
    h['build']     = build if build
    h['shape']     = o[:shape].to_s
    h['size_a_mm'] = o[:size_a_mm].round(3)
    h['size_b_mm'] = o[:size_b_mm].round(3)
    h['rot_deg']   = o[:rot].round(3)
    h['segs']      = o[:segs]
    h['align']     = o[:align].to_s
    h['joint']     = o[:joint].to_s
    h['cap']       = o[:cap].to_s
    if geometry
      h['downgraded_junctions'] = geometry[:down].length
      h['downgraded_positions_mm'] = JSON.generate(geometry[:downgraded_positions_mm])
    end
    unless StudioX4.stamp!(group, h) && StudioX4.stamp_model!(model, TOOLNAME, VERSION)
      raise GeometryError, 'SketchUp 無法寫入管件的版本與參數紀錄。'
    end
  end

  def self.write_surfaces(writer, r, o)
    r[:quads].each { |points, outward| add_oriented_face(writer, points, outward) }
    r[:caps].each { |points, outward| add_oriented_face(writer, points, outward) }
    r[:nodes].each { |center, radius| node_solid(writer, center, radius, o) }
  end

  def self.write_result(model, r, o, request)
    request.check!
    started = model.start_operation(TOOLNAME, true)
    raise GeometryError, 'SketchUp 無法開始建立管件。' unless started

    # Starting our operation can commit another tool's pending edit.
    request.check!
    group = model.active_entities.add_group
    group.name = StudioX4.gname(shape_label(o), size_label(o), "#{r[:segs_n]}段")
    ents = group.entities
    if ents.respond_to?(:build)
      ents.build { |builder| write_surfaces(builder, r, o) }
    else
      write_surfaces(ents, r, o)
    end

    faces = ents.grep(Sketchup::Face)
    if faces.length != r[:nfaces]
      raise GeometryError, '有管件面重疊或太小，SketchUp 合併了部分幾何。請調整來源線條或斷面。'
    end

    boundary, nonmanifold = finish_edges(ents)
    unless nonmanifold.zero? && boundary == r[:expected_boundary]
      raise GeometryError, '管件接面或開口數不符。請檢查重疊線條、斷面尺寸與接頭模式。'
    end

    mat = StudioX4.material(model, MAT_KEY, MAT_RGB)
    faces.each { |face| face.material = mat } if mat
    stamp_result(model, group, o, r)

    notes = []
    if r[:bad].any?
      notes << "有 #{r[:bad].length} 條線段太短或斷面無法成立，已略過。"
    end
    note = downgrade_note(r)
    notes << note if note
    dbg("段 #{r[:segs_n]}／斜接 #{r[:miters]}／節點 #{r[:joints]}／面 #{faces.length}")
    result = { ok: true, group: group, faces_made: faces.length, open_edges: boundary + nonmanifold,
               boundary_edges: boundary, nonmanifold_edges: nonmanifold, fails: [],
               notes: notes, segs: r[:segs_n], miters: r[:miters], straight: r[:straight], joints: r[:joints],
               downgraded: r[:down].length, area_mm2: r[:area_mm2], path_mm: r[:path_mm],
               downgraded_positions_mm: r[:downgraded_positions_mm],
               cap: o[:cap] }
    committed = model.commit_operation
    raise GeometryError, 'SketchUp 無法完成這次轉換。' unless committed

    result
  ensure
    model.abort_operation if started && !committed
  end

  def self.apply(sel, opts, silent = false)
    model = Sketchup.active_model
    return { ok: false, msg: '請先開啟 SketchUp 模型。' } unless model

    o = sanitize(opts)
    request = ConversionRequest.new(model, sel)
    request.watch
    request.check_sources!
    apply_segments(model, collect_segments(request.selection), o, silent, request: request)
  rescue StandardError => e
    { ok: false, msg: e.message }
  ensure
    request.release if request
  end

  def self.apply_segments(model, segs, o, silent = false, request: nil, preview: false)
    return { ok: false, msg: '選取範圍裡沒有可用的線條。' } if segs.empty?

    unless request
      own_request = request = ConversionRequest.new(model)
      request.watch
      request.check_sources!
    end

    request.check!
    vmap = segment_graph(segs)
    minimum, budget = face_estimate(segs, o, vmap)
    if minimum > MAX_FACES
      return { ok: false, retry_settings: true, msg: face_limit_message(minimum) }
    end
    if budget > WARN_N && !silent && !preview
      response = UI.messagebox("預估最多 #{budget} 個面。請等整批寫入完成。可用一次復原移除輸出。\n要繼續嗎？", MB_OKCANCEL)
      return { ok: false, cancelled: true } unless response == IDOK
    end

    request.check!
    r = build(segs, o, vmap, max_faces: MAX_FACES)
    return { ok: false, retry_settings: true, msg: face_limit_message(r[:nfaces]) } if r[:exceeded]
    return { ok: false, msg: '線段太短或斷面無法成立，請調整線段或斷面尺寸。' } if r[:quads].empty?

    if preview
      return { ok: true, plan: { sections: r[:segs_n], faces: r[:nfaces], caps: r[:caps].size,
                                 openings: r[:expected_boundary], note: downgrade_note(r) } }
    end

    write_result(model, r, o, request)
  rescue StandardError => e
    { ok: false, msg: e.message }
  ensure
    own_request.release if own_request
  end

  def self.face_limit_message(count)
    "預估 #{count} 個面，超過單次 200,000 面上限。\n" \
      '請減少線條數量，或把圓形的分段數調小。'
  end

  def self.shape_label(o)
    case o[:shape]
    when :circle then '圓管'
    when :square then '方管'
    else              '矩管'
    end
  end

  def self.cm_text(millimetres)
    format('%.12g', millimetres.to_f / 10.0)
  end

  def self.downgrade_note(geometry)
    count = geometry[:down].length
    return if count.zero?

    points = geometry[:downgraded_positions_mm]
    locations = points.map { |point| "(#{point.map { |value| cm_text(value) }.join(', ')})" }
    label = points.length < count ? "前 #{points.length} 處座標" : '接點座標'
    "有 #{count} 個斜接無法密合，改成平切。#{label}（cm）#{locations.join('、')}。"
  end

  def self.size_label(o)
    a = cm_text(o[:size_a_mm])
    case o[:shape]
    when :circle then "ø#{a} cm"
    when :square then "#{a}□ cm"
    else              "#{a}×#{cm_text(o[:size_b_mm])} cm"
    end
  end

  def self.number(value, label, range)
    message = "#{label}請輸入 #{range.begin} 至 #{range.end} 之間的數字。"
    number = Float(value)
    raise ArgumentError, message unless number.finite? && range.cover?(number)

    number
  rescue ArgumentError, TypeError
    raise ArgumentError, message
  end

  def self.mode(value, choices, label)
    return value if choices.any? { |key, _| key == value }

    raise ArgumentError, "請重新選擇#{label}。"
  end

  def self.profile_size(value, label, default_unit)
    message = format('%s請輸入 %g 至 %g cm 的尺寸。', label, MIN_MM / 10.0, MAX_MM / 10.0)
    if defined?(Length) && value.is_a?(Length)
      value = to_mm(value)
    else
      measurement = LENGTH_INPUT.match(value.to_s.strip)
      raise ArgumentError, message unless measurement

      scale = LENGTH_UNITS.fetch((measurement[2] || default_unit).downcase)
      value = Float(measurement[1].tr(',', '.')) * scale
    end
    raise ArgumentError, message unless value.finite? && value.between?(MIN_MM, MAX_MM)

    value
  end

  def self.sanitize(opts, default_unit = 'mm')
    raise ArgumentError, '管件設定格式不正確。' unless opts.is_a?(Hash)

    options = DEF.merge(opts)
    shape = mode(options[:shape], SHAPE_MODES, '斷面形狀')
    sa = profile_size(options[:size_a], '斷面尺寸 A', opts.key?(:size_a) ? default_unit : 'mm')
    sb = profile_size(options[:size_b], '斷面尺寸 B', opts.key?(:size_b) ? default_unit : 'mm')
    rotation = number(options[:rot], '斷面旋轉（度）', -360.0..360.0)
    segments = number(options[:segs], '圓形分段數', MIN_SEG..MAX_SEG)
    raise ArgumentError, '圓形分段數必須是整數。' unless segments == segments.to_i

    weld_mm = to_mm(KEYQ)
    if shape == :circle && sa * Math.sin(Math::PI / segments) < weld_mm
      maximum = (Math::PI / Math.asin(weld_mm / sa)).floor
      raise ArgumentError, format('圓形弦長小於 %.5f cm 的併點容差。此直徑最多 %d 段，請減少分段或增大直徑。', weld_mm / 10.0, maximum)
    end

    { shape: shape,
      size_a: mm(sa), size_b: mm(sb), size_a_mm: sa, size_b_mm: sb,
      rot: rotation, segs: segments.to_i,
      align: mode(options[:align], ALIGN_MODES, '斷面方向'),
      joint: mode(options[:joint], JOINT_MODES, '接頭處理'),
      cap: mode(options[:cap], CAP_MODES, '端部封口') }
  end

  def self.fingerprint
    @fingerprint ||= StudioX4.fingerprint(__FILE__)
  end

  def self.build_info
    "#{TOOLNAME} v#{VERSION}  build #{fingerprint || '?'}  (#{__FILE__})"
  end

  def self.about_text
    "#{TOOLNAME}　v#{VERSION}\n\n" \
    "選任意線條（直線、曲線、交叉、網狀都可以）→ 變成管件或型材。\n" \
    "圓形給 MEP 管線；方形／矩形給格柵、屏風、帷幕骨架。\n\n" \
    "#{StudioX4::AUTHOR}\n#{StudioX4::URL}\n#{StudioX4::COPYRIGHT}"
  end

  # ============================ UI ============================
  def self.result_text(r)
    bends = r[:miters] - r[:straight]
    head = "已轉換 #{r[:segs]} 段中心線，建立 #{r[:faces_made]} 個面。\n" \
           "斜接 #{bends} 處／直通 #{r[:straight]} 處／節點 #{r[:joints]} 處\n" \
           "斷面積 #{(r[:area_mm2] / 100.0).round(3)} cm²／中心線長 #{cm_text(r[:path_mm].round(2))} cm"
    notes = r[:notes].dup
    if r[:boundary_edges] > 0
      if r[:cap] == :open
        head += "\n開口邊 #{r[:boundary_edges]} 條"
      else
        notes << "有 #{r[:boundary_edges]} 條邊只接到一個面，管件有開口。"
      end
    end
    if r[:nonmanifold_edges] > 0
      notes << "有 #{r[:nonmanifold_edges]} 條邊的接面數異常，請檢查交會或重疊處。"
    end
    StudioX4.done_text(head, notes, r[:fails])
  end

  def self.preference_values(options)
    options.slice(*DEF.keys).merge(size_a: options[:size_a_mm], size_b: options[:size_b_mm])
  end

  def self.saved_settings
    return @last if @last

    stored = JSON.parse(Sketchup.read_default(PREFERENCES, 'last_options', '{}'))
    return DEF unless stored.is_a?(Hash)

    opts = FIELDS.each_with_object({}) do |(key, _, choices), result|
      name = key.to_s
      next unless stored.key?(name)

      value = stored.fetch(name)
      result[key] = choices ? choices.map(&:first).find { |choice| choice.to_s == value } : value
    end
    preference_values(sanitize(opts))
  rescue JSON::ParserError, ArgumentError, TypeError, IOError, SystemCallError
    DEF
  end

  def self.remember_settings(options)
    @last = preference_values(options)
    Sketchup.write_default(PREFERENCES, 'last_options', JSON.generate(@last)) != false
  rescue StandardError
    false
  end

  def self.prompt
    model = Sketchup.active_model
    return unless model

    request = ConversionRequest.new(model, model.selection, watch_selection: true)
    request.watch
    request.check_sources!
    segments = collect_segments(request.selection)
    if segments.empty?
      StudioX4.need_selection(TOOLNAME,
        "• 選取原始直線、曲線或網狀中心線。\n" \
        '• 也可選取含有中心線的群組或元件。')
      return
    end

    saved = saved_settings
    captions = FIELDS.map { |_, caption, _| caption } + ['動作']
    defaults = FIELDS.map do |key, _, choices|
      value = saved.fetch(key)
      if choices
        choices.to_h.fetch(value)
      elsif %i[size_a size_b].include?(key)
        cm_text(value)
      else
        value
      end
    end + [CREATE_ACTION]
    lists = FIELDS.map { |_, _, choices| choices ? choices.map(&:last).join('|') : '' } +
            [[CREATE_ACTION, PLAN_ACTION].join('|')]
    title = StudioX4.title(TOOLNAME, VERSION, "已選 #{segments.length} 段中心線")
    loop do
      entered = UI.inputbox(captions, defaults, lists, title)
      return unless entered

      preview = entered[FIELDS.length] == PLAN_ACTION
      defaults = entered.first(FIELDS.length) + [preview ? PLAN_ACTION : CREATE_ACTION]
      opts = FIELDS.zip(entered).map do |(key, _, choices), value|
        [key, choices ? choices.to_h.key(value) : value]
      end.to_h
      begin
        options = sanitize(opts, 'cm')
      rescue ArgumentError => e
        StudioX4.say_error(TOOLNAME, e.message)
        next
      end

      result = apply_segments(model, segments, options, request: request, preview: preview)
      next if result[:cancelled]

      unless result[:ok]
        StudioX4.say_error(TOOLNAME, result[:msg])
        next if result[:retry_settings]

        return
      end

      if preview
        plan = result.fetch(:plan)
        message = "預計轉換 #{plan[:sections]} 段中心線，建立 #{plan[:faces]} 個面。\n" \
                  "管端封口 #{plan[:caps]} 個，#{plan[:openings]} 條開口邊。尚未寫入模型。"
        message += "\n#{plan[:note]}" if plan[:note]
        StudioX4.say(TOOLNAME, message)
        defaults[-1] = CREATE_ACTION
        next
      end

      result[:notes] << '未能儲存下次開啟 SketchUp 時的預設值。' unless remember_settings(options)
      StudioX4.say(TOOLNAME, result_text(result))
      return
    end
  rescue GeometryError => error
    StudioX4.say_error(TOOLNAME, error.message)
  ensure
    request.release if request
  end

  unless file_loaded?(__FILE__)
    label = '線轉管／型材…'
    action = proc { StudioX4.with_plugins_modeling_command('tubes') { prompt } }
    command = UI::Command.new(label, &action)
    command.tooltip = '線轉管／型材'
    command.status_bar_text = '選取中心線，沿線生成圓管、方管或矩形型材。'
    icon_path = File.join(__dir__, 'icons', 'tubes.svg')
    vector = icon_path if Sketchup.version.to_i >= 27 && File.file?(icon_path)
    command.small_icon = vector || File.join(__dir__, 'icons', 'tubes_24.png')
    command.large_icon = vector || File.join(__dir__, 'icons', 'tubes_32.png')
    StudioX4.register_plugin_action('tubes', 'launch', label, &action)

    @toolbar = UI::Toolbar.new(TOOLNAME)
    @toolbar.add_item(command)
    @toolbar.get_last_state == TB_NEVER_SHOWN ? @toolbar.show : @toolbar.restore
    # 「關於」由共用層統一放在分頁最後，每支外掛不要各放一個
    StudioX4.register_tool(TOOLNAME, VERSION) if StudioX4.respond_to?(:register_tool)
    file_loaded(__FILE__)
  end

end
end
