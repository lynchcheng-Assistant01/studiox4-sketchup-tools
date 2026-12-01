# X4 SF01 — StudioX4 立體圓角倒角 第一輪
#
# 判準（全部是算得出來的量）：
#   ① 結果必須是**封閉實體**：每條邊剛好 2 個面、group.volume > 0
#   ② 體積 = Steiner 公式（凸多面體 ⊕ 半徑 R 的球）：
#        方盒 a×b×c、內縮體 (a−2R)(b−2R)(c−2R)
#        V = Πbi + R·2(b1b2+b2b3+b3b1) + πR²(b1+b2+b3) + (4/3)πR³
#   ③ 面數 = 6 平面 + 12·N 圓柱 + 8·N² 球面
#   ④ **R = 邊長一半 → 必須是一顆球**：所有頂點離中心都是 R，體積 = 4/3πR³
#      這是最狠的一條，抱枕推到極限就是球，錯一點點就露餡
module X4SF01
  def self.log(message)
    @lines << message
  end

  def self.mm(v); v.to_f.mm; end
  def self.tm(v); (v.to_f / 1.mm); end
  def self.vol_mm3(g); g.volume / (1.mm * 1.mm * 1.mm); end

  # Steiner：方盒各邊全倒圓角後的體積
  def self.steiner_box(a, b, c, r)
    b1 = a - 2 * r; b2 = b - 2 * r; b3 = c - 2 * r
    b1 * b2 * b3 +
      r * 2 * (b1 * b2 + b2 * b3 + b3 * b1) +
      Math::PI * r * r * (b1 + b2 + b3) +
      4.0 / 3.0 * Math::PI * r**3
  end

  def self.box(model, a, b, c)
    ents = model.active_entities
    ents.to_a.each { |e| e.erase! if e.valid? }
    p = [[0, 0], [a, 0], [a, b], [0, b]].map { |x, y| Geom::Point3d.new(mm(x), mm(y), 0) }
    f = ents.add_face(p)
    f.reverse! if f.normal.z > 0
    f.pushpull(mm(c))
    ents.grep(Sketchup::Face).select(&:valid?)
  end

  # 三角柱：頂點一樣是 3 條邊，但夾角不是 90° —— 驗一般性
  def self.prism(model, w, d, h)
    ents = model.active_entities
    ents.to_a.each { |e| e.erase! if e.valid? }
    p = [[0, 0], [w, 0], [w / 2.0, d]].map { |x, y| Geom::Point3d.new(mm(x), mm(y), 0) }
    f = ents.add_face(p)
    f.reverse! if f.normal.z > 0
    f.pushpull(mm(h))
    ents.grep(Sketchup::Face).select(&:valid?)
  end

  def self.check_solid(g, tag, probs)
    open_e = g.entities.grep(Sketchup::Edge).count { |e| e.faces.length != 2 }
    nf = g.entities.grep(Sketchup::Face).length
    v = begin
      vol_mm3(g)
    rescue
      -1.0
    end
    log format('  %s：面 %d／破邊 %d／體積 %.0f mm³', tag, nf, open_e, v)
    probs << "#{tag} 有 #{open_e} 條破邊，不是封閉實體" unless open_e.zero?
    probs << "#{tag} 體積 #{v.round(0)} ≤ 0，不是有效實體" unless v > 0
    [nf, open_e, v]
  end

  # 凸實體的硬不變量：圓角只削材料，結果的每個頂點都不能跑到原本任何一個面的外側。
  # 近似路徑（邊界環填補）最可能犯的錯就是補丁鼓出去，這條直接抓。
  def self.inside_orig(g, planes, tag, probs, tol_mm = 0.05)
    worst = 0.0
    g.entities.grep(Sketchup::Face).each do |f|
      f.vertices.each do |vt|
        q = vt.position
        planes.each do |pt, n|
          d = (q - pt) % n
          worst = d if d > worst
        end
      end
    end
    log format('  %s 最遠戳出原輪廓 %.4f mm（必須 ≈ 0）', tag, tm(worst))
    probs << "#{tag} 補丁鼓出原輪廓 #{tm(worst).round(3)} mm（圓角不該長出材料）" \
      if tm(worst) > tol_mm
    tm(worst)
  end

  def self.run(model)
    unless model == Sketchup.active_model && model.path.empty? &&
           Array(model.active_path).empty? && model.entities.length.zero?
      raise ArgumentError, '請在未儲存、空白的 SketchUp 測試模型內執行'
    end
    sl = StudioX4::Fillet::Solid
    @lines = []
    previous = StudioX4::Fillet.instance_variable_get(:@dbg)
    began = true
    StudioX4::Fillet.dbg = ->(message) { log("   #{message}") }
    probs = []
    log "版本 #{StudioX4::Fillet::VERSION}"

    # ---------- A. 立方體 1000，12 邊全倒，R=100，8 段 ----------
    model.start_operation('A', true); fs = box(model, 1000.0, 1000.0, 1000.0); model.commit_operation
    es = fs.flat_map { |f| f.edges }.uniq
    log "A 立方體：面 #{fs.length}／邊 #{es.length}（應 6／12）"
    probs << "A 盒子面 #{fs.length} 邊 #{es.length} 不對" unless fs.length == 6 && es.length == 12
    rA = sl.apply(fs, es, { kind: :fillet, size: 100, segs: 8 }, true)
    unless rA[:ok]
      log "!! A 失敗：#{rA[:msg]}"
      probs << "A 立方體圓角失敗：#{rA[:msg]}"
      return { ok: false, problems: probs, log: @lines }
    end
    nf, oe, v = check_solid(rA[:group], 'A 立方體 R100 N8', probs)
    expv = steiner_box(1000.0, 1000.0, 1000.0, 100.0)
    expnf = 6 + 12 * 8 + 8 * 8 * 8
    log format('  A 體積理論 %.0f（差 %.3f%%）／面數理論 %d', expv, (v - expv) / expv * 100, expnf)
    probs << "A 面數 #{nf} ≠ 理論 #{expnf}" unless nf == expnf
    probs << "A 體積 #{v.round(0)} 與理論 #{expv.round(0)} 差 #{((v - expv) / expv * 100).round(2)}%（>1%）" \
      if (v - expv).abs > expv * 0.01
    probs << "A 邊 #{rA[:edges]} 角 #{rA[:corners]} 應為 12／8" unless rA[:edges] == 12 && rA[:corners] == 8
    model.start_operation('cA', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    # ---------- B. 非立方的方盒 1200×800×600，R=80 ----------
    model.start_operation('B', true); fs = box(model, 1200.0, 800.0, 600.0); model.commit_operation
    rB = sl.apply(fs, fs.flat_map { |f| f.edges }.uniq, { kind: :fillet, size: 80, segs: 12 }, true)
    if rB[:ok]
      nf, oe, v = check_solid(rB[:group], 'B 方盒 R80 N12', probs)
      expv = steiner_box(1200.0, 800.0, 600.0, 80.0)
      log format('  B 體積理論 %.0f（差 %.3f%%）', expv, (v - expv) / expv * 100)
      probs << "B 體積差 #{((v - expv) / expv * 100).round(2)}%（>1%）" if (v - expv).abs > expv * 0.01
      probs << "B 面數 #{nf} ≠ #{6 + 12 * 12 + 8 * 144}" unless nf == 6 + 12 * 12 + 8 * 144
    else
      probs << "B 失敗：#{rB[:msg]}"
    end
    model.start_operation('cB', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    # ---------- C. ★ R = 邊長一半 → 必須是球 ----------
    model.start_operation('C', true); fs = box(model, 1000.0, 1000.0, 1000.0); model.commit_operation
    rC = sl.apply(fs, fs.flat_map { |f| f.edges }.uniq, { kind: :fillet, size: 500, segs: 16 }, true)
    if rC[:ok]
      g = rC[:group]
      nf, oe, v = check_solid(g, 'C 球 R500 N16', probs)
      # ⚠ 別假設球心在哪。我的 box() 是「翻面再 pushpull」，盒子其實往 −Z 長，
      #   球心是 (500,500,−500)；用寫死的 (500,500,500) 量就得到 min500/max1500，
      #   數字剛好差 1000，很容易誤判成幾何錯誤。用實際外框中心才對。
      bbx = g.bounds
      cen = bbx.center
      log format('  C 外框 %.1f×%.1f×%.1f（應 1000 立方）',
                 tm(bbx.width), tm(bbx.height), tm(bbx.depth))
      probs << 'C 外框不是 1000 立方' unless [bbx.width, bbx.height, bbx.depth].all? { |q| (tm(q) - 1000).abs < 1.0 }
      # ⚠ 群組裡的頂點是**群組本地座標**，要乘 transformation 才是世界座標。
      #   忘了轉換就會量到亂七八糟的距離（第一次跑就是這樣）。
      tr = g.transformation
      ds = g.entities.grep(Sketchup::Face).flat_map { |f| f.vertices }.uniq
            .map { |vx| tm(vx.position.transform(tr).distance(cen)) }
      log format('  C 所有頂點到中心：min %.3f max %.3f（應全部 = 500）', ds.min, ds.max)
      probs << "C 頂點到中心 #{ds.min.round(3)}～#{ds.max.round(3)}，不是球" \
        if (ds.min - 500).abs > 0.05 || (ds.max - 500).abs > 0.05
      expv = 4.0 / 3.0 * Math::PI * 500**3
      log format('  C 體積理論（真球）%.0f，差 %.2f%%', expv, (v - expv) / expv * 100)
      # 16 段的多面體球比真球小一點，容差放 2%
      probs << "C 體積 #{v.round(0)} 與真球 #{expv.round(0)} 差 #{((v - expv) / expv * 100).round(2)}%" \
        if (v - expv).abs > expv * 0.02
      probs << "C 面數 #{nf} ≠ 8×16²=#{8 * 256}（平面與圓柱應該都消失）" unless nf == 8 * 256

    else
      probs << "C 失敗：#{rC[:msg]}"
    end
    model.start_operation('cC', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    # ---------- D. 倒角（chamfer）：面數必須是 6+12+8=26 ----------
    model.start_operation('D', true); fs = box(model, 1000.0, 1000.0, 1000.0); model.commit_operation
    rD = sl.apply(fs, fs.flat_map { |f| f.edges }.uniq, { kind: :chamfer, size: 100, segs: 8 }, true)
    if rD[:ok]
      nf, oe, v = check_solid(rD[:group], 'D 倒角 D100', probs)
      probs << "D 面數 #{nf} ≠ 26（6 平面 + 12 斜面 + 8 角面）" unless nf == 26
      dsm = rD[:group].entities.grep(Sketchup::Edge).count { |e| e.soft? || e.smooth? }
      log "  D 倒角的平滑邊 #{dsm} 條（應 0 —— 倒角每一道都是折線，不能抹平）"
      probs << "D 倒角不該有平滑邊，卻有 #{dsm} 條" unless dsm.zero?
      probs << "D 倒角體積 #{v.round(0)} 應小於立方體 1e9" unless v < 1.0e9
    else
      probs << "D 失敗：#{rD[:msg]}"
    end
    model.start_operation('cD', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    # ---------- E. 三角柱（夾角非 90°）—— 一般性 ----------
    model.start_operation('E', true); fs = prism(model, 1000.0, 800.0, 600.0); model.commit_operation
    es = fs.flat_map { |f| f.edges }.uniq
    log "E 三角柱：面 #{fs.length}／邊 #{es.length}（應 5／9）"
    rE = sl.apply(fs, es, { kind: :fillet, size: 50, segs: 10 }, true)
    if rE[:ok]
      nf, oe, v = check_solid(rE[:group], 'E 三角柱 R50 N10', probs)
      probs << "E 邊 #{rE[:edges]} 角 #{rE[:corners]} 應為 9／6" unless rE[:edges] == 9 && rE[:corners] == 6
      probs << "E 面數 #{nf} ≠ #{5 + 9 * 10 + 6 * 100}" unless nf == 5 + 9 * 10 + 6 * 100
    else
      probs << "E 失敗：#{rE[:msg]}"
    end
    model.start_operation('cE', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    # 只倒「上緣一圈」時的體積，算到折線精確：
    #   端面剖面 x_k = R(1−sinθ)、h_k = R cosθ（θ 等角分割，與程式的 slerp 同一分法）。
    #   每個高度的截面 = 原斷面往內縮 x → 面積是 x 的二次式，逐段用
    #   ∫₀¹(A₀+t(A₁−A₀))dt = (A₀+√(A₀A₁)+A₁)/3 積分。
    prof_vol = lambda { |height, rad, segs, area|
      pts = (0..segs).map { |k| th = k * Math::PI / 2 / segs
                                [rad * (1 - Math.sin(th)), rad * Math.cos(th)] }
      s = area.call(0.0) * (height - rad)
      segs.times do |k|
        x0, h0 = pts[k]; x1, h1 = pts[k + 1]
        a0 = area.call(x0); a1 = area.call(x1)
        s += (h0 - h1) * (a0 + Math.sqrt(a0 * a1) + a1) / 3.0
      end
      s
    }

    # ---------- F. 只選 4 條上緣（每個角只有 2 條被選中）----------
    model.start_operation('F', true); fs = box(model, 1000.0, 1000.0, 1000.0); model.commit_operation
    top = fs.max_by { |f| f.bounds.min.z }
    rF = sl.apply(fs, top.edges.to_a, { kind: :fillet, size: 100, segs: 8 }, true)
    if rF[:ok]
      nf, oe, v = check_solid(rF[:group], 'F 只倒上緣 4 條 R100', probs)
      probs << "F 邊 #{rF[:edges]} 角 #{rF[:corners]} 應為 4／4" unless rF[:edges] == 4 && rF[:corners] == 4
      hard = rF[:group].entities.grep(Sketchup::Edge).count { |e| !e.soft? }
      soft = rF[:group].entities.grep(Sketchup::Edge).count { |e| e.soft? && e.smooth? }
      log "  F 硬邊 #{hard} 條／平滑邊 #{soft} 條（沒選的垂直邊必須保持銳利）"
      probs << 'F 垂直邊被抹平了（硬邊 0）' if hard.zero?
      probs << 'F 圓角沒有平滑' if soft.zero?
      # ★ 決定性判準（舊版穿模時就是敗在這兩條，而封閉性檢查照樣放行）
      #   面數：6 個平面 + 4 條邊 × 8 段 = 38。多出來的就是多餘的補丁。
      #   體積：接縫是 45° 平分面 ⇒ 每個高度的截面都是正方形，可以逐段積分算死。
      probs << "F 面數 #{nf} ≠ 38（6 平面 + 4 邊 × 8 段；多出來 = 多補了不該有的補丁）" \
        unless nf == 38
      expF = prof_vol.call(1000.0, 100.0, 8, lambda { |x| (1000.0 - 2 * x)**2 })
      log format('  F 體積 %.0f／理論 %.0f（差 %.4f%%）', v, expF, (v - expF) / expF * 100)
      probs << "F 體積 #{v.round(0)} 與理論 #{expF.round(0)} 差 #{((v - expF) / expF * 100).round(3)}%（接縫算錯）" \
        if (v - expF).abs > expF * 0.0005
    else
      probs << "F 只選上緣 4 條失敗：#{rF[:msg]}"
    end
    model.start_operation('cF', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    # ---------- F1b. 只選 1 條邊（每個端點只有 1 條被選中）----------
    model.start_operation('F1b', true); fs = box(model, 1000.0, 1000.0, 1000.0); model.commit_operation
    one = fs.max_by { |f| f.bounds.min.z }.edges.first
    rF1 = sl.apply(fs, [one], { kind: :fillet, size: 120, segs: 10 }, true)
    if rF1[:ok]
      nf, oe, v = check_solid(rF1[:group], 'F1b 只倒 1 條邊 R120', probs)
      probs << "F1b 邊 #{rF1[:edges]} 角 #{rF1[:corners]} 應為 1／2" unless rF1[:edges] == 1 && rF1[:corners] == 2
      # 只倒一條邊 → 體積 = 立方體 − (R²−πR²/4)×(邊長−2R) − 兩端各半個…
      # 端面是平的，兩端的補丁落在端面平面上，所以扣的就是「整條邊長」的圓角料
      expv = 1.0e9 - (120.0**2 - Math::PI * 120.0**2 / 4) * 1000.0
      log format('  F1b 體積 %.0f／理論 %.0f（差 %.3f%%）', v, expv, (v - expv) / expv * 100)
      probs << "F1b 體積 #{v.round(0)} 與理論 #{expv.round(0)} 差 #{((v - expv) / expv * 100).round(2)}%" \
        if (v - expv).abs > expv * 0.005
    else
      probs << "F1b 只選 1 條邊失敗：#{rF1[:msg]}"
    end
    model.start_operation('cF1b', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    # ---------- J. 圓柱頂緣一圈（Lynch 2026-08-08 回報的實例）----------
    # 24 邊柱的頂緣，每個頂點都只有 2 條邊被選中 —— 舊版在這裡一圈全是穿模薄片。
    nseg = 24
    model.start_operation('J', true)
    ents = model.active_entities
    ents.to_a.each { |x| x.erase! if x.valid? }
    ce = ents.add_circle(ORIGIN, Geom::Vector3d.new(0, 0, 1), mm(500), nseg)
    cf = ents.add_face(ce)          # add_circle 只給邊，面要自己補
    cf.reverse! if cf.normal.z < 0
    cf.pushpull(mm(1000))
    cyl = ents.grep(Sketchup::Face).select(&:valid?)
    model.commit_operation
    rim = cyl.max_by { |f| f.bounds.min.z }
    log "J 圓柱：面 #{cyl.length}（應 #{nseg + 2}）／頂面邊 #{rim.edges.length}（應 #{nseg}）"
    rJ = sl.apply(cyl, rim.edges.to_a, { kind: :fillet, size: 50, segs: 6 }, true)
    if rJ[:ok]
      nf, oe, v = check_solid(rJ[:group], "J 圓柱頂緣 R50 N6（#{nseg} 邊）", probs)
      probs << "J 面數 #{nf} ≠ #{2 + nseg + nseg * 6}（頂+底+#{nseg} 側面+#{nseg}×6 圓角條）" \
        unless nf == 2 + nseg + nseg * 6
      r0 = 500.0 * Math.cos(Math::PI / nseg)                  # 內切半徑
      cc = nseg * Math.tan(Math::PI / nseg)                   # 正 n 邊形面積 = c·r²
      expJ = prof_vol.call(1000.0, 50.0, 6, lambda { |x| cc * (r0 - x)**2 })
      log format('  J 體積 %.0f／理論 %.0f（差 %.4f%%）', v, expJ, (v - expJ) / expJ * 100)
      probs << "J 體積 #{v.round(0)} 與理論 #{expJ.round(0)} 差 #{((v - expJ) / expJ * 100).round(3)}%" \
        if (v - expJ).abs > expJ * 0.0005
      probs << "J 邊 #{rJ[:edges]} 角 #{rJ[:corners]} 應為 #{nseg}／#{nseg}" \
        unless rJ[:edges] == nseg && rJ[:corners] == nseg
    else
      probs << "J 圓柱頂緣失敗：#{rJ[:msg]}"
    end
    model.start_operation('cJ', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    # ---------- F1c. 四角錐頂點（4 個面）→ v2 改成用邊界環填補做出來 ----------
    model.start_operation('F1c', true)
    ents = model.active_entities
    ents.to_a.each { |x| x.erase! if x.valid? }
    bp = [[0, 0], [800, 0], [800, 800], [0, 800]].map { |x, y| Geom::Point3d.new(mm(x), mm(y), 0) }
    bf = ents.add_face(bp)
    apexp = Geom::Point3d.new(mm(400), mm(400), mm(700))
    4.times { |i| ents.add_face([bp[i], bp[(i + 1) % 4], apexp]) }
    pfs = ents.grep(Sketchup::Face).select(&:valid?)
    model.commit_operation
    log "F1c 四角錐：面 #{pfs.length}（應 5）"
    pplanes = pfs.map { |f| [f.vertices.first.position, f.normal] }
    pplanes = pplanes.map { |pt, n|
      inward = pfs.flat_map { |f| f.vertices.map(&:position) }
                  .any? { |q| ((q - pt) % n) > mm(0.5) }
      [pt, inward ? Geom::Vector3d.new(-n.x, -n.y, -n.z) : n] }
    rP = sl.apply(pfs, pfs.flat_map { |f| f.edges }.uniq, { kind: :fillet, size: 40, segs: 8 }, true)
    if rP[:ok]
      inside_orig(rP[:group], pplanes, 'F1c', probs)
      nf, oe, v = check_solid(rP[:group], 'F1c 四角錐全倒 R40 N8（頂點接 4 個面）', probs)
      log "  F1c 近似頂點 #{rP[:approx]}（應 1 —— 只有錐頂沒有精確滾球解）"
      probs << "F1c 近似頂點應為 1，實際 #{rP[:approx]}" unless rP[:approx] == 1
      # ★ 判準：Steiner 公式。全倒圓角的凸多面體 = (內平行體 K) ⊕ 半徑 R 的球，
      #   V = V(K) + R·A(K) + (R²/2)·Σℓθ + (4/3)πR³   （θ = 外二面角）
      #   四角錐的 K 仍是相似的四角錐，可以直接解出來。
      #   這條驗的是「近似的錐頂補丁到底對不對」，不是「有沒有破邊」。
      w0 = 400.0; h0 = 700.0; rr = 40.0
      ll = Math.hypot(h0, w0)
      zk = h0 - rr * ll / w0                 # K 的頂點高度
      wk = w0 - rr * (w0 + ll) / h0          # K 的底半寬
      sk = 2 * wk; hk = zk - rr
      vk = sk * sk * hk / 3.0
      ak = sk * sk + 4 * (sk / 2.0) * Math.hypot(hk, wk)
      thb = Math.acos(-w0 / ll)              # 底邊外二面角
      thl = Math.acos(w0 * w0 / (ll * ll))   # 稜邊外二面角
      le  = Math.sqrt(2 * wk * wk + hk * hk)
      expP = vk + rr * ak + rr * rr / 2.0 * (4 * sk * thb + 4 * le * thl) +
             4.0 / 3.0 * Math::PI * rr**3
      log format('  F1c 體積 %.0f／Steiner 理論 %.0f（差 %.4f%%；立方體同 N=8 是 -0.059%%）',
                 v, expP, (v - expP) / expP * 100)
      probs << "F1c 體積 #{v.round(0)} 與 Steiner 理論 #{expP.round(0)} 差 #{((v - expP) / expP * 100).round(3)}%（錐頂補丁算錯）" \
        if (v - expP).abs > expP * 0.0015
      probs << 'F1c 有破邊' unless oe.zero?
    else
      probs << "F1c 四角錐（4 面頂點）失敗：#{rP[:msg]}"
    end
    model.start_operation('cF1c', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    # ---------- F2. L 形的**凹邊**（內角）→ v2 要做得出來，體積算得死 ----------
    model.start_operation('F2', true)
    ents = model.active_entities
    ents.to_a.each { |x| x.erase! if x.valid? }
    lp = [[0, 0], [1000, 0], [1000, 400], [400, 400], [400, 1000], [0, 1000]]
          .map { |x, y| Geom::Point3d.new(mm(x), mm(y), 0) }
    lf = ents.add_face(lp)
    lf.reverse! if lf.normal.z > 0
    lf.pushpull(mm(500))
    lfs = ents.grep(Sketchup::Face).select(&:valid?)
    model.commit_operation
    les = lfs.flat_map { |f| f.edges }.uniq
    log "F2 L 形：面 #{lfs.length}／邊 #{les.length}（應 8／18）"
    # 內角那條垂直邊：x=400 且 y=400
    inner = les.find { |e|
      [e.start.position, e.end.position].all? { |q|
        (tm(q.x) - 400).abs < 0.5 && (tm(q.y) - 400).abs < 0.5 } }
    probs << 'F2 找不到內角那條垂直邊' unless inner
    if inner
      rr2 = 50.0; n2 = 8
      rF2 = sl.apply(lfs, [inner], { kind: :fillet, size: rr2, segs: n2 }, true)
      if rF2[:ok]
        nf, oe, v = check_solid(rF2[:group], 'F2 L 形內角 R50 N8（凹邊）', probs)
        # 凹圓角是**補**材料：加的量 = 角落方形 − 內接折線扇形，乘高
        polyq = 0.5 * rr2 * rr2 * n2 * Math.sin(Math::PI / (2 * n2))
        expF2 = 640_000.0 * 500.0 + (rr2 * rr2 - polyq) * 500.0
        log format('  F2 體積 %.0f／理論 %.0f（差 %.4f%%）／原體積 %.0f（凹圓角要**變大**）',
                   v, expF2, (v - expF2) / expF2 * 100, 640_000.0 * 500.0)
        probs << "F2 體積 #{v.round(0)} 與理論 #{expF2.round(0)} 差 #{((v - expF2) / expF2 * 100).round(3)}%" \
          if (v - expF2).abs > expF2 * 0.0005
        probs << 'F2 凹圓角應該讓體積變大，卻變小了' if v <= 640_000.0 * 500.0
        probs << "F2 面數 #{nf} ≠ #{8 + n2}（原 8 面 + #{n2} 條圓角）" unless nf == 8 + n2
      else
        probs << "F2 凹邊失敗：#{rF2[:msg]}"
      end
    end
    model.start_operation('cF2', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    # ---------- F2b. 同一個頂點凹凸混合（L 形全倒）→ v2.1 走近似補面 ----------
    model.start_operation('F2b', true)
    ents = model.active_entities
    ents.to_a.each { |x| x.erase! if x.valid? }
    lf = ents.add_face(lp)
    lf.reverse! if lf.normal.z > 0
    lf.pushpull(mm(500))
    lfs = ents.grep(Sketchup::Face).select(&:valid?)
    model.commit_operation
    rF2b = sl.apply(lfs, lfs.flat_map { |f| f.edges }.uniq,
                    { kind: :fillet, size: 50, segs: 8 }, true)
    if rF2b[:ok]
      nf, oe, v = check_solid(rF2b[:group], 'F2b L 形全倒 R50 N8（凹凸混合的頂點）', probs)
      log "  F2b 近似頂點 #{rF2b[:approx]}（環面解上線後應為 0）"
      probs << "F2b 還有 #{rF2b[:approx]} 個頂點走近似補面（環面解應該全接手）" \
        unless rF2b[:approx].to_i.zero?
      bb = rF2b[:group].bounds
      probs << 'F2b 外框比原本大（補面跑出去了）' \
        if tm(bb.width) > 1000.5 || tm(bb.height) > 1000.5 || tm(bb.depth) > 500.5
      log format('  F2b 外框 %.1f×%.1f×%.1f（應 ≤ 1000×1000×500）',
                 tm(bb.width), tm(bb.height), tm(bb.depth))
    else
      probs << "F2b L 形全倒失敗：#{rF2b[:msg]}"
    end
    model.start_operation('cF2b', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    # ---------- M. 不規則四面體，只選一個頂點的 2 條邊 → 不對稱轉角 ----------
    # 兩條邊的二面角不同 ⇒ 角平分面接縫對不起來，沒有精確解。
    # v1.3 是直接拒絕；v2 改走通用路徑，這裡驗它「做得出來而且不鼓出去」。
    model.start_operation('M', true)
    ents = model.active_entities
    ents.to_a.each { |x| x.erase! if x.valid? }
    tv = [[0, 0, 0], [1000, 0, 0], [0, 900, 0], [200, 300, 800]]
         .map { |x, y, z| Geom::Point3d.new(mm(x), mm(y), mm(z)) }
    [[0, 1, 2], [0, 1, 3], [1, 2, 3], [2, 0, 3]].each { |i, j, k|
      ents.add_face([tv[i], tv[j], tv[k]]) }
    tfs = ents.grep(Sketchup::Face).select(&:valid?)
    model.commit_operation
    log "M 四面體：面 #{tfs.length}（應 4）"
    tplanes = tfs.map { |f| [f.vertices.first.position, f.normal] }.map { |pt, n|
      inward = tv.any? { |q| ((q - pt) % n) > mm(0.5) }
      [pt, inward ? Geom::Vector3d.new(-n.x, -n.y, -n.z) : n] }
    va = tfs.flat_map { |f| f.vertices }.uniq.find { |x| x.position.distance(tv[0]) < mm(0.5) }
    two = va ? va.edges.select { |e|
      [e.start.position, e.end.position].any? { |q| q.distance(tv[1]) < mm(0.5) ||
                                                   q.distance(tv[2]) < mm(0.5) } } : []
    log "M 頂點 A 上選 #{two.length} 條邊（應 2）"
    probs << "M 應選到 2 條邊，實際 #{two.length}" unless two.length == 2
    rM = sl.apply(tfs, two, { kind: :fillet, size: 60, segs: 8 }, true)
    if rM[:ok]
      nf, oe, v = check_solid(rM[:group], 'M 四面體不對稱轉角 R60 N8', probs)
      inside_orig(rM[:group], tplanes, 'M', probs)
      reversed = rM[:group].entities.grep(Sketchup::Edge).count do |edge|
        first, second = edge.faces
        second && edge.reversed_in?(first) == edge.reversed_in?(second)
      end
      probs << "M 有 #{reversed} 條邊的相鄰面方向不一致" if reversed.positive?
      vol0 = 120_000_000.0
      log format('  M 近似頂點 %d（應 ≥1）／體積 %.0f／原四面體 %.0f（削掉 %.3f%%）',
                 rM[:approx].to_i, v, vol0, (vol0 - v) / vol0 * 100)
      probs << 'M 應該有頂點走近似路徑' unless rM[:approx].to_i >= 1
      probs << "M 體積 #{v.round(0)} 應該小於原體積 #{vol0.round(0)}" if v >= vol0
      probs << "M 削掉太多（#{((vol0 - v) / vol0 * 100).round(2)}%），可能算錯" if v < vol0 * 0.97
    else
      probs << "M 不對稱轉角失敗：#{rM[:msg]}"
    end
    model.start_operation('cM', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    # ---------- N. 方盒挖凹槽（Lynch 2026-08-08 回報）→ 凹凸混合的頂點 ----------
    # 凹槽上緣的 4 個角：兩條上緣是**凸**、立向內角是**凹** ⇒ 同一頂點凹凸混合。
    # 這一類的正解是**環面**（圓角沿著被修過的平面輪廓走），目前用近似補面。
    # 判準：① 封閉 ② 體積隨分段數**收斂** ③ 補面不超過頂點 2R 的範圍
    bw = 1200.0; bd = 900.0; bh = 400.0; inm = 300.0; pd = 250.0; rr = 40.0
    make_tray = lambda {
      ents = model.active_entities
      ents.to_a.each { |x| x.erase! if x.valid? }
      op = [[0, 0], [bw, 0], [bw, bd], [0, bd]].map { |x, y| Geom::Point3d.new(mm(x), mm(y), 0) }
      of = ents.add_face(op)
      of.reverse! if of.normal.z < 0
      of.pushpull(mm(bh))
      top = ents.grep(Sketchup::Face).select(&:valid?).max_by { |f| f.bounds.min.z }
      ip = [[inm, inm], [bw - inm, inm], [bw - inm, bd - inm], [inm, bd - inm]]
           .map { |x, y| Geom::Point3d.new(mm(x), mm(y), mm(bh)) }
      inf = ents.add_face(ip)
      inf.pushpull(mm(-pd))
      ents.grep(Sketchup::Face).select(&:valid?) }

    vols = {}
    [8, 24].each do |ns|
      model.start_operation("N#{ns}", true)
      tfs = make_tray.call
      model.commit_operation
      if ns == 8
        log "N 凹槽盒：面 #{tfs.length}（應 11 = 底+4 外側+環形上緣 + 4 槽壁+槽底）"
        probs << "N 凹槽盒面數 #{tfs.length} ≠ 11" unless tfs.length == 11
      end
      rN = sl.apply(tfs, tfs.flat_map { |f| f.edges }.uniq,
                    { kind: :fillet, size: rr, segs: ns }, true)
      if rN[:ok]
        nf, oe, v = check_solid(rN[:group], "N 凹槽盒全倒 R#{rr.to_i} N#{ns}", probs)
        vols[ns] = v
        if ns == 8
          log "  N 近似頂點 #{rN[:approx]}（環面解上線後應為 0）"
          probs << "N 還有 #{rN[:approx]} 個頂點走近似補面（環面解應該全接手）" \
            unless rN[:approx].to_i.zero?
          # ★ 直接驗環面：凹槽上緣角落的每一點，到「環心圓」的距離都必須剛好 = R。
          #   環心圓 = 圓心 (inm+R, inm+R, bh-R)、半徑 2R、繞 Z 軸。
          ox = inm + rr; oy = inm + rr; oz = bh - rr
          worst = 0.0; cnt = 0
          rN[:group].entities.grep(Sketchup::Face).each { |f|
            f.vertices.each { |vt|
              q = vt.position; qx = tm(q.x); qy = tm(q.y); qz = tm(q.z)
              next unless qx > inm - rr - 1 && qx < ox + 0.5 &&
                          qy > inm - rr - 1 && qy < oy + 0.5 &&
                          qz > oz - 1 && qz < bh + 1
              rho = Math.hypot(qx - ox, qy - oy)
              dd  = (Math.hypot(rho - 2 * rr, qz - oz) - rr).abs
              worst = dd if dd > worst
              cnt += 1 } }
          log format('  N 環面驗證：角落 %d 點，到環心圓的距離與 R 的最大偏差 %.5f mm', cnt, worst)
          probs << "N 角落補面不在環面上（最大偏差 #{worst.round(4)} mm）" if worst > 0.01
          probs << "N 角落只抓到 #{cnt} 點，太少" if cnt < (8 + 1) * (8 + 1)
          # 補面不能亂跑：所有頂點都必須落在原本輪廓外擴 2R 的盒子內
          bb = rN[:group].bounds
          probs << 'N 結果的外框比原本大（補面跑出去了）' \
            if tm(bb.width) > bw + 0.5 || tm(bb.height) > bd + 0.5 || tm(bb.depth) > bh + 0.5
          log format('  N 外框 %.1f×%.1f×%.1f（應 ≤ %.0f×%.0f×%.0f）',
                     tm(bb.width), tm(bb.height), tm(bb.depth), bw, bd, bh)
        end
      else
        probs << "N 凹槽盒 N#{ns} 失敗：#{rN[:msg]}"
      end
      model.start_operation("cN#{ns}", true)
      model.entities.to_a.each { |x| x.erase! if x.valid? }
      model.commit_operation
    end
    if vols[8] && vols[24]
      d = (vols[24] - vols[8]).abs / vols[24] * 100
      log format('  N 收斂：N8 %.0f／N24 %.0f（差 %.4f%%）', vols[8], vols[24], d)
      probs << "N 體積不收斂：N8 與 N24 差 #{d.round(3)}%" if d > 0.05
    end

    # ---------- P. 遠離原點（TWD97 那種座標）→ 混合積不能失準 ----------
    # outward_sign / signed_area 以前用絕對座標算混合積，模型放在 N≈2700km 時
    # 單項乘積的捨入誤差遠大於實體本身的體積訊號 → 法向朝外變成擲硬幣。
    far = 2_700_000.0     # mm，約 TWD97 的 N 值量級
    model.start_operation('P', true)
    ents = model.active_entities
    ents.to_a.each { |x| x.erase! if x.valid? }
    pp = [[0, 0], [1000, 0], [1000, 1000], [0, 1000]]
         .map { |x, y| Geom::Point3d.new(mm(x + far), mm(y + far), mm(far)) }
    pf = ents.add_face(pp)
    pf.reverse! if pf.normal.z > 0
    pf.pushpull(mm(1000))
    pfs2 = ents.grep(Sketchup::Face).select(&:valid?)
    model.commit_operation
    log "P 遠離原點（#{far.round} mm）立方體：面 #{pfs2.length}"
    rPP = sl.apply(pfs2, pfs2.flat_map { |f| f.edges }.uniq,
                   { kind: :fillet, size: 100, segs: 8 }, true)
    if rPP[:ok]
      nf, oe, v = check_solid(rPP[:group], 'P 遠離原點 R100 N8', probs)
      expP2 = steiner_box(1000.0, 1000.0, 1000.0, 100.0)
      log format('  P 體積 %.0f／理論 %.0f（差 %.3f%%；原點處是 -0.059%%）',
                 v, expP2, (v - expP2) / expP2 * 100)
      probs << "P 面數 #{nf} ≠ 614（遠離原點時法向判定失準）" unless nf == 614
      probs << "P 體積差 #{((v - expP2) / expP2 * 100).round(3)}%，遠離原點時算錯了" \
        if (v - expP2).abs > expP2 * 0.01
    else
      probs << "P 遠離原點失敗：#{rPP[:msg]}"
    end
    model.start_operation('cP', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    # ---------- Q. 一次選兩個群組 → 必須明確拒絕 ----------
    # 以前 ents 只取第一個面的 parent：第二個實體的圓角會蓋在錯的座標，
    # 而它原本的面又被刪掉；兩坨新幾何各自封閉，封閉性檢查照樣放行。
    model.start_operation('Q', true)
    ents = model.active_entities
    ents.to_a.each { |x| x.erase! if x.valid? }
    two = []
    2.times do |i|
      g = ents.add_group
      qp = [[0, 0], [400, 0], [400, 400], [0, 400]]
           .map { |x, y| Geom::Point3d.new(mm(x + i * 800), mm(y), 0) }
      gf = g.entities.add_face(qp)
      gf.reverse! if gf.normal.z > 0
      gf.pushpull(mm(400))
      two.concat(g.entities.grep(Sketchup::Face).select(&:valid?))
    end
    model.commit_operation
    log "Q 兩個群組：面 #{two.length}（應 12）"
    rQ = sl.apply(two, two.flat_map { |f| f.edges }.uniq, { kind: :fillet, size: 50, segs: 6 }, true)
    log "Q 一次選兩個實體：ok=#{rQ[:ok]}／訊息=#{rQ[:msg].to_s.lines.first.to_s.strip}"
    probs << 'Q 一次選兩個實體應該拒絕（會把第二個掏空）' if rQ[:ok]
    model.start_operation('cQ', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    # ---------- G. 抱枕出圖 + 戳印 ----------
    model.start_operation('G', true); fs = box(model, 1000.0, 1000.0, 1000.0); model.commit_operation
    rG = sl.apply(fs, fs.flat_map { |f| f.edges }.uniq, { kind: :fillet, size: 250, segs: 16 }, true)
    if rG[:ok]
      g = rG[:group]
      check_solid(g, 'G 抱枕 R250 N16', probs)
      got = {}
      %w[tool version author url copyright build kind size_mm segs].each { |k|
        got[k] = g.get_attribute('StudioX4', k) }
      log "G 戳印：#{got.inspect}"
      probs << "G 戳印 url 錯：#{got['url'].inspect}" unless got['url'] == 'https://www.studiox4.com'
      probs << 'G 戳印缺 build' unless got['build'].to_s =~ /\A[0-9a-f]{16}\z/
      probs << 'G 模型層級沒戳印' unless model.get_attribute('StudioX4', 'url') == 'https://www.studiox4.com'
      sm = g.entities.grep(Sketchup::Edge).count { |e| e.soft? && e.smooth? }
      hd = g.entities.grep(Sketchup::Edge).count { |e| !e.soft? }
      log "G 平滑邊 #{sm} 條／硬邊 #{hd} 條（曲面要平滑，原本的銳邊要保留）"
      probs << 'G 沒有任何平滑邊，曲面會是一片片刻面' if sm.zero?
      # ⚠ 12 條邊全倒的方盒，表面處處相切 —— **本來就不該有硬邊**。
      #   我第一次把「要有硬邊」寫成判準，那是我搞錯幾何。
      #   有意義的互補檢查放在 D（倒角）：倒角的每一道折線都該是硬邊。
      probs << "G 群組沒命名（#{g.name.inspect}）" if g.name.to_s.empty?
    else
      probs << "G 失敗：#{rG[:msg]}"
    end

    # ---------- H. 實體在群組裡（真實用法）----------
    model.start_operation('H', true)
    ents = model.active_entities
    ents.to_a.each { |x| x.erase! if x.valid? }
    grp = ents.add_group
    gp = [[0, 0], [600, 0], [600, 600], [0, 600]].map { |x, y| Geom::Point3d.new(mm(x), mm(y), 0) }
    gf = grp.entities.add_face(gp)
    gf.reverse! if gf.normal.z > 0
    gf.pushpull(mm(600))
    gfs = grp.entities.grep(Sketchup::Face).select(&:valid?)
    model.commit_operation
    log "H 群組內立方體：面 #{gfs.length}"
    rH = sl.apply(gfs, gfs.flat_map { |f| f.edges }.uniq, { kind: :fillet, size: 60, segs: 8 }, true)
    if rH[:ok]
      inner = rH[:group]
      oe = inner.entities.grep(Sketchup::Edge).count { |e| e.faces.length != 2 }
      log "  H 群組內：面 #{inner.entities.grep(Sketchup::Face).length}／破邊 #{oe}／" \
          "結果的容器 = #{inner.parent.class}"
      probs << "H 群組內結果有 #{oe} 條破邊" unless oe.zero?
      probs << 'H 結果沒有留在原本的群組裡' unless grp.valid? &&
        grp.entities.grep(Sketchup::Group).include?(inner)
      probs << "H 原本的面沒被清掉（群組裡還有 #{grp.entities.grep(Sketchup::Face).length} 個裸面）" \
        unless grp.entities.grep(Sketchup::Face).empty?
    else
      probs << "H 群組內失敗：#{rH[:msg]}"
    end
    model.start_operation('cH', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    # ---------- I. 半徑過大 → 乾淨拒絕，模型不能留殘骸 ----------
    model.start_operation('I', true); fs = box(model, 1000.0, 1000.0, 100.0); model.commit_operation
    before_f = model.entities.grep(Sketchup::Face).length
    rI = sl.apply(fs, fs.flat_map { |f| f.edges }.uniq, { kind: :fillet, size: 200, segs: 8 }, true)
    after_f = model.entities.grep(Sketchup::Face).length
    after_g = model.entities.grep(Sketchup::Group).length
    log "I 薄板 1000×1000×100 用 R200：ok=#{rI[:ok]}／" \
        "訊息=#{rI[:msg].to_s.lines.first.to_s.strip}／面 #{before_f}→#{after_f}／群組 #{after_g}"
    probs << 'I 半徑遠大於板厚，應該要拒絕' if rI[:ok]
    probs << "I 失敗後模型被改動了（面 #{before_f}→#{after_f}，群組 #{after_g}）" \
      unless after_f == before_f && after_g.zero?
    model.start_operation('cI', true); model.entities.to_a.each { |x| x.erase! if x.valid? }; model.commit_operation

    { ok: probs.empty?, problems: probs, log: @lines }
  rescue StandardError => error
    model.abort_operation if began
    { ok: false, problems: ["#{error.class}: #{error.message}"], log: @lines,
      backtrace: error.backtrace.first(8) }
  ensure
    StudioX4::Fillet.dbg = previous if began
  end
end
