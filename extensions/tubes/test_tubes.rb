# X4 TB01 — X4線轉管系統 第一輪
#
# 核心判準（算得出來的量）：
#   **只要接頭都是斜接，總體積 = 斷面積 × 路徑總長**（精確）
#   —— 斜切稜柱的體積 = 斷面積 × 形心到切面的距離，而形心軸剛好通過頂點。
#   接縫沒密合（有縫或重疊）、斷面扭轉、封口蓋錯地方，這個數字馬上就不對。
#   斷面積由測試自己用鞋帶公式算，不走外掛的程式碼路徑。
#
# 在全新、未儲存的空白 SketchUp 模型執行。載入檔案本身不會執行測試。
module X4TB01
  def self.log(message)
    @log << message if @log
  end

  def self.mm(v); v.to_f.mm; end
  def self.tm(v); v.to_f / 1.mm; end

  # 散度定理算體積（一個群組裡可能有多個互不相連的實體）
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
    (v6 / 6.0) / (1.mm * 1.mm * 1.mm)
  end

  # 測試自己算的斷面積（鞋帶），不用外掛的
  def self.area_of(shape, a, b, segs)
    pts = case shape
          when :circle
            r = a / 2.0
            (0...segs).map { |i| t = 2 * Math::PI * i / segs; [r * Math.cos(t), r * Math.sin(t)] }
          when :square then s = a / 2.0; [[-s, -s], [s, -s], [s, s], [-s, s]]
          else w = a / 2.0; h = b / 2.0; [[-w, -h], [w, -h], [w, h], [-w, h]]
          end
    s = 0.0
    m = pts.length
    m.times { |i| p = pts[i]; q = pts[(i + 1) % m]; s += p[0] * q[1] - q[0] * p[1] }
    (s * 0.5).abs
  end

  def self.lines(model, pts3, closed = false)
    ents = model.active_entities
    ents.to_a.each { |e| e.erase! if e.valid? }
    p3 = pts3.map { |x, y, z| Geom::Point3d.new(mm(x), mm(y), mm(z)) }
    es = []
    (p3.length - 1).times { |i| es << ents.add_line(p3[i], p3[i + 1]) }
    es << ents.add_line(p3[-1], p3[0]) if closed
    es.compact
  end

  def self.total_len(es)
    es.inject(0.0) { |s, e| s + tm(e.length) }
  end

  def self.check(g, tag, probs)
    ents = g.entities
    nf = ents.grep(Sketchup::Face).length
    oe = ents.grep(Sketchup::Edge).count { |e| n = e.faces.length; n != 2 }
    v = vol_mm3(ents)
    log format('  %s：面 %d／破邊 %d／體積 %.1f mm³', tag, nf, oe, v)
    probs << "#{tag} 有 #{oe} 條破邊" unless oe.zero?
    probs << "#{tag} 體積 #{v.round(1)} ≤ 0（面朝向錯了）" unless v > 0
    [nf, oe, v]
  end

  # ★ 主判準
  def self.check_vol(tag, v, area, len, probs, tol = 0.0005)
    exp = area * len
    log format('  %s 體積 %.1f／理論 斷面積 %.3f × 長 %.1f = %.1f（差 %.4f%%）',
               tag, v, area, len, exp, (v - exp) / exp * 100)
    probs << "#{tag} 體積 #{v.round(1)} 與理論 #{exp.round(1)} 差 " \
             "#{((v - exp) / exp * 100).round(3)}%（接縫沒密合或封口蓋錯）" \
      if (v - exp).abs > exp * tol
  end

  def self.run(model = Sketchup.active_model, tool: StudioX4::Tubes)
    unless model && model == Sketchup.active_model && model.path.empty? &&
           Array(model.active_path).empty? && model.entities.length.zero?
      return { ok: false, problems: ['請開啟全新、未儲存的空白 SketchUp 模型。'] }
    end

    @log = []
    tb = tool
    prior_debug = tb.instance_variable_get(:@dbg)
    tb.dbg = ->(message) { log('   ' + message.to_s) }
    probs = []
    log "版本 #{tb::VERSION} / #{tb::TOOLNAME}"
    probs << "名稱不是 X4線轉管系統（#{tb::TOOLNAME}）" unless tb::TOOLNAME == 'X4線轉管系統'

    dia = 50.0; sq = 60.0; rw = 50.0; rh = 100.0; nseg = 16
    ac = area_of(:circle, dia, 0, nseg)
    as = area_of(:square, sq, 0, 0)
    ar = area_of(:rect, rw, rh, 0)
    log format('斷面積：圓 ø%.0f N%d = %.3f／方 %.0f = %.1f／矩 %.0f×%.0f = %.1f',
               dia, nseg, ac, sq, as, rw, rh, ar)

    base = { size_a: dia, size_b: rh, rot: 0.0, segs: nseg,
             align: :notwist, joint: :auto, cap: :capped }

    # ---------- A. 一條直線 圓管 ----------
    model.start_operation('A', true); es = lines(model, [[0, 0, 0], [1000, 0, 0]]); model.commit_operation
    ln = total_len(es)
    rA = tb.apply(es, base.merge(shape: :circle), true)
    if rA[:ok]
      nf, oe, v = check(rA[:group], 'A 直線圓管', probs)
      check_vol('A', v, ac, ln, probs)
      probs << "A 面數 #{nf} ≠ #{nseg + 2}（#{nseg} 片管壁 + 2 封口）" unless nf == nseg + 2
    else
      probs << "A 失敗：#{rA[:msg]}"
    end
    model.start_operation('cA', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    # ---------- B. 一條直線 方管 ----------
    model.start_operation('B', true); es = lines(model, [[0, 0, 0], [1200, 0, 0]]); model.commit_operation
    ln = total_len(es)
    rB = tb.apply(es, base.merge(shape: :square, size_a: sq), true)
    if rB[:ok]
      nf, oe, v = check(rB[:group], 'B 直線方管', probs)
      check_vol('B', v, as, ln, probs)
      probs << "B 面數 #{nf} ≠ 6" unless nf == 6
    else
      probs << "B 失敗：#{rB[:msg]}"
    end
    model.start_operation('cB', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    # ---------- C. ★ 直角轉折：斜接必須密合 ----------
    model.start_operation('C', true)
    es = lines(model, [[0, 0, 0], [800, 0, 0], [800, 600, 0]])
    model.commit_operation
    ln = total_len(es)
    rC = tb.apply(es, base.merge(shape: :circle), true)
    if rC[:ok]
      nf, oe, v = check(rC[:group], 'C 直角轉折 圓管', probs)
      check_vol('C', v, ac, ln, probs)
      log "  C 斜接 #{rC[:miters]} 處／節點 #{rC[:joints]} 處／降級 #{rC[:downgraded]}"
      probs << "C 應有 1 個斜接轉角，實際 #{rC[:miters]}" unless rC[:miters] == 1
      probs << "C 不該有降級（90° 不算急轉）" unless rC[:downgraded].zero?
      # 斜接處不可以有封口面 → 面數 = 2 段 × nseg 管壁 + 2 個端封口
      probs << "C 面數 #{nf} ≠ #{2 * nseg + 2}（斜接處多蓋了封口＝內部面）" unless nf == 2 * nseg + 2
    else
      probs << "C 失敗：#{rC[:msg]}"
    end
    model.start_operation('cC', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    # ---------- D. 多段折線（各種角度）方管 ----------
    model.start_operation('D', true)
    es = lines(model, [[0, 0, 0], [600, 0, 0], [900, 400, 0], [900, 400, 500],
                       [1400, 700, 500], [1400, 700, 900]])
    model.commit_operation
    ln = total_len(es)
    rD = tb.apply(es, base.merge(shape: :square, size_a: sq), true)
    if rD[:ok]
      nf, oe, v = check(rD[:group], 'D 多段折線 方管', probs)
      check_vol('D', v, as, ln, probs)
      log "  D 段 #{rD[:segs]}／斜接 #{rD[:miters]}／降級 #{rD[:downgraded]}"
      probs << "D 應有 4 個斜接，實際 #{rD[:miters]}" unless rD[:miters] == 4
    else
      probs << "D 失敗：#{rD[:msg]}"
    end
    model.start_operation('cD', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    # ---------- E. 曲線（弧）圓管 ----------
    model.start_operation('E', true)
    ents = model.active_entities
    ents.to_a.each { |x| x.erase! if x.valid? }
    ce = ents.add_arc(ORIGIN, Geom::Vector3d.new(1, 0, 0), Geom::Vector3d.new(0, 0, 1),
                      mm(1000), 0, Math::PI, 24)
    model.commit_operation
    ln = total_len(ce)
    log "E 弧：#{ce.length} 段／總長 #{ln.round(2)} mm"
    rE = tb.apply(ce, base.merge(shape: :circle), true)
    if rE[:ok]
      nf, oe, v = check(rE[:group], 'E 弧線圓管', probs)
      check_vol('E', v, ac, ln, probs)
      smooth = rE[:group].entities.grep(Sketchup::Edge).count { |e| e.soft? && e.smooth? }
      log "  E 平滑邊 #{smooth} 條（圓管的縱縫與段接縫要抹平）"
      probs << 'E 圓管沒有平滑' if smooth.zero?
    else
      probs << "E 失敗：#{rE[:msg]}"
    end
    model.start_operation('cE', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    # ---------- F. ★ 不扭轉：每個斜接處的斷面軸必須是平行移送的結果 ----------
    model.start_operation('F', true)
    pts = (0..16).map { |i| t = i * Math::PI / 8.0
                            [400 * Math.cos(t), 400 * Math.sin(t), i * 60.0] }   # 3D 螺旋
    es = lines(model, pts)
    model.commit_operation
    ln = total_len(es)
    sg = tb.collect_segments(es)
    o = tb.sanitize(base.merge(shape: :rect, size_a: rw, size_b: rh))
    an = tb.analyse(sg, o)
    worst = 0.0
    an[:pairs].each do |key, j|
      k, i = key
      si = an[:vmap][k].find { |x, _| x == i }[1]
      sj = an[:vmap][k].find { |x, _| x == j }[1]
      dc = an[:away].call(i, si)
      dj = tb.vscale(an[:away].call(j, sj), -1.0)
      u1, v1 = tb.transport(an[:frames][i][0], an[:frames][i][1], an[:dirs][i], dc)
      u2, v2 = tb.transport(u1, v1, dc, dj)
      u3, v3 = tb.transport(u2, v2, dj, an[:dirs][j])
      d = [(u3 - an[:frames][j][0]).length.to_f, (v3 - an[:frames][j][1]).length.to_f].max
      worst = d if d > worst
    end
    log format('  F 斷面軸與平行移送的最大偏差 %.3e（必須 ≈ 0 ⇒ 沒有扭轉）', worst)
    probs << "F 斷面軸沒有平行移送（偏差 #{worst}），矩形型材會沿路扭轉" if worst > 1e-9
    rF = tb.apply(es, base.merge(shape: :rect, size_a: rw, size_b: rh), true)
    if rF[:ok]
      nf, oe, v = check(rF[:group], 'F 3D 螺旋 矩管', probs)
      check_vol('F', v, ar, ln, probs)
      log "  F 段 #{rF[:segs]}／斜接 #{rF[:miters]}／降級 #{rF[:downgraded]}"
      probs << 'F 螺旋矩管需保留 15 處斜接、66 個面' unless rF[:miters] == 15 && nf == 66
    else
      probs << "F 失敗：#{rF[:msg]}"
    end
    model.start_operation('cF', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    # ---------- G. 網狀：三條以上交會 ----------
    model.start_operation('G', true)
    ents = model.active_entities
    ents.to_a.each { |x| x.erase! if x.valid? }
    ctr = Geom::Point3d.new(0, 0, 0)
    gs = [[600, 0, 0], [-600, 0, 0], [0, 600, 0], [0, -600, 0], [0, 0, 600]].map { |x, y, z|
      ents.add_line(ctr, Geom::Point3d.new(mm(x), mm(y), mm(z))) }.compact
    model.commit_operation
    ln = total_len(gs)
    rG = tb.apply(gs, base.merge(shape: :circle), true)
    if rG[:ok]
      nf, oe, v = check(rG[:group], 'G 網狀節點 圓管', probs)
      log "  G 段 #{rG[:segs]}／斜接 #{rG[:miters]}／節點 #{rG[:joints]}"
      probs << "G 應有 1 個節點，實際 #{rG[:joints]}" unless rG[:joints] == 1
      # ★ 共線對穿的兩對（±X、±Y）應該接成直通管，只有 +Z 是支管
      probs << "G 應有 2 對直通配對（±X、±Y），實際 #{rG[:miters]}" unless rG[:miters] == 2
      pull = [dia / 2.0, 600.0 * 0.4].min
      # 直通的兩根不退縮（各 1200），支管退縮一次
      tubelen = 1200.0 + 1200.0 + (600.0 - pull)
      nr = dia / 2.0 * 1.15
      sph = 4.0 / 3.0 * Math::PI * nr**3
      lo = ac * tubelen + sph * 0.90
      hi = ac * tubelen + sph
      log format('  G 體積 %.1f（管身 %.1f + 節點球 %.1f ⇒ 應介於 %.1f 與 %.1f）',
                 v, ac * tubelen, sph, lo, hi)
      probs << "G 體積 #{v.round(1)} 不在區間 #{lo.round(1)}…#{hi.round(1)}" if v < lo || v > hi
      probs << "G 面數 #{nf} ≠ 214（2 直通管各 #{2 * nseg + 2} + 支管 #{nseg + 2} + 球 128）" \
        unless nf == 2 * (2 * nseg + 2) + (nseg + 2) + 128
    else
      probs << "G 失敗：#{rG[:msg]}"
    end
    model.start_operation('cG', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    # ---------- M. ★ 方管的節點（方塊接頭）+ 直通配對 ----------
    model.start_operation('M', true)
    ents = model.active_entities
    ents.to_a.each { |x| x.erase! if x.valid? }
    o0 = Geom::Point3d.new(0, 0, 0)
    ms = [[600, 0, 0], [-600, 0, 0], [0, 600, 0], [0, -600, 0], [0, 0, 600]].map { |x, y, z|
      ents.add_line(o0, Geom::Point3d.new(mm(x), mm(y), mm(z))) }.compact
    model.commit_operation
    rM = tb.apply(ms, base.merge(shape: :square, size_a: sq), true)
    if rM[:ok]
      nf, oe, v = check(rM[:group], 'M 方管五向節點', probs)
      log "  M 段 #{rM[:segs]}／直通 #{rM[:miters]}／節點 #{rM[:joints]}"
      probs << "M 應有 2 對直通配對，實際 #{rM[:miters]}" unless rM[:miters] == 2
      probs << "M 應有 1 個節點，實際 #{rM[:joints]}" unless rM[:joints] == 1
      # 方塊節點是精確的長方體 ⇒ 體積可以算死（不同殼體只是相加）
      prad = Math.hypot(sq / 2.0, sq / 2.0)
      pull = [prad, 600.0 * 0.4].min
      tubelen = 1200.0 + 1200.0 + (600.0 - pull)
      boxv = (2 * prad * 1.15)**3
      expM = as * tubelen + boxv
      log format('  M 體積 %.1f／理論 管身 %.1f + 方塊 %.1f = %.1f（差 %.4f%%）',
                 v, as * tubelen, boxv, expM, (v - expM) / expM * 100)
      probs << "M 體積 #{v.round(1)} 與理論 #{expM.round(1)} 差 #{((v - expM) / expM * 100).round(3)}%" \
        if (v - expM).abs > expM * 0.0005
      probs << "M 面數 #{nf} ≠ 32（2 直通管各 10 + 支管 6 + 方塊 6）" unless nf == 32
    else
      probs << "M 失敗：#{rM[:msg]}"
    end
    model.start_operation('cM', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    # ---------- N. ★ 矩管的 T 接：幹管必須是連續的一根 ----------
    model.start_operation('N', true)
    ents = model.active_entities
    ents.to_a.each { |x| x.erase! if x.valid? }
    ns = [ents.add_line(Geom::Point3d.new(mm(-600), 0, 0), o0),
          ents.add_line(o0, Geom::Point3d.new(mm(600), 0, 0)),
          ents.add_line(o0, Geom::Point3d.new(0, mm(600), 0))].compact
    model.commit_operation
    rN = tb.apply(ns, base.merge(shape: :rect, size_a: rw, size_b: rh), true)
    if rN[:ok]
      nf, oe, v = check(rN[:group], 'N 矩管 T 接', probs)
      log "  N 段 #{rN[:segs]}／直通 #{rN[:miters]}／節點 #{rN[:joints]}"
      probs << "N 幹管沒有直通（配對 #{rN[:miters]}，應 1）" unless rN[:miters] == 1
      prad = Math.hypot(rw / 2.0, rh / 2.0)
      pull = [prad, 600.0 * 0.4].min
      tubelen = 1200.0 + (600.0 - pull)
      boxv = (2 * prad * 1.15)**3
      expN = ar * tubelen + boxv
      log format('  N 體積 %.1f／理論 管身 %.1f + 方塊 %.1f = %.1f（差 %.4f%%）',
                 v, ar * tubelen, boxv, expN, (v - expN) / expN * 100)
      probs << "N 體積 #{v.round(1)} 與理論 #{expN.round(1)} 差 #{((v - expN) / expN * 100).round(3)}%" \
        if (v - expN).abs > expN * 0.0005
      # 幹管連續 ⇒ 中間沒有封口：幹管 2×4 側面 + 2 端封口 = 10；支管 4 + 2 = 6；方塊 6
      probs << "N 面數 #{nf} ≠ 22（幹管中間多蓋了封口＝直通沒生效）" unless nf == 22
    else
      probs << "N 失敗：#{rN[:msg]}"
    end
    model.start_operation('cN', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    # ---------- O. ★ 骨架用法：不加接頭，桿件直接相交 ----------
    # 帷幕／格柵骨架通常不要節點方塊，要桿件直接撞在一起。
    # 這條路徑沒有配對、沒有退縮，最容易踩到「共線兩根的封口重疊」。
    model.start_operation('O', true)
    ents = model.active_entities
    ents.to_a.each { |x| x.erase! if x.valid? }
    os2 = [ents.add_line(Geom::Point3d.new(mm(-600), 0, 0), o0),
           ents.add_line(o0, Geom::Point3d.new(mm(600), 0, 0)),
           ents.add_line(o0, Geom::Point3d.new(0, mm(600), 0))].compact
    model.commit_operation
    rO = tb.apply(os2, base.merge(shape: :rect, size_a: rw, size_b: rh,
                                  joint: :none, align: :upright), true)
    if rO[:ok]
      nf, oe, v = check(rO[:group], 'O 骨架 不加接頭 矩管', probs)
      log "  O 段 #{rO[:segs]}／直通 #{rO[:miters]}／節點 #{rO[:joints]}"
      probs << "O 不加接頭不該有節點，實際 #{rO[:joints]}" unless rO[:joints].zero?
      # 沒有退縮 ⇒ 體積 = 斷面積 × 全長（精確）。幹管兩段共線要焊成一根。
      check_vol('O', v, ar, 1800.0, probs)
      probs << "O 面數 #{nf} ≠ 16（幹管 4×2+2 封口、支管 4+2；幹管中間不該有封口）" unless nf == 16
    else
      probs << "O 失敗：#{rO[:msg]}"
    end
    model.start_operation('cO', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    # ---------- H. 鎖垂直：斷面的高必須一直朝上 ----------
    model.start_operation('H', true)
    es = lines(model, [[0, 0, 0], [1000, 300, 200], [1800, 1200, 500]])
    model.commit_operation
    sg = tb.collect_segments(es)
    oh = tb.sanitize(base.merge(shape: :rect, size_a: rw, size_b: rh, align: :upright))
    ah = tb.analyse(sg, oh)
    worstz = 0.0
    ah[:frames].each_with_index do |(_u, v), i|
      # v 是斷面的「高」軸；它應該落在「路徑方向與世界 Z」張成的平面上，且朝上
      d = ah[:dirs][i]
      want = tb.unit(tb.vsub(Geom::Vector3d.new(0, 0, 1),
                             tb.vscale(d, Geom::Vector3d.new(0, 0, 1) % d)))
      dev = (v - want).length.to_f
      worstz = dev if dev > worstz
    end
    log format('  H 鎖垂直：斷面高軸與「Z 投影」最大偏差 %.3e（必須 ≈ 0）', worstz)
    probs << "H 鎖垂直沒生效（偏差 #{worstz}）" if worstz > 1e-9
    rH = tb.apply(es, base.merge(shape: :rect, size_a: rw, size_b: rh, align: :upright), true)
    probs << "H 失敗：#{rH[:msg]}" unless rH[:ok]
    check(rH[:group], 'H 鎖垂直 矩管', probs) if rH[:ok]
    model.start_operation('cH', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    # ---------- I. 不封口：面數少掉兩片，而且是開放的 ----------
    model.start_operation('I', true); es = lines(model, [[0, 0, 0], [1000, 0, 0]]); model.commit_operation
    rI = tb.apply(es, base.merge(shape: :circle, cap: :open), true)
    if rI[:ok]
      nf = rI[:group].entities.grep(Sketchup::Face).length
      oe = rI[:group].entities.grep(Sketchup::Edge).count { |e| e.faces.length == 1 }
      log "  I 不封口：面 #{nf}（應 #{nseg}）／單面邊 #{oe}（應 #{2 * nseg}）"
      probs << "I 不封口面數 #{nf} ≠ #{nseg}" unless nf == nseg
      probs << "I 不封口應該是開放的（單面邊 #{oe}）" unless oe == 2 * nseg
    else
      probs << "I 失敗：#{rI[:msg]}"
    end
    model.start_operation('cI', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    # ---------- J. 急轉折：斜接會翻面 → 必須自動降級，不能做出負體積 ----------
    model.start_operation('J', true)
    es = lines(model, [[0, 0, 0], [400, 0, 0], [380, 30, 0]])   # 折回來，夾角很小
    model.commit_operation
    rJ = tb.apply(es, base.merge(shape: :circle), true)
    if rJ[:ok]
      nf, oe, v = check(rJ[:group], 'J 急轉折', probs)
      log "  J 斜接 #{rJ[:miters]}／降級 #{rJ[:downgraded]}／提醒 #{rJ[:notes].inspect}"
      probs << 'J 急轉折應該要降級成平切' if rJ[:downgraded].zero?
      probs << 'J 降級了卻沒有提醒使用者' if rJ[:downgraded] > 0 && rJ[:notes].empty?
      expected_location = [[400.0, 0.0, 0.0]]
      stamped = rJ[:group].get_attribute('StudioX4', 'downgraded_positions_mm', '[]')
      unless rJ[:downgraded_positions_mm] == expected_location && JSON.parse(stamped) == expected_location
        probs << 'J 平切座標或群組戳印與中心線接點不符'
      end
      probs << "J 體積 #{v.round(1)} 不合理（管子翻過去了）" if v <= 0
    else
      probs << "J 失敗：#{rJ[:msg]}"
    end
    model.start_operation('cJ', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    # ---------- K. 封閉迴圈（矩形框）：全部斜接、沒有端封口 ----------
    model.start_operation('K', true)
    es = lines(model, [[0, 0, 0], [1200, 0, 0], [1200, 800, 0], [0, 800, 0]], true)
    model.commit_operation
    ln = total_len(es)
    rK = tb.apply(es, base.merge(shape: :rect, size_a: rw, size_b: rh, align: :upright), true)
    if rK[:ok]
      nf, oe, v = check(rK[:group], 'K 封閉矩形框 矩管', probs)
      check_vol('K', v, ar, ln, probs)
      probs << "K 應有 4 個斜接，實際 #{rK[:miters]}" unless rK[:miters] == 4
      probs << "K 封閉迴圈不該有端封口（面 #{nf}，應 #{4 * 4}）" unless nf == 16
    else
      probs << "K 失敗：#{rK[:msg]}"
    end
    model.start_operation('cK', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    # ---------- L. 戳印 + 命名 + 共用層 ----------
    model.start_operation('L', true); es = lines(model, [[0, 0, 0], [500, 0, 0]]); model.commit_operation
    rL = tb.apply(es, base.merge(shape: :rect, size_a: rw, size_b: rh, rot: 30.0), true)
    if rL[:ok]
      g = rL[:group]
      got = {}
      %w[tool version author url copyright build shape size_a_mm size_b_mm rot_deg segs align joint cap]
        .each { |k| got[k] = g.get_attribute('StudioX4', k) }
      log "L 戳印：#{got.inspect}"
      log "L 群組名：#{g.name}"
      probs << "L 戳印 tool 錯：#{got['tool'].inspect}" unless got['tool'] == 'X4線轉管系統'
      probs << "L 戳印 url 錯" unless got['url'] == 'https://www.studiox4.com'
      probs << 'L 戳印缺 build' unless got['build'].to_s =~ /\A[0-9a-f]{16}\z/
      probs << "L 戳印 rot_deg 錯：#{got['rot_deg'].inspect}" unless (got['rot_deg'].to_f - 30).abs < 0.01
      probs << "L 群組名沒有 X4 字首：#{g.name}" unless g.name.start_with?('X4 ')
      probs << 'L 模型層戳印錯' unless model.get_attribute('StudioX4', 'tool') == 'X4線轉管系統'
      probs << 'StudioX4.menu 不存在' unless StudioX4.respond_to?(:menu)
      probs << '沒有註冊到共用的關於選單' \
        unless StudioX4.tools.any? { |n, _| n == 'X4線轉管系統' }
    else
      probs << "L 失敗：#{rL[:msg]}"
    end
    model.start_operation('cL', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    { ok: probs.empty?, version: tb::VERSION, cases: 15, problems: probs, log: @log }
  rescue StandardError => e
    model.abort_operation if tb
    { ok: false, problems: ["#{e.class}: #{e.message}"], backtrace: e.backtrace.first(5), log: @log }
  ensure
    tb.dbg = prior_debug if tb
    @log = nil
  end
end
