require_relative 'test_louvres'

module X4LouvresQuality
  extend self

  def run(model, scratch_path: nil)
    return {ok: false, error: '請指定全新、空白的專用測試模型'} unless
      model == Sketchup.active_model && (scratch_path ? model.path == scratch_path : model.path.empty?) &&
      !model.active_path && model.entities.length.zero?
    lv = StudioX4::Louvres
    tests = {}
    perform = lambda do |name, &case_block|
      begin
        tests[name] = case_block.call
      rescue StandardError => e
        tests[name] = {ok: false, error: e.full_message}
      ensure
        model.active_path = nil if model.active_path
        model.entities.erase_entities(model.entities.to_a) unless model.entities.length.zero?
      end
    end
    [-30, 0, 30].each do |tilt|
      perform.call("opening_#{tilt}") do
        pts = [[0,0],[2000,0],[2000,1000],[0,1000]]
        source = X4LV01.send(:vface, model, pts, [[300,263],[1100,263],[1100,709],[300,709]])
        options = {width: 23.0, depth: 40.0, gap: 19.0, tilt: tilt, dir: :horizontal}
        result = lv.generate([source], options, true)
        raise result[:msg] unless result[:ok]
        want, rows = expected_volume(1000, 2000, 800, 263, 709, options)
        got = X4LV01.vol_mm3(result[:group].entities)
        broken = X4LV01.bad_edges(result[:group].entities)
        {ok: result[:fails].empty? && rows==result[:rows] && broken.zero? && (want-got).abs < want*1e-6,
         rows: result[:rows], expected_rows: rows, expected_mm3: want, actual_mm3: got,
         bad_edges: broken, failures: result[:fails], notes: result[:notes]}
      end
    end
    perform.call('shared_edit_path') do
      g=model.entities.add_group
      face = g.entities.add_face([[0,0,0],[60,0,0],[60,0,30],[0,0,30]])
      instance=g.to_component
      other=model.entities.add_instance(instance.definition,Geom::Transformation.translation([100,0,0]))
      model.active_path=[instance]
      result=lv.generate([face],{},true)
      {ok: !result[:ok] && other.definition.entities.grep(Sketchup::Group).empty?, error: result[:msg]}
    end
    perform.call('fault_after_two_faces') do
      face = X4LV01.send(:rectangle, model, 1200, 800)
      ids = model.entities.to_a.map(&:persistent_id).sort
      count = model.materials.length
      model.set_attribute('StudioX4', 'tool', '驗證原狀')
      original = lv.method(:solid_face)
      written = 0
      begin
        lv.define_singleton_method(:solid_face) do |writer, points|
          written += 1
          raise '模擬第三個面寫入失敗' if written == 3
          original.call(writer, points)
        end
        result = lv.generate([face], {}, true)
      ensure
        lv.define_singleton_method(:solid_face, original)
      end
      {ok: !result[:ok] && written == 3 && face.valid? && model.entities.to_a.map(&:persistent_id).sort == ids &&
           model.materials.length == count && model.get_attribute('StudioX4','tool') == '驗證原狀', faces_attempted: written}
    end
    perform.call('transformed_edit') do
      g = model.entities.add_group
      face = g.entities.add_face([[0,0,0],[1200.mm,0,0],[1200.mm,0,600.mm],[0,0,600.mm]])
      g.transformation = Geom::Transformation.translation([3000.mm,1500.mm,800.mm]) *
                         Geom::Transformation.rotation(ORIGIN,Z_AXIS,0.42) * Geom::Transformation.scaling(2.0,1.0,1.5)
      model.active_path = [g]
      result = lv.generate([face], {}, true)
      raise result[:msg] unless result[:ok]
      model.active_path = nil
      out = result[:group]
      tr = g.transformation * out.transformation
      points = out.entities.grep(Sketchup::Edge).flat_map(&:vertices).uniq.map { |v| v.position.transform(tr) }
      inv = (Geom::Transformation.translation([3000.mm,1500.mm,800.mm]) *
             Geom::Transformation.rotation(ORIGIN,Z_AXIS,0.42)).inverse
      local = points.map { |pt| pt.transform(inv) }
      extent = [local.map { |p| p.x.to_mm }.minmax, local.map { |p| p.y.to_mm }.minmax, local.map { |p| p.z.to_mm }.minmax]
      want = [[0,2400],[-40,0],[0,900]]
      {ok: result[:rows] == 23 && extent.flatten.zip(want.flatten).all? { |v,e| (v-e).abs < 0.02 }, actual_mm: extent, rows: result[:rows]}
    end
    [[0,0],[0,17],[25,0],[-35,23],[65,90]].each do |tilt, direction|
      perform.call("dense_ring_#{tilt}_#{direction}") do
        outer = X4LV01.circle_pts(0,0,1800,128)
        inner = X4LV01.circle_pts(0,0,620,64)
        face = X4LV01.send(:vface,model,outer,inner)
        opts = {width:20.0,depth:40.0,gap:20.0,tilt:tilt,dir: :custom,dir_deg:direction}
        result = lv.generate([face],opts,true)
        raise result[:msg] unless result[:ok]
        want, rows = ring_integral([outer,inner], tilt, direction)
        got = X4LV01.vol_mm3(result[:group].entities)
        broken = X4LV01.bad_edges(result[:group].entities)
        {ok: result[:rows] == rows && broken.zero? && (got-want).abs < want*0.00001 && result[:fails].empty?,
         rows: result[:rows], expected_rows: rows, measured_mm3: got, expected_mm3: want, bad_edges: broken}
      end
    end
    [
      ['notch_touches_row', [[0,0],[1000,0],[1000,1000],[700,1000],[500,500],[300,1000],[0,1000]], nil, 300, 200],
      ['diamond_touches_row', [[0,0],[1000,0],[1000,1000],[0,1000]], [[500,500],[700,700],[500,900],[300,700]], 450, 50]
    ].each do |label, outline, aperture, width, gap|
      perform.call(label) do
        face = X4LV01.send(:vface, model, outline, aperture)
        r = lv.generate([face], {width: width, gap: gap, depth: 40, dir: :horizontal}, true)
        raise r[:msg] unless r[:ok]
        # Two 1000-mm strips, minus the triangular notch or full diamond.
        want = aperture ? (2*1000*450 - 400*400/2.0)*40 : (2*1000*300 - 240*300/2.0)*40
        rows = 2
        got = X4LV01.vol_mm3(r[:group].entities)
        defects = strict_edge_errors(r[:group].entities)
        {ok: rows == r[:rows] && defects.zero? && (want-got).abs < 1.0, rows: rows,
         nonmanifold_edges: defects, actual_mm3: got, expected_mm3: want, segments: r[:segments]}
      end
    end
    perform.call('tilted_vertex_contact') do
      notch = [[0,0],[1000,0],[1000,1000],[700,1000],[500,500],[300,1000],[0,1000]]
      face = X4LV01.send(:vface, model, notch)
      size = 100 * Math.sqrt(2)
      r = lv.generate([face], {width: size, depth: size, tilt: 45, gap: 300}, true)
      raise r[:msg] unless r[:ok]
      fans = split_vertex_fans(r[:group].entities)
      got = X4LV01.vol_mm3(r[:group].entities)
      {ok: r[:rows] == 2 && fans.zero? && strict_edge_errors(r[:group].entities).zero? && (got - 38_400_000).abs < 1.0,
       rows: r[:rows], disconnected_vertex_fans: fans, actual_mm3: got, expected_mm3: 38_400_000}
    end
    perform.call('many_apertures_cancel_before_write') do
      face = X4LV01.send(:rectangle, model, 4000, 1000)
      100.times do |i|
        x = 5 + 38*i
        z = 50 + 4*i
        hole = model.entities.add_face([[x,0,z],[x+20,0,z],[x+20,0,z+400],[x,0,z+400]].map { |p| p.map(&:mm) })
        hole.erase!
      end
      raise '開口數不符' unless face.valid? && face.loops.length == 101
      ids = model.entities.to_a.map(&:persistent_id).sort
      original = UI.method(:messagebox)
      prompts = []
      begin
        UI.define_singleton_method(:messagebox) { |message, *_| prompts << message; IDCANCEL }
        result = lv.generate([face], {width: 995, depth: 20}, false)
      ensure
        UI.define_singleton_method(:messagebox, original)
      end
      {ok: result[:cancelled] && prompts.length == 1 && ids == model.entities.to_a.map(&:persistent_id).sort,
       openings: face.loops.length - 1, confirmation: prompts.first}
    end
    perform.call('undo') do
      model.start_operation('測試來源',true)
      face=X4LV01.send(:rectangle,model,1200,800)
      model.commit_operation
      original=model.entities.to_a.map(&:persistent_id).sort
      result=lv.generate([face],{},true)
      raise result[:msg] unless result[:ok]
      Sketchup.undo
      {ok: face.valid? && model.entities.to_a.map(&:persistent_id).sort == original, source_entities: original.length}
    end
    {version: lv::VERSION, ok: tests.values.all? { |item| item[:ok] }, checks: tests}
  end

  # The faces around a vertex in a manifold shell form one connected fan.
  def split_vertex_fans(entities)
    vertices = entities.grep(Sketchup::Edge).flat_map(&:vertices).uniq
    bad = vertices.count do |vertex|
      faces = vertex.faces
      adjacent = Hash.new { |h,k| h[k] = [] }
      vertex.edges.each do |edge|
        a, b = edge.faces
        adjacent[a] << b
        adjacent[b] << a
      end
      seen = {}
      queue = [faces.first]
      until queue.empty?
        face = queue.pop
        next if seen[face]
        seen[face] = true
        queue.concat(adjacent[face])
      end
      seen.size != faces.size
    end
    bad + entities.grep(Sketchup::Group).sum { |g| split_vertex_fans(g.entities) }
  end

  def strict_edge_errors(entities)
    entities.grep(Sketchup::Edge).count do |edge|
      fs = edge.faces
      fs.length != 2 || edge.reversed_in?(fs[0]) == edge.reversed_in?(fs[1])
    end + entities.grep(Sketchup::Group).sum { |group| strict_edge_errors(group.entities) }
  end

  # Integrate chord length × section depth with two-point Gaussian quadrature.
  # Each factor is linear between successive contour/section vertex heights.
  def ring_integral(contours, tilt, direction)
    rad = direction * Math::PI / 180.0
    loops = contours.map { |loop| loop.map { |x,z| [x*Math.cos(rad)+z*Math.sin(rad), z*Math.cos(rad)-x*Math.sin(rad)] } }
    a = tilt * Math::PI / 180.0
    profile = [[0,0],[40,0],[40,20],[0,20]].map { |d,y| [d*Math.cos(a)+y*Math.sin(a), y*Math.cos(a)-d*Math.sin(a)] }
    plo, phi = profile.map(&:last).minmax
    profile = profile.map { |d,y| [d,y-plo] }
    heights = loops.flatten(1).map(&:last).sort
    bh = phi-plo
    rows = ((heights.last - heights.first - bh + 0.05)/(bh+20)).floor + 1
    chord = lambda do |loop,y|
      xs = []
      loop.each_with_index do |(x0,y0),i|
        x1,y1 = loop[(i+1)%loop.length]
        next unless (y0 < y && y < y1) || (y1 < y && y < y0)
        xs << x0 + (x1-x0)*(y-y0)/(y1-y0)
      end
      xs.sort.each_slice(2).sum { |x0,x1| x1-x0 }
    end
    volume = rows.times.sum do |r|
      lo = heights.first+r*(bh+20)
      levels = (profile.map { |_,y| lo+y } + heights.select { |y| y > lo && y < lo+bh }).sort
      levels.each_cons(2).sum do |low,high|
        h=(high-low)/2
        next 0 if h < 1e-7
        mid=(low+high)/2
        [mid-h/Math.sqrt(3),mid+h/Math.sqrt(3)].sum do |y|
          h*(chord.call(loops[0],y)-chord.call(loops[1],y))*chord.call(profile,y-lo)
        end
      end
    end
    [volume,rows]
  end

  # Independent of the mesh algorithm. A rectangular opening removes its
  # width times the overlap area of the rotated cross section in its height range.
  def expected_volume(height, length, opening_width, bottom, top, options)
    a = options[:tilt] * Math::PI / 180.0
    depth, width = options.values_at(:depth, :width)
    section = [[0,0],[depth,0],[depth,width],[0,width]].map do |d,y|
      [d*Math.cos(a)+y*Math.sin(a), -d*Math.sin(a)+y*Math.cos(a)]
    end
    lo, hi = section.map(&:last).minmax
    section = section.map { |d,y| [d,y-lo] }
    pitch = hi-lo + options[:gap]
    rows = ((height - (hi-lo)) / pitch).floor + 1
    volume = rows.times.sum do |i|
      cut = X4LV01.clip_y(section, bottom - i*pitch, top - i*pitch)
      length*width*depth - opening_width*X4LV01.area2d(cut).abs
    end
    [volume, rows]
  end
end
