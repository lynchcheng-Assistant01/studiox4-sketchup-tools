# ============================================================================
#  StudioX4 圓角倒角 — 立體（3D）
#  © 2026 StudioX4 乘四建築師事務所 — https://www.studiox4.com
# ============================================================================
#
# 選實體上的邊 → 做 3D 圓角（滾球法）或倒角。立方體 12 條邊全選 = 抱枕。
#
# ── 幾何全部由「偏移平面」導出 ──────────────────────────────────────────
#   半徑 R 的球貼著兩個面滾過一條邊，球心的軌跡 = 兩個面**各自往內偏移 R** 的平面之交線。
#   所以：
#     圓柱軸  = 平面1(內移R) ∩ 平面2(內移R)                    ← 一條線
#     球心 C  = 平面1 ∩ 平面2 ∩ 平面3（三個都內移R）           ← 一個點
#     切線    = 圓柱軸投影到該面                               ← 面要縮到這條線
#     切點    = C 投影到該面
#   凹角、凸角、非正交、任意夾角，全部同一組公式，不必分支。
#
# ── 圓柱的「端面」永遠是一刀平面切 —— 這是整支程式的核心 ────────────────
#   一條圓角在頂點 V 這一端要停在哪裡，取決於 V 上**有幾條邊被倒**：
#
#     3 條 → 過球心 C、垂直於軸的平面。端線 = C + R·r_k，剛好落在球面上，
#            與球面補丁的邊界**是同一批點**（不是算兩次希望它們一樣）。
#     2 條 → 兩條軸的**角平分面**（過 C）。等半徑、軸相交的兩支圓柱，
#            交線恆為**平面橢圓**（水管斜接同一個定理）—— 所以兩片圓柱
#            自己就接得剛剛好，這裡**不需要補丁**。
#     1 條 → 旁邊那個面自己的平面（方盒只倒一條邊，端面就是缺一個圓角）。
#
#   ⚠ 這件事我第一版做錯過，代價很具體：我用「兩個面的新角點之間線性內插」
#     當端線。3 條與 1 條的情形下兩端點恰好共面，**線性內插剛好等價**，所以
#     測試全綠；但 2 條的情形端線是橢圓，弦會切進弧裡 ——
#     R=100 的方盒角落，中段短了 **20.7 mm**。我再拿一片扇形補丁去填那個縫，
#     補丁就鼓出來穿過圓柱，交出一片透鏡狀的薄片（圓柱頂緣會一整圈都是）。
#     封閉性檢查放行、面數也對，**只有體積會變**。這就是為什麼判準要是算得出來的量。

module StudioX4
module Fillet
module Solid

  EPS = 1.0e-9
  LARGE_MESH_FACE_COUNT = 20_000

  def self.mm(v); StudioX4::Fillet.mm(v); end
  def self.to_mm(v); StudioX4::Fillet.to_mm(v); end
  def self.dbg(m); StudioX4::Fillet.dbg(m); end

  def self.vadd(a, b); Geom::Vector3d.new(a.x + b.x, a.y + b.y, a.z + b.z); end
  def self.vsub(a, b); Geom::Vector3d.new(a.x - b.x, a.y - b.y, a.z - b.z); end
  def self.vscale(v, k); Geom::Vector3d.new(v.x * k, v.y * k, v.z * k); end

  def self.unit(v)
    return nil unless v
    l = v.length.to_f
    return nil if l < EPS
    Geom::Vector3d.new(v.x / l, v.y / l, v.z / l)
  end

  # 球面線性插值：一列等角取樣共用一次夾角計算。
  def self.arc_samples(first, last, segments)
    return [first, last] if segments == 1

    cosine = [[first % last, 1.0].min, -1.0].max
    arc = Math.acos(cosine)
    sine = Math.sin(arc)
    Array.new(segments + 1) do |index|
      next first if index.zero?
      next last if index == segments

      t = index.to_f / segments
      if arc < 1.0e-7
        unit(vadd(vscale(first, 1.0 - t), vscale(last, t)))
      else
        a = Math.sin((1.0 - t) * arc) / sine
        b = Math.sin(t * arc) / sine
        Geom::Vector3d.new(first.x * a + last.x * b,
                           first.y * a + last.y * b,
                           first.z * a + last.z * b)
      end
    end
  end

  # ============================ 線性代數小工具 ============================
  # 3×3 解聯立（Cramer）。矩陣元素都是單位向量的內積 ⇒ O(1)，門檻可以寫死。
  def self.solve3(m, b)
    det = lambda { |q|
      q[0] * (q[4] * q[8] - q[5] * q[7]) -
      q[1] * (q[3] * q[8] - q[5] * q[6]) +
      q[2] * (q[3] * q[7] - q[4] * q[6]) }
    d = det.call(m)
    return nil if d.abs < 1.0e-9
    c = (0..2).map { |col|
      q = m.dup
      3.times { |i| q[i * 3 + col] = b[i] }
      det.call(q) / d }
    Geom::Point3d.new(c[0], c[1], c[2])
  end

  # 距離每一個面都是 r 的點（最小平方）。
  # n=3 時就是三個偏移平面的交點 —— **精確**，跟舊版完全一樣。
  # n≥4 時三個平面不足以定一點，這裡取最小平方解，並回報殘差讓上層知道它是近似的。
  def self.offset_point(fs, nrm, r)
    m = Array.new(9, 0.0)
    b = Array.new(3, 0.0)
    fs.each do |f|
      n = nrm[f.entityID]
      a = [n.x, n.y, n.z]
      p = f.vertices.first.position
      d = (a[0] * p.x + a[1] * p.y + a[2] * p.z) - r
      3.times { |i|
        3.times { |j| m[i * 3 + j] += a[i] * a[j] }
        b[i] += a[i] * d }
    end
    c = solve3(m, b)
    return nil unless c
    res = fs.map { |f|
      n = nrm[f.entityID]
      ((vsub(c, f.vertices.first.position) % n) + r).abs }.max
    [c, res]
  end

  # 繞頂點走一圈：回傳 [面依序, 面之間的邊依序]（eo[i] 介於 fo[i] 與 fo[i+1]）。
  # Blender 叫這個 BevVert 的 ring；邊界環（BoundVert cycle）就長在它上面。
  def self.vertex_ring(v, nrm)
    es = v.edges.select { |e| e.faces.length == 2 && e.faces.all? { |f| nrm[f.entityID] } }
    return nil if es.length < 3 || es.length != v.edges.length
    e = es[0]
    f = e.faces[0]
    return nil unless f
    fo = []; eo = []
    es.length.times do
      fo << f
      ne = f.edges.select { |x| (x.start == v || x.end == v) && x != e }.first
      return nil unless ne
      eo << ne
      nf = (ne.faces - [f]).first
      return nil unless nf
      f = nf; e = ne
    end
    return nil unless f.equal?(fo[0]) && fo.uniq.length == fo.length
    [fo, eo]
  end

  # 繞軸旋轉（Rodrigues）
  def self.rot_about(p, l0, u, ang)
    w = vsub(p, l0)
    c = Math.cos(ang); si = Math.sin(ang)
    cr = u * w
    dt = u % w
    Geom::Point3d.new(
      l0.x + w.x * c + cr.x * si + u.x * dt * (1 - c),
      l0.y + w.y * c + cr.y * si + u.y * dt * (1 - c),
      l0.z + w.z * c + cr.z * si + u.z * dt * (1 - c))
  end

  # 直線 ln 上，距離另一條直線 l3 剛好 d 的點（取離 v 較近的根）
  def self.point_at_dist(ln, l3, d, v)
    a1 = unit(ln[1]); u3 = unit(l3[1])
    return nil unless a1 && u3
    w0 = vsub(ln[0], l3[0])
    k  = a1 % u3
    aa = 1.0 - k * k
    bb = 2.0 * ((w0 % a1) - (w0 % u3) * k)
    cc = (w0 % w0) - (w0 % u3)**2 - d * d
    return nil if aa.abs < 1.0e-12
    disc = bb * bb - 4 * aa * cc
    return nil if disc < 0
    sq = Math.sqrt(disc)
    [(-bb + sq) / (2 * aa), (-bb - sq) / (2 * aa)]
      .map { |t| ln[0].offset(a1, t) }
      .min_by { |q| q.distance(v.position) }
  end

  # ── 混合頂點（凹槽上緣那種角落）的**環面補丁** ────────────────────────
  # 這種角落的正解不是球也不是平面補丁，是**環面**：
  #   立向的凹圓角把平面輪廓修成半徑 R 的圓弧，上緣的滾圓再沿著那條弧走一圈 ——
  #   球心同時「距頂面 R」且「距凹圓角軸 2R」，軌跡是繞著凹圓角軸的一段弧。
  # 嚴格說這個角落沒有「頂點」，是邊的圓角自己繞過去。
  # 兩側圓柱與凹圓角的端線都由這塊補丁的邊界直接給，所以**逐點吻合**，不會裂。
  def self.torus_patch(vid, a, o, segs)
    t = a[:tor][vid]
    return nil unless t
    v = a[:vobj][vid]
    r = o[:size]
    fc = t[:fc]
    nt = a[:nrm][fc.entityID]
    pt = fc.vertices.first.position.offset(nt, -r)      # 頂面往內偏移 R 的平面
    l3 = a[:axis][t[:e3].entityID]
    ln1 = a[:axis][t[:e1].entityID]
    ln2 = a[:axis][t[:e2].entityID]
    return nil unless l3 && ln1 && ln2
    u3 = unit(l3[1])
    s0 = point_at_dist(ln1, l3, 2 * r, v)
    s1 = point_at_dist(ln2, l3, 2 * r, v)
    return nil unless s0 && s1
    # 兩點繞 l3 的夾角（投影到垂直 l3 的平面上量）
    pj = lambda { |q| w = vsub(q, l3[0]); vsub(w, vscale(u3, w % u3)) }
    v0 = unit(pj.call(s0)); v1 = unit(pj.call(s1))
    return nil unless v0 && v1
    ang = Math.atan2((v0 * v1) % u3, v0 % v1)
    return nil if ang.abs < 1.0e-6
    grid = (0..segs).map { |j|
      sj = rot_about(s0, l3[0], u3, ang * j / segs.to_f)
      # 轉完可能離開頂面偏移平面，沿軸方向拉回去（沿軸移動不改變到軸的距離）
      den = u3 % nt
      sj = sj.offset(u3, -((vsub(sj, pt)) % nt) / den) if den.abs > 1.0e-9
      d3 = unit(vsub(sj.project_to_line(l3), sj))
      next nil unless d3
      [arc_samples(nt, d3, segs).map { |direction| sj.offset(direction, r) }, sj]
    }
    return nil if grid.any?(&:nil?)
    cols = grid.map(&:first)
    cens = grid.map(&:last)
    quads = []
    segs.times do |j|
      cq = Geom::Point3d.linear_combination(0.5, cens[j], 0.5, cens[j + 1])
      segs.times do |k|
        mid = Geom::Point3d.linear_combination(0.5, cols[j][k], 0.5, cols[j + 1][k + 1])
        quads << [[cols[j][k], cols[j][k + 1], cols[j + 1][k + 1], cols[j + 1][k]],
                  vsub(mid, cq), :torus]
      end
    end
    # 三條邊在這個頂點的端線，直接由補丁邊界給
    fa = (t[:e1].faces - [fc]).first
    fb = (t[:e2].faces - [fc]).first
    ends = {}
    ends[t[:e1].entityID] = t[:e1].faces[0].equal?(fc) ? cols[0] : cols[0].reverse
    ends[t[:e2].entityID] = t[:e2].faces[0].equal?(fc) ? cols[segs] : cols[segs].reverse
    row = (0..segs).map { |j| cols[j][segs] }
    ends[t[:e3].entityID] = t[:e3].faces[0].equal?(fa) ? row : row.reverse
    # 頂面在這個頂點不是一個角點，而是補丁 k=0 那一整條弧（跟只倒一條邊時同理）
    { quads: quads, ends: ends, fa: fa, fb: fb,
      row: (0..segs).map { |j| cols[j][0] } }
  end

  # ============================ 實體的朝向 ============================
  # 不能信 face.normal 一定朝外。用散度定理算有號體積：正 = 法向朝外。
  # ⚠ 混合積一定要先把座標平移到物件附近再算。用絕對座標的話，模型放在
  #   TWD97（N≈2700km）或 geolocated 幾公里外時，單項乘積的捨入誤差會遠大於
  #   實體本身的體積訊號 —— 法向朝外的判定變成擲硬幣，之後整串偏移平面全反。
  def self.consistent_winding(faces, edge_faces = nil)
    face_ids = faces.each_with_object({}) { |f, ids| ids[f.entityID] = true }
    queue = [faces.first]
    signs = { faces.first.entityID => 1 }
    queue.each do |face|
      face.edges.each do |edge|
        neighbors = edge_faces ? edge_faces.fetch(edge.entityID) : edge.faces
        peer = neighbors.find { |neighbor| neighbor != face && face_ids[neighbor.entityID] }
        next unless peer
        sign = signs[face.entityID]
        sign = -sign if edge.reversed_in?(face) == edge.reversed_in?(peer)
        id = peer.entityID
        if signs.key?(id)
          return nil if signs[id] != sign
        else
          signs[id] = sign
          queue << peer
        end
      end
    end
    signs.length == faces.length ? signs : nil
  end

  def self.signed_volume6(faces, winding = nil)
    volume = 0.0
    origin = faces.first.vertices.first.position
    faces.each do |face|
      mesh = face.mesh
      winding_sign = winding ? winding[face.entityID] : 1
      mesh.polygons.each do |polygon|
        next if polygon.length < 3
        a = vsub(mesh.point_at(polygon[0].abs), origin)
        b = vsub(mesh.point_at(polygon[1].abs), origin)
        c = vsub(mesh.point_at(polygon[2].abs), origin)
        volume += winding_sign * (a.x * (b.y * c.z - b.z * c.y) -
                                  a.y * (b.x * c.z - b.z * c.x) +
                                  a.z * (b.x * c.y - b.y * c.x))
      end
    end
    volume
  end

  # ============================ 前置分析 ============================
  def self.analyse(faces, sel_edges, o)
    winding = consistent_winding(faces)
    return { ok: false, why: '無法將整個實體的面定向。請檢查相接的面與破邊。' } unless winding
    winding.transform_values! { |sign| -sign } if signed_volume6(faces, winding) < 0
    nrm = {}
    faces.each { |f| nrm[f.entityID] = vscale(f.normal, winding[f.entityID]) }

    sel = {}
    axis = {}
    cvx = {}        # eid => true 凸 / false 凹
    vmap = {}
    vobj = {}
    # 每條稜線的圓柱軸是兩個偏移平面的交線。
    sel_edges.uniq.each do |e|
      fs = e.faces
      return { ok: false, why: "有一條邊不是剛好接兩個面（接了 #{fs.length} 個）—— 這不是封閉實體" } \
        unless fs.length == 2
      f1, f2 = fs
      n1 = nrm[f1.entityID]; n2 = nrm[f2.entityID]
      return { ok: false, why: '選到的邊有面不在選取的實體內' } unless n1 && n2
      # 兩面共平面 → 這條邊沒有角度，不做
      next unless unit(n1 * n2)
      # 沿 f1 邊界行走時，面內側由原法向與行走方向的叉積決定。
      # 用方向判定凹凸，可避免固定長度的探測點越過薄面或穿進孔洞。
      ed = unit(vsub(e.end.position, e.start.position))
      return { ok: false, why: '選取包含長度為零的稜線。' } unless ed
      walk = e.reversed_in?(f1) ? vscale(ed, -1.0) : ed
      interior = f1.normal * walk
      cvx[e.entityID] = (interior % n2) <= 0.0
      # 凸邊：滾球在材料內，兩個面各往**內**偏移 R。
      # 凹邊（內角）：滾球在空的那一側，圓角是**補**材料進去，
      #   球心一樣距兩面 R，但落在材料外 ⇒ 兩個面各往**外**偏移 R，就只是這個號差。
      sgn = cvx[e.entityID] ? -1.0 : 1.0
      p1 = f1.vertices.first.position.offset(n1, o[:size] * sgn)
      p2 = f2.vertices.first.position.offset(n2, o[:size] * sgn)
      ln = Geom.intersect_plane_plane([p1, n1], [p2, n2])
      return { ok: false, why: '算不出圓柱軸（面的資料異常）' } unless ln
      sel[e.entityID] = true
      axis[e.entityID] = ln
      [e.start, e.end].each do |vertex|
        id = vertex.entityID
        vobj[id] = vertex
        (vmap[id] ||= []) << e
      end
    end

    bad = []
    cen = {}
    nsel = {}
    # 頂點分三種處理路徑（Blender 的 VMesh kind 概念）：
    #   n=3 且三條邊全選 → 精確球面三角形（真正的滾球解）
    #   n=3 且選 1／2 條 → 端面平面切，不需補丁
    #   n≥4 或其他組合   → 邊界環 + 扇形填補（近似；三個平面不足以定一個球心）
    nface = {}
    ring = {}
    exact = {}
    vcvx = {}
    mix = {}
    tor = {}
    vmap.each do |vid, es|
      v = vobj[vid]
      rg = vertex_ring(v, nrm)
      fs = rg ? rg[0] : v.faces.select { |f| nrm[f.entityID] }
      if rg.nil?
        bad << [v, "這個頂點的面繞不成一圈（接 #{fs.length} 個面／#{v.edges.length} 條邊），" \
                   '可能不是封閉實體或有多餘的線']
        next
      end
      # 凹凸混在同一個頂點（例：凹槽的上緣角落 —— 兩條上緣是凸的、立向內角是凹的）。
      # 沒有單一滾球球心，所以沒有球面補丁可用 → 走通用路徑（邊界環 + 形心扇形）。
      # 凹槽上緣的特定組合可走環面解；其他組合再用邊界環。
      mixed = es.map { |x| cvx[x.entityID] }.uniq.length > 1
      if mixed
        # 環面型：三個面、三條邊全選、剛好一條凹邊，兩條凸邊共用同一個面
        cc = es.reject { |x| cvx[x.entityID] }
        cx = es.select { |x| cvx[x.entityID] }
        if fs.length == 3 && es.length == 3 && cc.length == 1 && cx.length == 2
          sh = cx[0].faces & cx[1].faces
          tor[vid] = { e3: cc[0], e1: cx[0], e2: cx[1], fc: sh.first } if sh.length == 1
        end
        cen[vid]   = v.position
        nsel[vid]  = es.length
        nface[vid] = fs.length
        ring[vid]  = rg
        exact[vid] = false
        mix[vid]   = true
        next
      end
      vc = cvx[es.first.entityID]
      cr = offset_point(fs, nrm, vc ? o[:size] : -o[:size])
      if cr.nil?
        bad << [v, '面近乎平行，算不出滾球球心']
        next
      end
      c, res = cr
      # n≥4 時最小平方解通常不會剛好距離每個面都是 R；殘差大就代表「這個角沒有滾球解」
      if fs.length > 3 && res > o[:size] * 0.25
        bad << [v, format('接了 %d 個面且各面夾角差太多（滾球對不上，誤差 %.2f cm）', fs.length,
                          to_mm(res) / 10.0)]
        next
      end
      cen[vid]   = c
      nsel[vid]  = es.length
      nface[vid] = fs.length
      ring[vid]  = rg
      # 「精確」= 三個面、三條邊全選 ⇒ 球面補丁就是真正的滾球面
      exact[vid] = (fs.length == 3 && es.length == 3)
      vcvx[vid]  = vc
    end
    { ok: true, winding: winding, nrm: nrm, sel: sel, axis: axis,
      cen: cen, nsel: nsel, nface: nface, ring: ring, exact: exact, cvx: cvx, vcvx: vcvx, mixed: mix, tor: tor,
      vmap: vmap, vobj: vobj, bad: bad }
  end

  # ============================ 面的新輪廓 ============================
  # 每條邊貢獻一條「線」：有倒角 → 偏移線（軸投影到面）；沒倒角 → 邊自己。
  # 相鄰兩條線求交點就是新的角點。這條規則同時涵蓋所有組合，不必分支。
  def self.face_loop_points(face, lp, a, ends)
    vs = lp.vertices
    es = lp.edges
    return nil if vs.length < 3
    pair = {}
    es.each { |e| pair[[e.start.entityID, e.end.entityID].sort] = e }
    n = vs.length
    lines = []
    edg = []
    n.times do |i|
      v0 = vs[i]; v1 = vs[(i + 1) % n]
      e = pair[[v0.entityID, v1.entityID].sort]
      unless e
        dbg("面 #{face.entityID}：頂點 #{v0.position.to_a}、#{v1.position.to_a} 未找到輪廓邊")
        return nil
      end
      edg << e
      lines << line_for(face, e, a)
    end
    pts = []
    n.times do |i|
      pe = edg[(i - 1) % n]     # 進入這個頂點的邊
      ne = edg[i]               # 離開的邊
      v  = vs[i]
      bp = a[:sel][pe.entityID] && a[:axis][pe.entityID]
      bn = a[:sel][ne.entityID] && a[:axis][ne.entityID]
      if !bp && !bn && a[:nsel][v.entityID].to_i == 1
        # 這個面在這個頂點的兩條邊都沒選，但頂點上另有一條邊被倒 ——
        # 那條圓角的端線會**切進這個面**（方盒只倒一條邊時，端面就是缺一個圓角）。
        # 所以這裡不是放一個尖角點，而是把整條端線吃進輪廓。
        be = (v.edges - [pe, ne]).first
        seq = be && ends[be.entityID] && ends[be.entityID][v.entityID]
        unless seq
          dbg("面 #{face.entityID}：頂點 #{v.position.to_a} 未找到圓角端線")
          return nil
        end
        fo = (pe.faces - [face]).first
        seq = seq.reverse unless be.faces[0] == fo
        # 只有端線確實落在這個面的平面上才成立（軸垂直於此面時成立）
        pl = face.plane
        return :nonplanar if seq.any? { |pt| pt.distance_to_plane(pl).abs > mm(0.05) }
        pts.concat(seq)
        next
      end
      if (tr = a[:torrow] && a[:torrow][[face.entityID, v.entityID]])
        # 環面補丁：頂面在這裡是一整條弧，不是一個角點
        t = a[:tor][v.entityID]
        pts.concat(pe.equal?(t[:e1]) ? tr : tr.reverse)
        next
      end
      oc = a[:oncorner] && a[:oncorner][[face.entityID, v.entityID]]
      if oc
        pts << oc
        next
      end
      ip = intersect_corner(lines[(i - 1) % n], lines[i], v.position)
      unless ip
        dbg("面 #{face.entityID}：頂點 #{v.entityID} 的輪廓線無交點")
        return nil
      end
      pts << ip
      # 不對稱轉角：隔壁那個面在**同一條未倒的邊**上收得比較遠。
      # 如果不把它那一點插進來，兩個面沿著同一條線但起點不同 ⇒ 邊不共用 ⇒ 破邊。
      if (ex = a[:extra])
        if (q = ex[[face.entityID, v.entityID, edg[i].entityID]])
          pts << q
        elsif (q = ex[[face.entityID, v.entityID, edg[(i - 1) % n].entityID]])
          pts.insert(-2, q)
        end
      end
    end
    pts
  end

  # 一條邊在某個面上貢獻的「線」：有倒角 → 偏移線；沒倒角 → 邊自己
  def self.line_for(f, e, a)
    if a[:sel][e.entityID] && a[:axis][e.entityID]
      ln = a[:axis][e.entityID]
      [ln[0].project_to_plane(f.plane), ln[1]]
    else
      [e.start.position, vsub(e.end.position, e.start.position)]
    end
  end

  # 面 f 在頂點 v 的新角點
  def self.corner_in_face(f, v, a)
    oc = a[:oncorner] && a[:oncorner][[f.entityID, v.entityID]]
    return oc if oc
    es = f.edges.select { |e| e.start == v || e.end == v }
    return nil unless es.length == 2
    intersect_corner(line_for(f, es[0], a), line_for(f, es[1], a), v.position)
  end

  # 共線的兩段邊仍可保留原分割點。兩條實際錯開的平行線仍視為無解。
  def self.intersect_corner(first, second, vertex)
    point = Geom.intersect_line_line(first, second)
    return point if point

    a = vertex.project_to_line(first)
    b = vertex.project_to_line(second)
    # Length 的比較會採用 SketchUp 的併點容差；這裡需要較細的數值比較。
    a if a.distance(b).to_f <= mm(0.005).to_f
  end

  # 軸的方向，統一調成「從 v 指向邊的另一端」
  def self.axis_away(ln, e, v)
    ax = unit(ln[1])
    ov = (e.start == v) ? e.end : e.start
    (vsub(ov.position, v.position) % ax) < 0 ? vscale(ax, -1.0) : ax
  end

  # 圓柱在頂點 v 這一端被哪個平面切掉（見檔頭）。回傳 [平面上一點, 法向]，
  # 回傳 nil = 沒有精確解，改走「兩個面角點之間線性內插 + 邊界環填補」的通用路徑。
  #
  # ⚠ 三種精確情形都要求頂點**剛好接三個面** —— 只有這時球心 C 才確實落在每一條軸上
  #   （它同時滿足那三個偏移平面）。n≥4 的 C 是最小平方解，不在軸上，平分面就沒有意義。
  def self.end_plane(e, v, ln, a)
    vid = v.entityID
    return nil if a[:mixed][vid]
    return nil unless a[:nface][vid] == 3
    c   = a[:cen][vid]
    ax  = axis_away(ln, e, v)
    case a[:nsel][vid].to_i
    when 3
      # 過球心、垂直於軸 → 端線落在球面上，與球面補丁完全重合
      [c, ax]
    when 2
      # 兩條軸的角平分面。等半徑且軸相交的兩支圓柱，交線恆為平面橢圓，
      # 而 c 同時在兩條軸上（它滿足三個偏移平面），所以平分面過 c。
      eb = (a[:vmap][vid] - [e]).first
      lb = eb && a[:axis][eb.entityID]
      return nil unless lb
      m = vsub(ax, axis_away(lb, eb, v))
      return nil unless unit(m)
      [c, m]
    when 1
      # 旁邊那個面（頂點上不屬於這條邊的那一個）自己的平面
      f3 = (v.faces - e.faces).first
      return nil unless f3
      [f3.vertices.first.position, f3.normal]
    end
  end

  # 端線（N+1 點）。
  #   有精確端面 → 每一條母線與那個平面求交。
  #   沒有（n≥4 的頂點）→ 退回「兩個面的新角點之間，沿邊方向線性內插」。
  #     那是一條弦，不是真正的接縫，但接下來的邊界環填補會把剩下的縫蓋起來，
  #     而且弦一定在弧的**內側**，不會像 v1.2 那樣穿模。
  def self.cyl_end(e, v, ln, profile, o, a, force_lin = false)
    ax = unit(ln[1])
    pl = force_lin ? nil : end_plane(e, v, ln, a)
    if pl
      pts = profile.map { |d| Geom.intersect_line_plane([ln[0].offset(d, o[:size]), ax], pl) }
      return pts.any?(&:nil?) ? nil : pts
    end
    f1, f2 = e.faces
    p1 = corner_in_face(f1, v, a)
    p2 = corner_in_face(f2, v, a)
    return nil unless p1 && p2
    s0 = vsub(p1, ln[0]) % ax
    s1 = vsub(p2, ln[0]) % ax
    segs = profile.length - 1
    base = profile.each_with_index.map do |direction, index|
      ln[0].offset(ax, s0 + (s1 - s0) * index.to_f / segs).offset(direction, o[:size])
    end
    # ⚠ 端線的兩個端點必須**就是**兩側面的新角點，不能只是「切線上同一個軸向位置」。
    #   offset consistency 把角點挪到別條切線上之後，兩者會差幾 mm —— 那就是破邊。
    #   這裡把端點誤差沿端線線性補回去：端點精確，中間平順。
    g0 = vsub(p1, base[0])
    gn = vsub(p2, base[segs])
    (0..segs).map { |k|
      t = k.to_f / segs
      b = base[k]
      Geom::Point3d.new(b.x + g0.x + (gn.x - g0.x) * t,
                        b.y + g0.y + (gn.y - g0.y) * t,
                        b.z + g0.z + (gn.z - g0.z) * t)
    }
  end

  # 頂點的**邊界環**（Blender: BoundVert cycle）：繞一圈，
  # 面 → 新角點；被倒的邊 → 它的端線。環上每一點都是別的面／圓柱已經在用的那顆點。
  def self.vertex_boundary(v, a, ends)
    rg = a[:ring][v.entityID]
    return nil unless rg
    fo, eo = rg
    pts = []
    fo.each_index do |i|
      cp = corner_in_face(fo[i], v, a)
      return nil unless cp
      pts << cp
      e = eo[i]
      seq = a[:sel][e.entityID] && ends[e.entityID] && ends[e.entityID][v.entityID]
      next unless seq
      seq = seq.reverse unless e.faces[0].equal?(fo[i])
      pts.concat(seq[1..-2].to_a)
    end
    # 沒被倒的邊，兩側的面角點會落在同一點上 → 併掉，不然 add_face 會抱怨重複點
    out = []
    pts.each { |p| out << p if out.empty? || out.last.distance(p) > mm(0.05) }
    out.pop if out.length > 1 && out.first.distance(out.last) < mm(0.05)
    out
  end

  # 多邊形在給定法向上的有號面積（負 = 翻面 = 半徑過大）
  # 同樣要先平移（理由見 signed_volume6）
  def self.signed_area(pts, n)
    return 0.0 if pts.length < 3
    o = pts.first
    acc = Geom::Vector3d.new(0, 0, 0)
    m = pts.length
    m.times do |i|
      p = vsub(pts[i], o); q = vsub(pts[(i + 1) % m], o)
      acc = vadd(acc, Geom::Vector3d.new(p.y * q.z - p.z * q.y,
                                        p.z * q.x - p.x * q.z,
                                        p.x * q.y - p.y * q.x))
    end
    (acc % n) * 0.5
  end

  # ============================ 建構 ============================
  def self.build(faces, sel_edges, o, analysis: nil)
    a = analysis || analyse(faces, sel_edges, o)
    return { ok: false, msg: a[:why] } unless a[:ok]
    unless a[:bad].empty?
      lines = a[:bad].first(5).map { |v, why|
        p = v.position
        format('　• (%.0f, %.0f, %.0f)：%s', to_mm(p.x), to_mm(p.y), to_mm(p.z), why) }
      return { ok: false,
               msg: "有 #{a[:bad].length} 個頂點無法處理：\n" + lines.join("\n") }
    end
    return { ok: false, msg: '沒有可倒角的邊（選到的邊兩側可能是共平面）' } if a[:axis].empty?

    segs = o[:kind] == :chamfer ? 1 : o[:segs]
    approx = []   # 走近似路徑（邊界環填補）的頂點，回報給使用者
    tris = []      # [[p1,p2,p3], 外法向參考向量]
    quads = []

    # ---- 0. 先把每條邊兩端的「端線」算出來 ----
    #    面的輪廓與頂點補丁都要用到它，順序不能顛倒。
    ebyid = {}
    ends = {}
    profiles = {}
    sel_edges.each { |x| ebyid[x.entityID] = x }

    # 環面補丁先算 —— 它同時決定三條邊在那個頂點的端線
    tor_end = {}
    solved_tori = {}
    a[:tor].each_key do |vid|
      tp = torus_patch(vid, a, o, segs)
      next unless tp
      quads.concat(tp[:quads])
      tp[:ends].each { |eid, seq| tor_end[[eid, vid]] = seq }
      (a[:torrow] ||= {})[[a[:tor][vid][:fc].entityID, vid]] = tp[:row]
      a[:mixed].delete(vid)
      solved_tori[vid] = true
    end
    a[:axis].each do |eid, ln|
      e = ebyid[eid]
      next unless e
      f1, f2 = e.faces
      u1 = unit(vsub(ln[0].project_to_plane(f1.plane), ln[0]))
      u2 = unit(vsub(ln[0].project_to_plane(f2.plane), ln[0]))
      return { ok: false, msg: '算不出圓柱的起訖方向' } unless u1 && u2
      profile = arc_samples(u1, u2, segs)
      profiles[eid] = profile
      e0 = tor_end[[eid, e.start.entityID]] || cyl_end(e, e.start, ln, profile, o, a)
      e1 = tor_end[[eid, e.end.entityID]] || cyl_end(e, e.end, ln, profile, o, a)
      return { ok: false, msg: '算不出圓柱的端線（面的角點求不出來）' } unless e0 && e1
      ends[eid] = { e.start.entityID => e0, e.end.entityID => e1 }
    end

    # ---- 0b. 只倒兩條邊的頂點：兩片圓柱的接縫必須逐點重合 ----
    # 角平分面對「兩支圓柱」是鏡射面，所以交線是共用的；但兩邊的**分段**要對得上，
    # 才會逐點重合 —— 這需要那個角對平分面對稱（兩條邊的二面角相同）。
    # 方盒、圓柱、正稜柱都成立。不成立的（例如不規則四面體）沒有精確解，
    # 改走通用路徑：端線退回線性內插，再用邊界環 + 形心扇形把角填起來。
    fallback = {}
    a[:nsel].each do |vid, k|
      next unless k == 2 && a[:nface][vid] == 3
      ea, eb = a[:vmap][vid]
      pa = ends[ea.entityID] && ends[ea.entityID][vid]
      pb = ends[eb.entityID] && ends[eb.entityID][vid]
      next unless pa && pb
      same = lambda { |p, q| p.each_index.all? { |i| p[i].distance(q[i]) < mm(0.05) } }
      next if same.call(pa, pb) || same.call(pa, pb.reverse)
      fallback[vid] = true
    end
    a[:fallback] = fallback
    # ── offset consistency（Blender 的 width adjust）────────────────────────
    # 不對稱時，未倒的那條邊兩側的面收在**不同的點**上，兩個面沿同一條線卻起點不同
    # ⇒ 邊不共用 ⇒ 破邊（而且是「部分重疊」，不是單純的縫）。
    # 解法不是把角點硬拉在一起（那會扯離切線、更糟），而是**把遠的那一點插進近的
    # 那個面的輪廓**，讓中間那一小段自成一條邊：近面 + 頂點補丁 = 2 個面。
    extra = {}
    a[:mixed].each_key { |vid| fallback[vid] = true }
    fallback.each_key do |vid|
      vv = a[:vobj][vid]
      fo, eo = a[:ring][vid]
      eo.each_index do |i|
        es = eo[i]
        next if a[:sel][es.entityID] && a[:axis][es.entityID]
        fa = fo[i]
        fb = fo[(i + 1) % fo.length]
        qa = corner_in_face(fa, vv, a)
        qb = corner_in_face(fb, vv, a)
        next unless qa && qb
        da = qa.distance(vv.position)
        db = qb.distance(vv.position)
        next if (da - db).abs < mm(0.05)
        if da < db
          extra[[fa.entityID, vid, es.entityID]] = qb
        else
          extra[[fb.entityID, vid, es.entityID]] = qa
        end
      end
    end
    a[:extra] = extra unless extra.empty?

    # 標記為 fallback 的頂點，兩條邊的端線要重算成線性內插
    fallback.each_key do |vid|
      v = a[:vobj][vid]
      a[:vmap][vid].each do |e|
        ln = a[:axis][e.entityID]
        next unless ln
        seq = cyl_end(e, v, ln, profiles[e.entityID], o, a, true)
        return { ok: false, msg: '算不出圓柱的端線（不對稱轉角）' } unless seq
        ends[e.entityID][vid] = seq
      end
    end

    # ---- 1. 縮小後的平面 ----
    # ⚠ 半徑推到極限時，平面會**縮成一點然後消失** —— 立方體用 R = 邊長一半就是這樣，
    #   結果是一顆球。那是正解，不是錯誤。所以「退化」要跳過，只有「翻面」才是半徑過大。
    # ⚠ 帶洞的面（例：凹槽上緣是個環形面）：內圈 loop 的有號面積**本來就是負的**，
    #   不能當成「翻面」擋掉；而且內圈不可以自成一個面，否則洞會被補起來。
    #   SketchUp 的作法是：先建外圈，再把內圈建出來然後 erase!，就留下洞。
    faces.each do |f|
      n = a[:nrm][f.entityID]
      outer = nil
      inners = []
      dead = false
      changed = f.vertices.any? { |vertex| a[:vmap].key?(vertex.entityID) }
      f.loops.each do |lp|
        pts = changed ? face_loop_points(f, lp, a, ends) : lp.vertices.map(&:position)
        if pts == :nonplanar
          return { ok: false,
                   msg: "只倒一條邊時，圓角的端線必須落在旁邊那個面上（軸要垂直於它）。\n" \
                        "這個實體不符合，請把那個頂點上的三條邊都選起來再試。" }
        end
        unless pts
          return { ok: false, retry_settings: true,
                   msg: '面的輪廓算不出來，請調小半徑或倒角偏移。' }
        end
        ar = signed_area(pts, n)
        want = a[:winding][f.entityID] * (lp.outer? ? 1.0 : -1.0)
        if ar.abs < mm(0.05) * mm(0.05)          # 縮沒了
          dead = true if lp.outer?               # 外圈消失 → 整個面不見了，那是對的
          next
        end
        if ar * want < 0
          return { ok: false, retry_settings: true,
                   msg: '面被縮到翻面了，請調小半徑或倒角偏移。' }
        end
        if lp.outer?
          outer = pts
        else
          inners << pts
        end
      end
      next if dead || outer.nil?
      front, back = f.material, f.back_material
      front, back = back, front if (f.normal % n) < 0
      style = { front: front, back: back, tag: f.layer, hidden: f.hidden?, source_face: f.entityID }
      quads << [outer, n, :plane, inners, style]
    end

    # ---- 2. 每條邊的圓柱條 ----
    a[:axis].each do |eid, ln|
      e = ebyid[eid]
      next unless e
      profile = profiles[eid]
      end0 = ends[eid][e.start.entityID]
      end1 = ends[eid][e.end.entityID]
      along = axis_away(ln, e, e.start)
      if end0.each_index.any? { |index| (vsub(end1[index], end0[index]) % along) < -mm(0.03) }
        return { ok: false, retry_settings: true,
                 msg: '兩端圓角已越過彼此，請調小半徑或倒角偏移。' }
      end
      # 兩端重合（半徑到極限）→ 圓柱長度 0，整條消失，這也是對的
      # ⚠ 判準要**大於** SketchUp 的併點容差（0.001 inch ≈ 0.0254mm），
      #   否則「不是零長」放行、SketchUp 卻自己把兩端併掉 → 退化 → 錯誤訊息指錯方向
      if end0[0].distance(end1[0]) < mm(0.03) && end0[segs].distance(end1[segs]) < mm(0.03)
        dbg('　圓柱長度為 0，略過（半徑已到極限）')
        next
      end
      segs.times do |k|
        # 凹邊的材料在圓柱外側，面法向指向軸。
        mid = vscale(vadd(profile[k], profile[k + 1]), a[:cvx][eid] ? 1.0 : -1.0)
        quads << [[end0[k], end0[k + 1], end1[k + 1], end1[k]], mid, :cyl]
      end
    end

    # ---- 3. 每個頂點的球面補丁 ----
    a[:cen].each do |vid, c|
      next if solved_tori[vid]
      v = a[:vobj][vid]
      fs = a[:ring][vid] ? a[:ring][vid][0] : []
      next if fs.empty?

      # ── n=3：三種精確路徑（端面已是一刀平面切，1／2 條完全不需要補丁）──────
      if a[:nface][vid] == 3 && !a[:fallback][vid] && !a[:mixed][vid]
        next unless a[:nsel][vid] == 3
      else
        # ── n≥4 或其他組合：邊界環 + 扇形填補 ────────────────────────────
        # 三個偏移平面才有唯一球心，n≥4 沒有精確滾球解。這裡走 Blender 的路子：
        # 把環填起來。扇心**只有在整個頂點都被倒的時候**才推到球面上（那時它才真的
        # 是一塊球冠）；否則用形心 —— 形心一定在凸包內側，不會穿出圓柱。
        # ⚠ v1.2 的透鏡狀薄片就是「該用形心的時候推到球面」造成的。
        bnd = vertex_boundary(v, a, ends)
        next if bnd.nil? || bnd.length < 3
        allsel = v.edges.all? { |x| a[:sel][x.entityID] } && !a[:mixed][vid]
        ctr = Geom::Point3d.new(*(0..2).map { |i|
          bnd.inject(0.0) { |s, p| s + p.to_a[i] } / bnd.length })
        apex = if allsel && (d = unit(vsub(ctr, c)))
                 c.offset(d, o[:size])
               else
                 ctr
               end
        outref = if a[:mixed][vid]
                   # 混合頂點沒有球心可參照，用相鄰面外法向的平均當方向
                   unit(fs.inject(Geom::Vector3d.new(0, 0, 0)) { |acc, f|
                     vadd(acc, a[:nrm][f.entityID]) }) || vsub(apex, c)
                 elsif a[:vcvx][vid]
                   vsub(apex, c)
                 else
                   vsub(c, apex)
                 end
        mcount = bnd.length
        mcount.times do |i|
          tris << [[apex, bnd[i], bnd[(i + 1) % mcount]], outref]
        end
        approx << v
        next
      end

      # ── 三個面、三條邊都被選中 → 精確的球面三角形 ──────────────────
      # 三個切點（單位向量）
      ts = fs.map { |f| unit(vsub(c.project_to_plane(f.plane), c)) }
      next if ts.any?(&:nil?)
      csgn = a[:vcvx][vid] ? 1.0 : -1.0
      if o[:kind] == :chamfer
        pts = ts.map { |d| c.offset(d, o[:size]) }
        quads << [pts, vscale(unit(vadd(vadd(ts[0], ts[1]), ts[2])), csgn), :corner]
        next
      end
      pa, pb, pc = ts
      # 三條邊界等角分割，與圓柱分段相接。每個取樣點只建立一次。
      left = arc_samples(pa, pb, segs)
      right = arc_samples(pa, pc, segs)
      directions = (1..segs).map { |row| arc_samples(left[row], right[row], row) }
      directions.unshift([pa])
      points = directions.map { |row| row.map { |direction| c.offset(direction, o[:size]) } }
      segs.times do |r|
        (0..r).each do |s|
          d1 = directions[r][s]; d2 = directions[r + 1][s]; d3 = directions[r + 1][s + 1]
          tris << [[points[r][s], points[r + 1][s], points[r + 1][s + 1]],
                   vscale(vadd(vadd(d1, d2), d3), csgn)]
          next if s >= r
          d4 = directions[r][s + 1]
          tris << [[points[r][s], points[r + 1][s + 1], points[r][s + 1]],
                   vscale(vadd(vadd(d1, d3), d4), csgn)]
        end
      end
    end
    { ok: true, quads: quads, tris: tris,
      nfaces: quads.length + tris.length, corners: a[:cen].length,
      edges: a[:axis].length, approx: approx.length,
      bulk_eligible: approx.empty? && a[:cvx].values.all? && quads.none? { |spec| spec[3] && !spec[3].empty? } }
  end

  # 每個面入列一次，避免大模型在同一條邊反覆查找已經看過的面。
  def self.connected_faces(first, edge_faces = nil)
    seen = { first.entityID => true }
    queue = [first]
    queue.each do |face|
      face.edges.each do |edge|
        neighbors = edge_faces ? edge_faces[edge.entityID] : edge.faces
        neighbors.each do |neighbor|
          id = neighbor.entityID
          next if seen[id]
          seen[id] = true
          queue << neighbor
        end
      end
    end
    queue
  end

  def self.shell(faces, selected_edges, model)
    faces = faces.uniq
    return { ok: false, msg: '沒有可處理的面。' } if faces.empty?
    unless faces.all? { |face| face.is_a?(Sketchup::Face) && face.valid? }
      return { ok: false, msg: '有原始面已失效，請重新選取實體。' }
    end
    if faces.first.model != model || faces.any? { |face| face.parent != faces.first.parent }
      return { ok: false, msg: '一次請選同一個編輯範圍內的一個封閉實體。' }
    end

    selected_edges = selected_edges.uniq
    return { ok: false, msg: '請至少選一條稜線。' } if selected_edges.empty?

    face_ids = faces.each_with_object({}) { |face, ids| ids[face.entityID] = true }
    edges = faces.flat_map(&:edges).uniq
    adjacency = edges.each_with_object({}) { |edge, map| map[edge.entityID] = edge.faces }
    unless selected_edges.all? do |edge|
      edge.is_a?(Sketchup::Edge) && edge.valid? && edge.model == model &&
        edge.parent == faces.first.parent && adjacency.key?(edge.entityID)
    end
      return { ok: false, msg: '選取包含其他實體的邊或獨立線段。請只選要處理的實體稜線。' }
    end

    open_edges = shared_edges = outside_edges = 0
    adjacency.each_value do |neighbors|
      if neighbors.length < 2
        open_edges += 1
      elsif neighbors.length > 2
        shared_edges += 1
      elsif neighbors.any? { |face| !face_ids[face.entityID] }
        outside_edges += 1
      end
    end
    if open_edges + shared_edges + outside_edges > 0
      details = []
      details << "#{open_edges} 條開口邊，請補齊缺面" if open_edges.positive?
      details << "#{shared_edges} 條邊共用超過兩面，請檢查內部面或重疊面" if shared_edges.positive?
      details << "#{outside_edges} 條邊的相鄰面超出本次範圍，請選完整實體" if outside_edges.positive?
      return { ok: false, msg: "所選範圍不是完整的封閉實體。\n#{details.join("。\n")}。" }
    end
    if connected_faces(faces.first, adjacency).length != faces.length
      return { ok: false, msg: '選到了彼此分離的實體。請一次只處理一個。' }
    end

    { ok: true, faces: faces, edges: selected_edges, source_edges: edges, parent: faces.first.parent }
  end

  def self.raw_context(parent, model)
    container = parent
    while container.is_a?(Sketchup::ComponentDefinition)
      instances = container.instances
      if instances.length != 1
        return { ok: false, msg: '這個元件或外層有其他實例。請先將要編輯的實例設為唯一，再選取稜線。' }
      end
      instance = instances.first
      return { ok: false, msg: '這個群組、元件或外層容器已鎖定。' } if instance.locked?

      container = instance.parent
    end
    return { ok: false, msg: '原始面不在目前使用的模型。' } unless container == model

    { ok: true }
  end

  def self.surface_entities(entities)
    entities.grep(Sketchup::Face) + entities.grep(Sketchup::Edge)
  end

  def self.instance_source(instance, model)
    unless (instance.is_a?(Sketchup::Group) || instance.is_a?(Sketchup::ComponentInstance)) &&
           instance.valid? && instance.model == model && instance.parent == model.active_entities.parent
      return { ok: false, msg: '請在目前的編輯範圍選取一個實體群組或元件。' }
    end
    path = Array(model.active_path)
    if instance.locked? || path.any?(&:locked?)
      return { ok: false, msg: '這個元件、群組或外層容器已鎖定。' }
    end
    if path.any? { |ancestor| ancestor.definition.instances.length > 1 }
      return { ok: false, msg: '外層元件有其他實例。請先將外層元件設為唯一。' }
    end

    entities = instance.definition.entities.to_a
    faces = entities.grep(Sketchup::Face)
    edges = entities.grep(Sketchup::Edge)
    guides = entities.grep(Sketchup::ConstructionPoint) + entities.grep(Sketchup::ConstructionLine)
    return { ok: false, msg: '這個群組或元件沒有封閉的實體面。' } if faces.empty?
    unless entities.length == faces.length + edges.length + guides.length
      return { ok: false, msg: '容器內有其他物件。請進入容器，直接選取要處理的實體稜線。' }
    end
    transformation = path.empty? ? instance.transformation : Sketchup::InstancePath.new(path + [instance]).transformation
    scale = uniform_scale(transformation)
    unless scale
      return { ok: false, msg: '此實體經過非等比例縮放或斜切。請先在 SketchUp 將縮放套用至實體幾何。' }
    end

    { ok: true, faces: faces, edges: edges, target: instance, scale: scale }
  end

  def self.uniform_scale(transformation)
    vectors = [X_AXIS, Y_AXIS, Z_AXIS].map { |axis| axis.transform(transformation) }
    lengths = vectors.map { |vector| vector.length.to_f }
    scale = lengths.first
    return nil unless scale.finite? && scale > EPS
    return nil unless lengths.all? { |length| (length / scale - 1.0).abs <= 1.0e-6 }
    return nil unless vectors.combination(2).all? { |u, v| ((u % v) / scale**2).abs <= 1.0e-6 }

    scale
  end

  def self.transform_signature(path, target)
    instances = target ? path + [target] : path
    instances.map { |instance| instance.transformation.to_a if instance.valid? }
  end

  def self.apply_instance(instance, opts, silent = false)
    source = instance_source(instance, Sketchup.active_model)
    return source unless source[:ok]

    apply(source[:faces], source[:edges], opts, silent, target: instance)
  end

  def self.estimated_faces(source_count, analysis, segments)
    corner_faces = analysis[:nsel].sum do |id, count|
      valence = analysis[:nface][id]
      ring_limit = valence + count * (segments - 1)
      if analysis[:tor].key?(id)
        [segments**2, ring_limit].max
      elsif analysis[:exact][id]
        segments**2
      elsif valence == 3 && count == 1
        0
      else
        ring_limit
      end
    end
    source_count + analysis[:axis].length * segments + corner_faces
  end

  def self.confirm_large_mesh(face_count)
    message = StudioX4.title(StudioX4::Fillet::TOOLNAME, StudioX4::Fillet::VERSION)
    UI.messagebox("#{message}\n\n預估最多產生 #{face_count} 個面，處理時間可能較長。\n" \
                  '按取消可調低圓弧分段。', MB_OKCANCEL) != IDCANCEL
  end

  def self.source_edge_styles(edges)
    edges.each_with_object({}) do |edge, styles|
      key = edge.faces.map(&:entityID).sort
      soft = edge.soft?
      smooth = edge.smooth?
      hidden = edge.hidden?
      tag = edge.layer
      if (previous = styles[key])
        soft &&= previous[0]
        smooth &&= previous[1]
        hidden &&= previous[2]
        tag = nil unless previous[3] == tag
      end
      styles[key] = [soft, smooth, hidden, tag]
    end
  end

  def self.style_edges(edges, planar_sources, old_edge_styles, options)
    smooth_curves = options[:kind] == :fillet && options[:segs] >= 2
    threshold = 0.5 # 兩個面的法向夾角小於 60 度
    edges.each do |edge|
      first, second = edge.faces
      source_a = planar_sources[first.entityID]
      source_b = planar_sources[second.entityID]
      if source_a && source_b
        saved = old_edge_styles[[source_a, source_b].sort]
        if saved
          soft, smooth, hidden, tag = saved
          edge.soft = soft if edge.soft? != soft
          edge.smooth = smooth if edge.smooth? != smooth
          edge.hidden = hidden if edge.hidden? != hidden
          edge.layer = tag if tag && edge.layer != tag
        end
      elsif smooth_curves && (first.normal % second.normal) > threshold
        edge.soft = true
        edge.smooth = true
      end
    end
  end

  def self.add_polygons(entities, geometry, bulk)
    records = []
    add = lambda do |writer|
      [geometry[:quads], geometry[:tris]].each do |polygons|
        polygons.each do |points, outward, _kind, holes, style|
          face = writer.add_face(points)
          raise 'SketchUp 無法建立其中一個面。請調小分段，或增大微小的幾何。' unless face && face.valid?

          holes.to_a.each do |loop|
            hole = writer.add_face(loop)
            raise 'SketchUp 無法重建面的內孔。' unless hole && hole.valid? && hole != face

            hole.erase!
          end
          records << [face, outward, style]
        end
      end
    end
    if bulk
      entities.build { |builder| add.call(builder) }
    else
      add.call(entities)
    end

    planar_sources = {}
    records.each do |face, outward, style|
      raise '建立時有面重疊或消失。請調小半徑或倒角偏移。' unless face.valid?

      face.reverse! if outward && (face.normal % outward) < 0
      next unless style

      planar_sources[face.entityID] = style[:source_face]
      face.material = style[:front] if style[:front]
      face.back_material = style[:back] if style[:back]
      face.layer = style[:tag] if face.layer != style[:tag]
      face.hidden = true if style[:hidden]
    end
    planar_sources
  end

  def self.check_output(entities, group, expected_faces)
    faces = entities.grep(Sketchup::Face)
    edges = entities.grep(Sketchup::Edge)
    unless faces.length == expected_faces && !faces.empty?
      raise "輸出面數異常（建立 #{faces.length}／預計 #{expected_faces} 個面）。"
    end

    open_edges = 0
    aligned = true
    edge_faces = {}
    edges.each do |edge|
      pair = edge.faces
      edge_faces[edge.entityID] = pair
      if pair.length != 2
        open_edges += 1
      elsif aligned && edge.reversed_in?(pair[0]) == edge.reversed_in?(pair[1])
        aligned = false
      end
    end
    if open_edges.positive?
      raise "結果有 #{open_edges} 條開放的邊。請調小半徑或倒角偏移。"
    end
    if aligned
      connected = connected_faces(faces.first, edge_faces).length == faces.length
    else
      winding = consistent_winding(faces, edge_faces)
      connected = !winding.nil?
      if connected
        winding.transform_values! { |sign| -sign } if signed_volume6(faces, winding) < 0
        faces.each { |face| face.reverse! if winding[face.entityID].negative? }
      end
    end
    volume = group.volume
    unless connected && volume.finite? && volume.positive?
      raise '結果無法組成一個面向一致、有正體積的封閉實體。'
    end

    edges
  end

  def self.write_geometry(entities, group, result)
    if result[:bulk_eligible] && entities.respond_to?(:build)
      begin
        sources = add_polygons(entities, result, true)
        edges = check_output(entities, group, result[:nfaces])
        return [sources, edges]
      rescue StandardError
        # 需要邊交會或幾何合併時，改由 SketchUp 的一般繪圖方式重建。
        entities.erase_entities(surface_entities(entities))
      end
    end
    sources = add_polygons(entities, result, false)
    [sources, check_output(entities, group, result[:nfaces])]
  end

  # ============================ 寫進模型 ============================
  def self.apply(faces, sel_edges, opts, silent = false, target: nil, preview: false, selection: nil, &confirm)
    model = Sketchup.active_model
    editing_path = Array(model.active_path)
    begin
      o = StudioX4::Fillet.sanitize(opts)
    rescue ArgumentError => error
      return { ok: false, msg: error.message }
    end
    input = shell(faces, sel_edges, model)
    return input unless input[:ok]
    faces = input[:faces]
    sel_edges = input[:edges]
    if target
      source = instance_source(target, model)
      return source unless source[:ok]
      unless target.definition == input[:parent] && source[:faces].length == faces.length
        return { ok: false, msg: '選取的面與目標實體不符。' }
      end
      geometry_options = o.merge(size: o[:size].to_f / source[:scale])
    else
      context = raw_context(input[:parent], model)
      return context unless context[:ok]

      geometry_options = o
    end

    transforms = transform_signature(editing_path, target)
    analysis = analyse(faces, sel_edges, geometry_options)
    if analysis[:ok] && analysis[:bad].empty? && !silent
      estimate = estimated_faces(faces.length, analysis, o[:segs])
      if estimate > LARGE_MESH_FACE_COUNT
        accepted = confirm ? confirm.call(estimate) : confirm_large_mesh(estimate)
        return { ok: false, cancelled: true } unless accepted
        unless Sketchup.active_model == model && Array(model.active_path) == editing_path
          return { ok: false, msg: '模型或編輯範圍已切換，請重新選取實體。' }
        end
        unless transform_signature(editing_path, target) == transforms
          return { ok: false, msg: '實體的變換已改變或已失效，請重新選取。' }
        end
        if selection && StudioX4::Fillet.selection_signature(model) != selection
          return { ok: false, msg: '選取已改變，請重新開啟圓角倒角。' }
        end
      end
    end
    r = build(faces, sel_edges, geometry_options, analysis: analysis)
    return r unless r[:ok]

    unless Sketchup.active_model == model && Array(model.active_path) == editing_path &&
           transform_signature(editing_path, target) == transforms &&
           faces.all?(&:valid?) && sel_edges.all?(&:valid?) &&
           (!target || (target.valid? && target.definition == input[:parent]))
      return { ok: false, msg: '原本的模型或選取範圍已變動，請重新選取。' }
    end
    if selection && StudioX4::Fillet.selection_signature(model) != selection
      return { ok: false, msg: '選取已改變，請重新開啟圓角倒角。' }
    end

    result = { ok: true, faces_made: r[:nfaces], corners: r[:corners], edges: r[:edges],
               approx: r[:approx], skipped: sel_edges.length - r[:edges], settings: o }
    return result if preview

    ents = input[:parent].entities
    opened = model.start_operation('StudioX4 3D 圓角倒角', true)
    return { ok: false, msg: '無法開始 SketchUp 的模型操作。' } unless opened

    old_edge_styles = source_edge_styles(input[:source_edges])
    if target
      target.make_unique
      g = target
      ge = target.definition.entities
      ge.erase_entities(surface_entities(ge))
    else
      g = ents.add_group
      ge = g.entities
    end
    planar_sources, written_edges = write_geometry(ge, g, r)
    style_edges(written_edges, planar_sources, old_edge_styles, o)
    ents.erase_entities(faces + input[:source_edges]) unless target

    unless target
      size_label = "#{o[:kind] == :chamfer ? 'D' : 'R'}#{format('%.4g', o[:size_mm])}"
      g.name = StudioX4.gname(o[:kind] == :chamfer ? '倒角' : '圓角',
                              size_label, o[:kind] == :chamfer ? nil : "N#{o[:segs]}")
    end
    StudioX4::Fillet.stamp!(g, o)
    if StudioX4.respond_to?(:stamp_model!)
      StudioX4.stamp_model!(model, StudioX4::Fillet::TOOLNAME, StudioX4::Fillet::VERSION)
    else
      StudioX4::Fillet.stamp!(model, o)
    end
    raise 'SketchUp 無法完成復原紀錄。' unless model.commit_operation

    opened = false
    result.merge(group: g, open_edges: 0)
  rescue StandardError => error
    { ok: false, msg: error.message }
  ensure
    model.abort_operation if opened
  end

end
end
end
