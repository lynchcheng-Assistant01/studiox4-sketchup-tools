# X4 格柵／百葉系統 SketchUp 幾何測試
#
# 核心判準（算得出來的量）：
#   葉片總體積 = Σ（面 ∩ 每一條帶 的面積）× 深度
#   —— 端部沒有跟著面的輪廓收邊，這個數字就對不上。圓形、環形、L 形都用同一條驗。
#   期望值由測試自己的 2D 裁切 + 鞋帶公式算，不走外掛的程式碼路徑。
require 'json'

module X4LV01
  def self.scratch?(model)
    model && model == Sketchup.active_model && model.path.to_s.empty? &&
      Array(model.active_path).empty? && model.entities.length.zero?
  end

  def self.clear_scratch(model)
    model.start_operation('清理格柵測試', true)
    model.entities.erase_entities(model.entities.to_a)
    model.commit_operation
  rescue StandardError
    model.abort_operation
    raise
  end

  def self.log(message)
    @log << message
  end

  def self.mm(v); v.to_f.mm; end
  def self.tm(v); v.to_f / 1.mm; end

  # ---- 散度定理算體積（群組裡有多個互不相連的實體，Group#volume 不能用）----
  def self.vol_mm3(ents)
    v6 = 0.0
    ents.grep(Sketchup::Face).each do |f|
      me = f.mesh
      me.polygons.each do |pg|
        next if pg.length < 3
        a = me.point_at(pg[0].abs); b = me.point_at(pg[1].abs); c = me.point_at(pg[2].abs)
        v6 += (a.x * (b.y * c.z - b.z * c.y) -
               a.y * (b.x * c.z - b.z * c.x) +
               a.z * (b.x * c.y - b.y * c.x))
      end
    end
    local = (v6 / 6.0).abs / (1.mm * 1.mm * 1.mm)
    local + ents.grep(Sketchup::Group).sum do |group|
      tr = group.transformation
      x, y, z = [X_AXIS, Y_AXIS, Z_AXIS].map { |axis| axis.transform(tr) }
      vol_mm3(group.entities) * ((x * y) % z).abs
    end
  end

  def self.bad_edges(entities)
    local = entities.grep(Sketchup::Edge).count do |edge|
      faces = edge.faces
      faces.length != 2 || edge.reversed_in?(faces[0]) == edge.reversed_in?(faces[1])
    end
    local + entities.grep(Sketchup::Group).sum { |group| bad_edges(group.entities) }
  end

  # ---- 2D：把多邊形裁到 y ∈ [lo,hi]，回傳有號面積（mm²）----
  def self.clip_y(poly, lo, hi)
    cut = lambda { |pts, keep_above, val|
      out = []
      m = pts.length
      return [] if m < 3
      m.times do |i|
        a = pts[i]; b = pts[(i + 1) % m]
        da = keep_above ? a[1] - val : val - a[1]
        db = keep_above ? b[1] - val : val - b[1]
        out << a if da >= 0
        if (da < 0 && db > 0) || (da > 0 && db < 0)
          t = da / (da - db)
          out << [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t]
        end
      end
      out }
    p1 = cut.call(poly, true, lo)
    cut.call(p1, false, hi)
  end

  def self.area2d(poly)
    return 0.0 if poly.length < 3
    s = 0.0
    m = poly.length
    m.times { |i| a = poly[i]; b = poly[(i + 1) % m]; s += a[0] * b[1] - b[0] * a[1] }
    s * 0.5
  end

  # 面的所有 loop → 2D（外圈正、內圈負，面積相加就自動扣掉開口）
  def self.loops_2d(face, org, run, span)
    face.loops.map { |lp|
      pts = lp.vertices.map { |v|
        d = v.position - org
        [tm(d % run), tm(d % span)] }
      a = area2d(pts)
      lp.outer? ? (a < 0 ? pts.reverse : pts) : (a > 0 ? pts.reverse : pts) }
  end

  # 期望體積：Σ 每條帶的面積 × 深度
  # 傾角 0：Σ 帶面積 × 深度（精確）
  # 傾角 ≠0：斷面是 寬×深 的矩形，體積 = Σ 帶內的葉片長度 × 寬 × 深
  #          （長度用帶中線的 run 長度量，只對「上下邊界平行 run」的面成立 → 只用在長方形）
  def self.expect_vol(loops, qmin, qmax, bh, pitch, depth)
    tol = 0.05
    tot = 0.0
    k = 0
    loop do
      q0 = qmin + k * pitch
      break if q0 + bh > qmax + tol
      tot += loops.inject(0.0) { |s, lp| s + area2d(clip_y(lp, q0, q0 + bh)) }
      k += 1
      break if k > 20_000
    end
    [tot * depth, k]
  end

  def self.check(g, tag, probs)
    ents = g.entities
    nf = ents.grep(Sketchup::Face).length
    # 每個獨立的葉片殼，其邊都恰好連接兩個方向一致的面。
    oe = bad_edges(ents)
    v = vol_mm3(ents)
    log format('  %s：面 %d／破邊 %d／體積 %.0f mm³', tag, nf, oe, v)
    probs << "#{tag} 有 #{oe} 條破邊（葉片不是封閉實體）" unless oe.zero?
    [nf, oe, v]
  end

  # 所有葉片的頂點投影回面上，不可以跑到面的輪廓外
  def self.inside_face(g, face, org, run, span, tag, probs, tol_mm = 0.05)
    worst = 0.0
    g.entities.grep(Sketchup::Face).each do |f|
      f.vertices.each do |vt|
        d = vt.position - org
        q = org.offset(run, d % run).offset(span, d % span)
        next if face.classify_point(q) == Sketchup::Face::PointInside ||
                face.classify_point(q) == Sketchup::Face::PointOnEdge ||
                face.classify_point(q) == Sketchup::Face::PointOnVertex
        # 落在外面 → 量它離輪廓多遠
        dd = face.edges.map { |e|
          a = e.start.position; b = e.end.position
          ab = b - a
          t = ab.length.to_f < 1e-9 ? 0.0 : [[((q - a) % ab) / (ab % ab), 0.0].max, 1.0].min
          q.distance(a.offset(ab, t * ab.length)) }.min
        worst = tm(dd) if tm(dd) > worst
      end
    end
    log format('  %s 葉片跑到面外最遠 %.4f mm（必須 ≈ 0）', tag, worst)
    probs << "#{tag} 葉片超出面的輪廓 #{worst.round(3)} mm" if worst > tol_mm
    worst
  end

  # ---- 造面：垂直平面上的多邊形（法向 -Y）----
  def self.vface(model, pts2d, hole2d = nil)
    ents = model.active_entities
    p3 = pts2d.map { |x, z| Geom::Point3d.new(mm(x), 0, mm(z)) }
    f = ents.add_face(p3)
    if hole2d
      h3 = hole2d.map { |x, z| Geom::Point3d.new(mm(x), 0, mm(z)) }
      hf = ents.add_face(h3)
      hf.erase! if hf && hf.valid?
      f = ents.grep(Sketchup::Face).max_by { |q| q.area }
    end
    f
  end

  def self.circle_pts(cx, cz, r, n)
    (0...n).map { |i| t = 2 * Math::PI * i / n; [cx + r * Math.cos(t), cz + r * Math.sin(t)] }
  end

  def self.run(model = Sketchup.active_model, suite: :all)
    return { ok: false, problems: ['請在空白且未儲存的 SketchUp 模型根層執行測試'] } unless scratch?(model)
    return { ok: false, problems: ['找不到 X4 格柵／百葉外掛'] } unless defined?(StudioX4::Louvres)
    return { ok: false, problems: ['未知的測試套件'] } unless %i[all legacy improvements].include?(suite)

    @log = []
    lv = StudioX4::Louvres
    probs = []
    probs.concat(run_legacy(model, lv)) unless suite == :improvements
    probs.concat(run_improvements(model, lv)) unless suite == :legacy
    { ok: probs.empty?, suite: suite.to_s, version: lv::VERSION, problems: probs, log: @log }
  rescue StandardError => e
    { ok: false, suite: suite.to_s, problems: ["#{e.class}: #{e.message}"], log: @log,
      backtrace: e.backtrace.first(8) }
  ensure
    clear_scratch(model) if defined?(lv) && lv && model.entities.length.positive?
  end

  def self.run_legacy(model, lv)
    probs = []
    log "版本 #{lv::VERSION} / #{lv::TOOLNAME}"
    probs << "名稱不是 X4格柵/百葉系統（#{lv::TOOLNAME}）" unless lv::TOOLNAME == 'X4格柵/百葉系統'

    wdt = 20.0; dep = 40.0; gap = 20.0   # Lynch 指定的內定值
    base = { width: wdt, depth: dep, gap: gap, tilt: 0.0, side: :front }

    # 共用：跑一次 + 用期望體積驗
    runcase = lambda { |tag, face, opts, tiltbh|
      fr = lv.frame(face)
      run, span = lv.axes(fr, opts[:dir] == :vertical ? 90.0 : (opts[:dir_deg] || 0.0))
      loops = loops_2d(face, fr[:org], run, span)
      qs = loops.flatten(1).map { |p| p[1] }
      r = lv.generate([face], opts, true)
      unless r[:ok]
        probs << "#{tag} 失敗：#{r[:msg]}"
        next nil
      end
      nf, oe, v = check(r[:group], tag, probs)
      exp, nb = expect_vol(loops, qs.min, qs.max, tiltbh, r[:pitch_mm], dep)
      log format('  %s 體積 %.0f／理論 %.0f（差 %.4f%%）／帶數 %d／片數 %d',
                 tag, v, exp, exp.zero? ? 0 : (v - exp) / exp * 100, nb, r[:blades])
      probs << "#{tag} 體積 #{v.round(0)} 與理論 #{exp.round(0)} 差 " \
               "#{exp.zero? ? '∞' : ((v - exp) / exp * 100).round(3)}%（端部沒跟著輪廓收邊）" \
        if exp <= 0 || (v - exp).abs > exp * 0.001
      [r, fr, run, span]
    }

    # ---------- A. 長方形（最基本，端部就是直的）----------
    model.start_operation('A', true)
    fa = vface(model, [[0, 0], [2000, 0], [2000, 1000], [0, 1000]])
    model.commit_operation
    runcase.call('A 長方形 水平', fa, base.merge(dir: :horizontal), wdt)
    clear_scratch(model)

    # ---------- B. ★ 圓形：端部必須跟著圓弧收 ----------
    model.start_operation('B', true)
    fb = vface(model, circle_pts(0, 0, 1000, 48))
    model.commit_operation
    log "B 圓形面：邊 #{fb.edges.length}（應 48）"
    got = runcase.call('B 圓形 水平', fb, base.merge(dir: :horizontal), wdt)
    if got
      rB, frB, runB, spanB = got
      inside_face(rB[:group], fb, frB[:org], runB, spanB, 'B', probs)
    end
    clear_scratch(model)

    # ---------- C. 圓形 + 垂直方向 ----------
    model.start_operation('C', true)
    fc = vface(model, circle_pts(0, 0, 1000, 48))
    model.commit_operation
    got = runcase.call('C 圓形 垂直', fc, base.merge(dir: :vertical), wdt)
    if got
      rC, frC, runC, spanC = got
      inside_face(rC[:group], fc, frC[:org], runC, spanC, 'C', probs)
    end
    clear_scratch(model)

    # ---------- D. 圓形 + 自訂 45 度 ----------
    model.start_operation('D', true)
    fd = vface(model, circle_pts(0, 0, 1000, 48))
    model.commit_operation
    got = runcase.call('D 圓形 45 度', fd, base.merge(dir: :custom, dir_deg: 45.0), wdt)
    if got
      rD, frD, runD, spanD = got
      inside_face(rD[:group], fd, frD[:org], runD, spanD, 'D', probs)
    end
    clear_scratch(model)

    # ---------- E. 有開口的面（環形）→ 葉片要自動斷開 ----------
    model.start_operation('E', true)
    fe = vface(model, circle_pts(0, 0, 1000, 48), circle_pts(0, 0, 400, 32))
    model.commit_operation
    log "E 環形面：loop #{fe.loops.length}（應 2）"
    probs << "E 面沒有開口（loop #{fe.loops.length}）" unless fe.loops.length == 2
    got = runcase.call('E 環形 水平', fe, base.merge(dir: :horizontal), wdt)
    if got
      rE, frE, runE, spanE = got
      inside_face(rE[:group], fe, frE[:org], runE, spanE, 'E', probs)
    end
    clear_scratch(model)

    # ---------- F. L 形（凹形）----------
    model.start_operation('F', true)
    ff = vface(model, [[0, 0], [2000, 0], [2000, 800], [800, 800], [800, 2000], [0, 2000]])
    model.commit_operation
    runcase.call('F L 形 水平', ff, base.merge(dir: :horizontal), wdt)
    clear_scratch(model)

    # ---------- G. 傾角 30 度：斷面高變大，帶數變少 ----------
    model.start_operation('G', true)
    fg = vface(model, [[0, 0], [2000, 0], [2000, 1000], [0, 1000]])
    model.commit_operation
    a30 = 30.0 * Math::PI / 180.0
    bh30 = dep * Math.sin(a30) + wdt * Math.cos(a30)     # 旋轉後沿排列方向佔的高度
    fr30 = lv.frame(fg)
    run30, span30 = lv.axes(fr30, 0.0)
    lp30 = loops_2d(fg, fr30[:org], run30, span30)
    qs30 = lp30.flatten(1).map { |p| p[1] }
    rG = lv.generate([fg], base.merge(dir: :horizontal, tilt: 30.0), true)
    got = nil
    if rG[:ok]
      nfG, oeG, vG = check(rG[:group], 'G 長方形 傾角30', probs)
      nb30 = 0
      kk = 0
      loop do
        q0 = qs30.min + kk * rG[:pitch_mm]
        break if q0 + bh30 > qs30.max + 0.05
        nb30 += 1; kk += 1
        break if kk > 20_000
      end
      expG = nb30 * 2000.0 * wdt * dep      # 每片：長 2000 × 斷面 20×40
      log format('  G 體積 %.0f／理論 %.0f（差 %.4f%%）／帶數 %d／片數 %d',
                 vG, expG, (vG - expG) / expG * 100, nb30, rG[:blades])
      probs << "G 體積 #{vG.round(0)} 與理論 #{expG.round(0)} 差 #{((vG - expG) / expG * 100).round(3)}%" \
        if (vG - expG).abs > expG * 0.001
      got = [rG]
    else
      probs << "G 失敗：#{rG[:msg]}"
    end
    if got
      rG, = got
      log format('  G 斷面高 %.2f mm（理論 %.2f）', rG[:blade_h_mm], bh30)
      probs << "G 斷面高 #{rG[:blade_h_mm].round(2)} ≠ 理論 #{bh30.round(2)}" \
        if (rG[:blade_h_mm] - bh30).abs > 0.05
    end
    clear_scratch(model)

    # ---------- H. 起始面：前／中／後 ----------
    %i[front middle back].each do |sd|
      model.start_operation("H#{sd}", true)
      fh = vface(model, [[0, 0], [1000, 0], [1000, 600], [0, 600]])
      model.commit_operation
      rH = lv.generate([fh], base.merge(dir: :horizontal, side: sd), true)
      if rH[:ok]
        bb = rH[:group].bounds
        ymin = tm(bb.min.y); ymax = tm(bb.max.y)
        log format('  H %s：葉片沿法向 %.1f … %.1f mm（面在 0；法向 -Y）', sd, ymin, ymax)
        case sd
        when :front  then probs << "H front 應整片在面前方（-Y 側），實得 #{ymin.round(1)}…#{ymax.round(1)}" if ymax > 0.1
        when :back   then probs << "H back 應整片在面後方（+Y 側），實得 #{ymin.round(1)}…#{ymax.round(1)}" if ymin < -0.1
        else              probs << "H middle 應跨在面上，實得 #{ymin.round(1)}…#{ymax.round(1)}" if ymin > -0.1 || ymax < 0.1
        end
      else
        probs << "H #{sd} 失敗：#{rH[:msg]}"
      end
      clear_scratch(model)
    end

    # ---------- I. 戳印 + 命名 ----------
    model.start_operation('I', true)
    fi = vface(model, [[0, 0], [1200, 0], [1200, 800], [0, 800]])
    model.commit_operation
    rI = lv.generate([fi], base.merge(dir: :custom, dir_deg: 30.0, tilt: 15.0), true)
    if rI[:ok]
      g = rI[:group]
      got = {}
      %w[tool version author url copyright build direction dir_deg width_mm depth_mm gap_mm tilt_deg side]
        .each { |k| got[k] = g.get_attribute('StudioX4', k) }
      log "I 戳印：#{got.inspect}"
      log "I 群組名：#{g.name}"
      probs << "I 戳印 tool 錯：#{got['tool'].inspect}" unless got['tool'] == 'X4格柵/百葉系統'
      probs << "I 戳印 url 錯：#{got['url'].inspect}" unless got['url'] == 'https://www.studiox4.com'
      probs << 'I 戳印缺 build' unless got['build'].to_s =~ /\A[0-9a-f]{16}\z/
      probs << "I 戳印 dir_deg 錯：#{got['dir_deg'].inspect}" unless (got['dir_deg'].to_f - 30).abs < 0.01
      probs << "I 戳印 tilt_deg 錯：#{got['tilt_deg'].inspect}" unless (got['tilt_deg'].to_f - 15).abs < 0.01
      probs << "I 戳印 width_mm 錯：#{got['width_mm'].inspect}" unless (got['width_mm'].to_f - wdt).abs < 0.01
      probs << 'I 模型層級沒戳印' unless model.get_attribute('StudioX4', 'url') == 'https://www.studiox4.com'
      probs << 'StudioX4.menu 不存在' unless StudioX4.respond_to?(:menu)
      probs << '舊的 d / rs 定義沒清乾淨' if lv.constants.map(&:to_s).any? { |c|
        c == 'DEPTH_MODES' || c == 'SPACE_MODES' || c == 'ORIENT_MODES' }
    else
      probs << "I 失敗：#{rI[:msg]}"
    end
    clear_scratch(model)

    probs
  end

  def self.rectangle(model, width, height)
    vface(model, [[0, 0], [width, 0], [width, height], [0, height]])
  end

  def self.run_improvements(model, lv)
    probs = []
    run_case(model, 'J 輸入與空結果', probs) do
      face = rectangle(model, 1000, 10)
      model.set_attribute('StudioX4', 'tool', '格柵測試標記')
      material_count = model.materials.length
      entity_count = model.entities.length
      [lv.generate([face], { width: '' }, true), lv.generate([face], {}, true)].each do |result|
        probs << 'J 無效尺寸或太矮的面被當作成功' if result[:ok]
      end
      probs << 'J 失敗改動了面、材質或模型戳印' unless model.entities.length == entity_count &&
        model.materials.length == material_count && model.get_attribute('StudioX4', 'tool') == '格柵測試標記'
    end

    run_case(model, 'K 編輯中的群組與重複選面', probs) do
      parent = model.entities.add_group
      parent.transform!(Geom::Transformation.translation([mm(3000), mm(1200), mm(600)]))
      face = parent.entities.add_face([[0, 0, 0], [mm(1000), 0, 0], [mm(1000), 0, mm(75)], [0, 0, mm(75)]])
      probs << 'K 根層接受其他群組的面' if lv.generate([face], {}, true)[:ok]
      model.active_path = Sketchup::InstancePath.new([parent])
      result = lv.generate([face, face], {}, true)
      probs << 'K 未在編輯中的群組生成唯一兩片' unless result[:ok] && result[:blades] == 2 &&
        result[:group].parent == model.active_entities.parent
      if result[:ok]
        volume = vol_mm3(result[:group].entities)
        probs << 'K 重複選面或群組偏移造成體積錯誤' if (volume - 1_600_000.0).abs > 1.0
      end
    end

    { start: 0.0, center: 7.5, end: 15.0 }.each do |align, expected|
      run_case(model, "L 排列對齊 #{align}", probs) do
        face = rectangle(model, 1000, 75)
        result = lv.generate([face], { align: align }, true)
        unless result[:ok]
          probs << "L #{align} 失敗：#{result[:msg]}"
          next
        end
        group = result[:group]
        bounds = [tm(group.bounds.min.z), tm(group.bounds.max.z)]
        log "  L #{align}：Z #{bounds.map { |n| n.round(3) }.join('…')} mm"
        probs << "L #{align} 端點或排列數錯誤" unless result[:blades] == 2 &&
          (bounds[0] - expected).abs < 0.05 && (bounds[1] - expected - 60.0).abs < 0.05
        probs << "L #{align} 戳印錯誤" unless group.get_attribute('StudioX4', 'align') == align.to_s
      end
    end

    run_case(model, 'M 零間隔保留獨立葉片', probs) do
      face = rectangle(model, 1000, 60)
      result = lv.generate([face], { gap: 0 }, true)
      unless result[:ok]
        probs << "M 失敗：#{result[:msg]}"
        next
      end
      groups = result[:group].entities.grep(Sketchup::Group)
      vols = groups.map { |g| vol_mm3(g.entities) }
      log "  M #{groups.length} 片群組：體積 #{vols.map(&:round).join(' / ')} mm³"
      probs << 'M 葉片黏合、破邊或體積錯誤' unless result[:blades] == 3 && groups.length == 3 &&
        vols.all? { |v| (v - 800_000.0).abs < 1.0 } &&
        groups.all? { |g| g.entities.grep(Sketchup::Edge).all? { |e| e.faces.length == 2 } }
    end

    run_case(model, 'N 傾斜凸形保留不在取樣點上的尖端', probs) do
      face = vface(model, [[0, 0], [700, 0], [1200, 10], [700, 50], [0, 50]])
      result = lv.generate([face], { tilt: 30 }, true)
      unless result[:ok]
        probs << "N 失敗：#{result[:msg]}"
        next
      end
      qd = 40.0 * Math.sin(Math::PI / 6)
      qw = 20.0 * Math.cos(Math::PI / 6)
      width = ->(z) { z <= 10.0 ? 700 + 50 * z : 1200 - 12.5 * (z - 10) }
      thickness = ->(z) { ([qd, z].min - [0.0, z - qw].max) * 800.0 / (qd * qw) }
      integrand = ->(z) { width.call(z) * thickness.call(z) }
      want = [0.0, 10.0, qw, qd, qw + qd].each_cons(2).sum do |a, b|
        (b - a) * (integrand.call(a) + 4.0 * integrand.call((a + b) * 0.5) + integrand.call(b)) / 6.0
      end
      group = result[:group]
      _faces, _bad, got = check(group, 'N', probs)
      point = tm(group.bounds.max.x)
      log format('  N 末端 %.3f mm，體積 %.3f／理論 %.3f mm³', point, got, want)
      probs << 'N 尖端或傾斜凸形體積錯誤' unless result[:blades] == 1 &&
        (point - 1200.0).abs < 0.05 && (want - got).abs / want < 0.0002
    end

    run_case(model, 'O 短面深葉片', probs) do
      face = rectangle(model, 20, 1600)
      result = lv.generate([face], { depth: 8000, tilt: 5, side: :middle }, true)
      unless result[:ok]
        probs << "O 失敗：#{result[:msg]}"
        next
      end
      _faces, _bad, got = check(result[:group], 'O', probs)
      want = 2.0 * 20 * 20 * 8000
      probs << 'O 葉片因長度短或深度大而被裁掉' unless result[:blades] == 2 && (want - got).abs / want < 0.0002
    end
    probs
  end

  def self.run_case(model, label, problems)
    yield
  rescue StandardError => e
    problems << "#{label}：#{e.class} #{e.message}"
  ensure
    model.active_path = nil unless Array(model.active_path).empty?
    clear_scratch(model) if model.entities.length.positive?
  end

  def self.benchmark(model = Sketchup.active_model, iterations: 5)
    return { ok: false, error: '請在空白且未儲存的 SketchUp 模型根層執行測試' } unless scratch?(model)
    return { ok: false, error: '找不到 X4 格柵／百葉外掛' } unless defined?(StudioX4::Louvres)

    lv = StudioX4::Louvres
    samples = []
    opts = { width: 20.0, depth: 40.0, gap: 20.0, tilt: 0.0, side: :front, dir: :horizontal }
    blades = nil
    details = nil
    verified = true
    (1 + iterations).times do |index|
      model.start_operation('環形格柵基準', true)
      face = vface(model, circle_pts(0, 0, 1800, 128), circle_pts(0, 0, 620, 64))
      model.commit_operation
      t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      result = lv.generate([face], opts, true)
      elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0
      return { ok: false, error: result[:msg] } unless result[:ok]
      blades = result[:blades]
      ents = result[:group].entities
      frame = lv.frame(face)
      run, span = lv.axes(frame, 0.0)
      loops = loops_2d(face, frame[:org], run, span)
      lo, hi = loops.flat_map { |polygon| polygon.map(&:last) }.minmax
      expected_volume, expected_rows = expect_vol(loops, lo, hi, opts[:width], opts[:width] + opts[:gap], opts[:depth])
      details = { volume_mm3: vol_mm3(ents).round(3), failed_rows: result[:fails].length,
                  bad_edges: bad_edges(ents), grouped_rows: ents.grep(Sketchup::Group).map(&:name),
                  row_failures: result[:fails], expected_rows: expected_rows, expected_volume_mm3: expected_volume.round(3) }
      volume_error = (details[:volume_mm3] - expected_volume).abs
      verified &&= blades == expected_rows && details[:failed_rows].zero? &&
        details[:bad_edges].zero? && volume_error <= expected_volume * 0.0001
      samples << (elapsed * 1000).round(3) unless index.zero?
      clear_scratch(model)
    end
    sorted = samples.sort
    mid = sorted.length / 2
    median = sorted.length.odd? ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2.0
    { ok: verified, version: lv::VERSION, shape: '環形 128 + 64 邊', blades: blades, samples_ms: samples,
      median_ms: median.round(3) }.merge(details)
  rescue StandardError => e
    { ok: false, error: "#{e.class}: #{e.message}", backtrace: e.backtrace.first(8) }
  ensure
    clear_scratch(model) if defined?(lv) && lv && model.entities.length.positive?
  end

  private_class_method :scratch?, :clear_scratch, :log, :vface, :rectangle, :run_legacy,
                       :run_improvements, :run_case
end
