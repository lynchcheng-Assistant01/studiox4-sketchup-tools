# Dedicated fixture for the four StudioX4 extensions. All dimensions are mm.
# Build in a blank model. Use manifest at the root before and after save/reopen.
require 'digest'

module X4ComplexScene
  extend self

  DICT = 'X4ComplexScene'
  ID = 'studiox4-five-storey-atrium-20261201-a6df'.freeze
  ROLES = %i[background tiles fillet louvres tubes].freeze
  TOOLS = ROLES.drop(1).freeze
  FLOOR_COUNT = 5
  STOREY = 3_600
  TILE_AT = [2_400, 2_250].freeze
  TILE_Z = [3_603, 10_803].freeze
  TILE_HOLES = [[1_080, 740, 1_770, 1_270], [2_800, 2_100, 3_450, 2_760]].freeze
  TUBE_SEGMENTS = 144
  FILLET_SEGMENTS = 8
  FILLET_SIZE = 80
  FILLET_SCALE = 2
  TUBE_SIDES = 12
  LOUVRE_ANGLE = 23
  LOUVRE_TILT = -35

  def point(x, y, z)
    Geom::Point3d.new(x.mm, y.mm, z.mm)
  end

  def translate(x, y, z)
    Geom::Transformation.translation(point(x, y, z))
  end

  def mark(entity, key, value)
    entity.set_attribute(DICT, key, value.to_s)
  end

  def make_group(entities, name, role = nil)
    group = entities.add_group
    group.name = name
    mark(group, 'role', role) if role
    group
  end

  def ensure_result(condition, label)
    raise RuntimeError, label unless condition
  end

  def rect(x0, y0, x1, y1)
    [[x0, y0], [x1, y0], [x1, y1], [x0, y1]]
  end

  def sheet(entities, outer, openings = [])
    result = entities.add_face(outer)
    ensure_result(result && result.valid?, 'Could not build source sheet')
    openings.each do |boundary|
      hole = entities.add_face(boundary)
      ensure_result(hole && hole.valid? && hole != result, 'Could not cut source opening')
      hole.erase!
    end
    result = entities.grep(Sketchup::Face).max_by(&:area) unless result.valid?
    ensure_result(result && result.loops.length == openings.length + 1, 'Incorrect source loop count')
    result
  end

  def horizontal(entities, bounds, z, holes = [])
    lift = ->(outline) { rect(*outline).map { |x, y| point(x, y, z) } }
    sheet(entities, lift.call(bounds), holes.map { |hole| lift.call(hole) })
  end

  def prism(entities, x, y, z, width, depth, height, holes = [])
    face = horizontal(entities, [x, y, x + width, y + depth], z, holes)
    face.pushpull((face.normal.z.positive? ? height : -height).mm)
  end

  def solid_piece(entities, label, material, *dimensions)
    group = make_group(entities, label)
    prism(group.entities, *dimensions)
    group.material = material
    group
  end

  def create_definition(model, name)
    definition = model.definitions.add(name)
    yield definition.entities
    definition
  end

  def material(model, name, rgb, alpha = 1.0)
    color = model.materials.add("X4 Complex #{name}")
    color.color = Sketchup::Color.new(*rgb)
    color.alpha = alpha
    color
  end

  def background(model)
    shell = make_group(model.entities, 'X4 Campus | Five-storey atrium and roof', :background)
    ents = shell.entities
    slab = material(model, 'Concrete', [208, 209, 202])
    metal = material(model, 'Frame', [57, 68, 77])
    glass = material(model, 'Glass', [105, 173, 194], 0.38)
    paving = material(model, 'Site', [169, 177, 161])
    solid_piece(ents, 'Site plinth', paving, -2_200, -2_500, -600, 33_200, 24_200, 300)
    column = create_definition(model, 'X4 repeated structural column') do |parts|
      prism(parts, 0, 0, 0, 500, 550, STOREY - 260)
    end
    bay = create_definition(model, 'X4 repeated glazed façade bay') do |parts|
      solid_piece(parts, 'Glass infill', glass, 80, 45, 320, 3_440, 55, 2_580)
      solid_piece(parts, 'Head', metal, 0, 0, 2_900, 3_600, 155, 130)
      solid_piece(parts, 'Sill', metal, 0, 0, 190, 3_600, 155, 130)
      [0, 1_763, 3_527].each { |x| solid_piece(parts, 'Mullion', metal, x, 0, 320, 73, 155, 2_580) }
    end
    tread = create_definition(model, 'X4 timber stair tread') do |parts|
      prism(parts, 0, 0, 0, 290, 1_150, 160)
    end
    atrium = [[11_100, 6_900, 17_700, 12_300], [22_800, 13_900, 24_600, 16_150]]
    (FLOOR_COUNT + 1).times do |level|
      z = level * STOREY
      floor = make_group(ents, level == FLOOR_COUNT ? 'Roof' : format('Storey %02d', level + 1))
      solid_piece(floor.entities, 'Slab with atrium and service opening', slab, 0, 0, z - 260,
                  28_800, 19_200, 260, atrium)
      next if level == FLOOR_COUNT

      [1_100, 8_500, 19_400, 26_450].product([1_000, 5_800, 13_050, 17_800]).each do |x, y|
        instance = floor.entities.add_instance(column, translate(x, y, z))
        instance.material = slab
      end
      8.times do |index|
        x = 3_600 * index
        floor.entities.add_instance(bay, translate(x, 0, z))
        mirror = Geom::Transformation.scaling(-1, 1, 1)
        floor.entities.add_instance(bay, translate(x + 3_600, 19_000, z) * mirror)
      end
      [0, 28_645].each do |x|
        rotation = Geom::Transformation.rotation(ORIGIN, Z_AXIS, Math::PI / 2)
        5.times { |index| floor.entities.add_instance(bay, translate(x, 500 + 3_600 * index, z) * rotation) }
      end
      stairs = make_group(floor.entities, 'Dogleg stairs and landing')
      20.times do |index|
        x = 20_000 + (index < 10 ? index : 19 - index) * 290
        y = index < 10 ? 14_100 : 15_300
        instance = stairs.entities.add_instance(tread, translate(x, y, z + index * 180))
        instance.material = metal
      end
      solid_piece(stairs.entities, 'Landing', slab, 22_900, 14_100, z + 1_660, 1_100, 2_350, 180)
      [[11_100, 6_820, 6_600, 80], [11_100, 12_300, 6_600, 80],
       [11_020, 6_900, 80, 5_400], [17_700, 6_900, 80, 5_400]].each do |x, y, w, d|
        solid_piece(floor.entities, 'Atrium parapet', metal, x, y, z, w, d, 750)
      end
      solid_piece(floor.entities, 'Lift wall', slab, 21_000, 7_600, z, 240, 3_600, 3_340)
      solid_piece(floor.entities, 'Core wall', slab, 21_240, 10_960, z, 2_400, 240, 3_340)
    end
    solid_piece(ents, 'Roof mechanical penthouse', slab, 21_000, 7_600, FLOOR_COUNT * STOREY, 4_600, 4_000, 2_700)
    shell
  end

  def ring(radius, vertices)
    Array.new(vertices) do |i|
      theta = 2 * Math::PI * i / vertices
      [radius * Math.cos(theta), radius * Math.sin(theta)]
    end
  end

  def build_sources(model)
    tiles = make_group(model.entities, 'X4 01 | Floor finishes on two levels', :tiles)
    x0, y0 = TILE_AT
    TILE_Z.zip(TILE_HOLES).each do |z, hole|
      h = [hole[0] + x0, hole[1] + y0, hole[2] + x0, hole[3] + y0]
      horizontal(tiles.entities, [x0, y0, x0 + 4_800, y0 + 3_600], z, [h])
    end

    capital = create_definition(model, 'X4 shared capital 1000×1000×700') do |parts|
      prism(parts, 0, 0, 0, 1_000, 1_000, 700)
    end
    fillet = make_group(model.entities, 'X4 02 | Shared capitals across storeys', :fillet)
    rotation = Geom::Transformation.rotation(ORIGIN, Z_AXIS, Math::PI / 9)
    size = FILLET_SCALE
    chosen = fillet.entities.add_instance(capital, translate(7_500, 4_600, 7_203) * rotation *
                                         Geom::Transformation.scaling(size, size, size))
    chosen.name = 'Capital to round'
    mark(chosen, 'fixture', 'subject')
    [3_603, 10_803, 14_403].each_with_index do |z, index|
      transform = translate(7_500 + 200 * index, 4_600, z)
      transform *= Geom::Transformation.scaling(-1, 1, 1) if index == 1
      peer = fillet.entities.add_instance(capital, transform)
      peer.name = "Unchanged linked capital #{index + 1}"
      mark(peer, 'fixture', 'reference')
    end

    louvre = make_group(model.entities, 'X4 03 | Annular façade screen', :louvres)
    at_facade = ->(coords) { coords.map { |x, z| point(14_400 + x, -225, 10_100 + z) } }
    sheet(louvre.entities, at_facade.call(ring(1_800, 128)), [at_facade.call(ring(620, 64))])

    tubes = make_group(model.entities, 'X4 04 | Bent three-storey service riser', :tubes)
    route = (0..TUBE_SEGMENTS).map do |index|
      theta = Math::PI * index / 24
      point(14_400 + 1_300 * Math.cos(theta), 9_600 + 1_300 * Math.sin(theta), 650 + 75 * index)
    end
    segments = tubes.entities.add_curve(route)
    ensure_result(segments && segments.length == TUBE_SEGMENTS, 'Incorrect built service route count')
  end

  def build(model)
    ensure_result(model == Sketchup.active_model && Array(model.active_path).empty? &&
                  model.entities.length.zero? && model.get_attribute(DICT, 'scene').nil?,
                  'Use a dedicated, blank SketchUp model at its root')
    started = model.start_operation('Build StudioX4 integration fixture', true)
    ensure_result(started, 'Could not start fixture operation')
    background(model)
    build_sources(model)
    mark(model, 'scene', ID)
    ensure_result(model.commit_operation, 'Could not commit fixture geometry')
    started = false
    { ok: true }.merge(manifest(model))
  rescue StandardError => error
    { ok: false, message: error.message, location: error.backtrace.first(3) }
  ensure
    model.abort_operation if started
  end

  def scene_roles(model)
    ensure_result(model && model == Sketchup.active_model && model.get_attribute(DICT, 'scene') == ID,
                  'Use the dedicated StudioX4 integration fixture')
    groups = model.entities.grep(Sketchup::Group)
    ROLES.to_h do |role|
      matches = groups.select { |group| group.get_attribute(DICT, 'role') == role.to_s }
      ensure_result(matches.length == 1, "Missing or duplicated fixture role #{role}")
      [role, matches.first]
    end
  end

  def source_for(container, tool)
    case tool
    when :fillet
      container.entities.grep(Sketchup::ComponentInstance).select { |i| i.get_attribute(DICT, 'fixture') == 'subject' }
    when :tubes
      container.entities.grep(Sketchup::Edge).select { |edge| edge.curve }
    else
      container.entities.grep(Sketchup::Face)
    end
  end

  # Optional menu-test entry. Set model.active_path = nil before calling run or manifest.
  def select(model, tool)
    tool = tool.to_sym
    ensure_result(TOOLS.include?(tool), 'Unknown StudioX4 fixture role')
    container = scene_roles(model).fetch(tool)
    model.active_path = Sketchup::InstancePath.new([container])
    entities = source_for(container, tool)
    required = { tiles: 2, fillet: 1, louvres: 1, tubes: TUBE_SEGMENTS }.fetch(tool)
    ensure_result(entities.length == required, "Incorrect source count for #{tool}")
    model.selection.clear
    model.selection.add(entities)
    entities
  end

  def instance?(entity)
    entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance)
  end

  def counts(entities, cache = {})
    result = { faces: 0, edges: 0, groups: 0, components: 0 }
    entities.each do |item|
      if instance?(item)
        kind = item.is_a?(Sketchup::Group) ? :groups : :components
        result[kind] += 1
        key = item.definition.entityID
        nested = cache[key] ||= counts(item.definition.entities, cache)
        nested.each { |name, count| result[name] += count }
      elsif item.is_a?(Sketchup::Face)
        result[:faces] += 1
      elsif item.is_a?(Sketchup::Edge)
        result[:edges] += 1
      end
    end
    result
  end

  def xyz(point)
    point.to_a.map do |coordinate|
      rounded = coordinate.to_f.round(8)
      rounded.zero? ? 0.0 : rounded
    end
  end

  def signature(entities, cache = {})
    parts = entities.map do |entity|
      data = if instance?(entity)
               key = entity.definition.entityID
               content = cache[key] ||= signature(entity.definition.entities, cache)
               [entity.name, xyz(entity.transformation), content]
             elsif entity.is_a?(Sketchup::Face)
               [xyz(entity.normal), entity.loops.map { |lp| lp.vertices.map { |v| xyz(v.position) }.sort }.sort,
                entity.back_material&.name]
             elsif entity.is_a?(Sketchup::Edge)
               [entity.vertices.map { |vertex| xyz(vertex.position) }.sort, entity.soft?, entity.smooth?]
             else
               []
             end
      [entity.persistent_id, entity.typename, entity.layer.name, entity.material&.name, entity.hidden?, data]
    end
    Digest::SHA256.hexdigest(Marshal.dump(parts.sort_by(&:first)))
  end

  def direct_outputs(container, tool)
    container.entities.select do |item|
      instance?(item) && item.get_attribute(DICT, 'output') == tool.to_s
    end
  end

  def manifest(model)
    roles = scene_roles(model)
    ensure_result(Array(model.active_path).empty?, 'Return to the model root before reading the manifest')
    sources = TOOLS.to_h do |tool|
      container = roles.fetch(tool)
      items = source_for(container, tool)
      output = direct_outputs(container, tool)
      [tool, { name: container.name, source_ids: items.map(&:persistent_id).sort,
               signature: signature(container.entities),
               outputs: output.map { |item| { id: item.persistent_id, name: item.name,
                                                geometry: counts(item.definition.entities) } } }]
    end
    { scene: ID, occupied_floors: FLOOR_COUNT, roof_levels: 1, root_entities: model.entities.length,
      building: counts(roles[:background].entities), background_sha256: signature(roles[:background].entities),
      sources: sources }
  end

  def volume_mm3(entities)
    faces = entities.grep(Sketchup::Face)
    origin = faces.empty? ? ORIGIN : faces.first.vertices.first.position
    v6 = faces.sum do |face|
      mesh = face.mesh
      mesh.polygons.sum do |indices|
        points = indices.map { |index| mesh.point_at(index.abs) - origin }
        a = points.first
        points.drop(1).each_cons(2).sum { |b, c| a % (b * c) }
      end
    end
    volume = (v6 / 6.0).abs / 1.mm.to_f**3
    entities.select { |item| instance?(item) }.sum do |item|
      x, y, z = [X_AXIS, Y_AXIS, Z_AXIS].map { |axis| axis.transform(item.transformation) }
      volume_mm3(item.definition.entities) * ((x * y) % z).abs
    end + volume
  end

  def open_or_reversed_edges(entities)
    local = entities.grep(Sketchup::Edge).count do |edge|
      faces = edge.faces
      faces.length != 2 || edge.reversed_in?(faces[0]) == edge.reversed_in?(faces[1])
    end
    local + entities.select { |item| instance?(item) }.sum { |item| open_or_reversed_edges(item.definition.entities) }
  end

  def overlap(a, b, c, d)
    [[b, d].min - [a, c].max, 0].max
  end

  def tile_reference
    cuts = TILE_HOLES.flat_map do |left, bottom, right, top|
      8.times.flat_map do |row|
        8.times.map do |col|
          overlap(col * 600 + 1.5, col * 600 + 598.5, left, right) *
            overlap(row * 450 + 1.5, row * 450 + 448.5, bottom, top)
        end
      end
    end
    [128, cuts.count(&:positive?), 128 * 597 * 447 - cuts.sum]
  end

  def expected_fillet_volume
    radius = FILLET_SIZE.to_f
    a, b, c = [1_000, 1_000, 700].map { |width| width * FILLET_SCALE - 2 * radius }
    a * b * c + 2 * radius * (a * b + a * c + b * c) +
      Math::PI * radius**2 * (a + b + c) + (4.0 / 3.0) * Math::PI * radius**3
  end

  def chord(polygon, y)
    hits = []
    polygon.each_with_index do |(x0, y0), index|
      x1, y1 = polygon[(index + 1) % polygon.length]
      if (y0 < y && y < y1) || (y1 < y && y < y0)
        hits << x0 + (x1 - x0) * (y - y0) / (y1 - y0)
      end
    end
    hits.sort.each_slice(2).sum { |left, right| right - left }
  end

  # Product builds shells. This reference integrates swept depth × the net
  # chord across the aperture. Two-point quadrature is exact within each slab.
  def louvre_reference
    direction = LOUVRE_ANGLE * Math::PI / 180
    tilt = LOUVRE_TILT * Math::PI / 180
    project = ->(polygon, a) do
      polygon.map { |x, z| [x * Math.cos(a) + z * Math.sin(a), z * Math.cos(a) - x * Math.sin(a)] }
    end
    outer, hole = [ring(1_800, 128), ring(620, 64)].map { |poly| project.call(poly, direction) }
    profile = project.call(rect(0, 0, 40, 20), tilt)
    min_profile, max_profile = profile.map(&:last).minmax
    profile = profile.map { |x, q| [x, q - min_profile] }
    height = max_profile - min_profile
    low, high = outer.map(&:last).minmax
    pitch = height + 20
    rows = ((high - low - height + 0.05) / pitch).floor + 1
    events = (outer + hole).map(&:last)
    volume = rows.times.sum do |index|
      from = low + index * pitch
      limit = from + height
      levels = profile.map { |_, q| from + q } + events.select { |q| q > from && q < limit }
      levels.sort.each_cons(2).sum do |a, b|
        half = (b - a) / 2
        next 0.0 if half < 1e-8

        middle = (a + b) / 2
        [middle - half / Math.sqrt(3), middle + half / Math.sqrt(3)].sum do |q|
          half * chord(profile, q - from) * (chord(outer, q) - chord(hole, q))
        end
      end
    end
    [rows, volume]
  end

  def tube_reference
    length = TUBE_SEGMENTS * Math.hypot(2 * 1_300 * Math.sin(Math::PI / 48), 75)
    section = TUBE_SIDES * 30**2 * Math.sin(2 * Math::PI / TUBE_SIDES) / 2
    [length, section * length]
  end

  def call_tool(tool, source)
    case tool
    when :tiles
      StudioX4::FaceTiles.generate_on(source, point(*TILE_AT, TILE_Z.first), X_AXIS,
        { mod_u: 600, mod_v: 450, grout: 3, tile_t: 10, base_t: 20, bond: :stack,
          mode: :joint, corner: :butt, horizontal: :floor }, true)
    when :fillet
      StudioX4::Fillet::Solid.apply_instance(source.first, { kind: :fillet, size: FILLET_SIZE, segs: FILLET_SEGMENTS }, true)
    when :louvres
      StudioX4::Louvres.generate(source, { width: 20, depth: 40, gap: 20, dir: :custom,
                                          dir_deg: LOUVRE_ANGLE, tilt: LOUVRE_TILT }, true)
    when :tubes
      StudioX4::Tubes.apply(source, StudioX4::Tubes::DEF.merge(shape: :circle, size_a: 60, segs: TUBE_SIDES, cap: :capped), true)
    end
  end

  def verify_tool(tool, result, container, peer_snapshot)
    group = result[:group]
    entities = group.definition.entities
    bad = open_or_reversed_edges(entities)
    ensure_result(bad.zero?, "#{tool} output has #{bad} open or inconsistently oriented edges")
    case tool
    when :tiles
      tiles, clipped, area = tile_reference
      layers = entities.grep(Sketchup::Group).select { |item| item.name == '磁磚' }
      actual = layers.sum { |layer| volume_mm3(layer.entities) }
      ensure_result(result[:faces] == 2 && result[:tiles] == tiles && result[:clipped] == clipped &&
                    layers.length == 2 && (actual - area * 10).abs < 1.0,
                    "Incorrect tile counts or volume (#{result.values_at(:faces, :tiles, :clipped)}, #{actual})")
      { count: tiles, clipped: clipped, mm2: area, depth_mm: 10, volume_mm3: actual.round(3),
        expected_mm3: area * 10, extraction: 'direct children named 磁磚 only' }
    when :fillet
      peers = container.entities.grep(Sketchup::ComponentInstance).reject { |item| item == group }
      current = peers.to_h { |item| [item.persistent_id, signature([item])] }
      ensure_result(current == peer_snapshot && peers.none? { |item| item.definition == group.definition },
                    'Rounding changed a linked instance or did not isolate the selected capital')
      n = FILLET_SEGMENTS
      face_count = 6 + 12 * n + 8 * n**2
      faces = entities.grep(Sketchup::Face)
      top = faces.find { |face| face.normal.z > 0.999 && (face.bounds.max.z.to_mm - 700).abs < 0.001 }
      inset = top&.bounds&.min&.x&.to_mm.to_f * FILLET_SCALE
      actual = volume_mm3(entities) * FILLET_SCALE**3
      ideal = expected_fillet_volume
      ensure_result(faces.length == face_count && (actual - ideal).abs < ideal * 0.001 &&
                    (inset - FILLET_SIZE).abs < 0.001,
                    "Incorrect rounded geometry (#{faces.length} faces, #{inset} mm inset, #{actual} mm³)")
      { faces: face_count, linked_capitals_preserved: peers.length, inset_mm: inset.round(3),
        volume_mm3: actual.round(3), smooth_expected_mm3: ideal.round(3), tolerance_fraction: 0.001 }
    when :louvres
      rows, expected = louvre_reference
      actual = volume_mm3(entities)
      ensure_result(result[:rows] == rows && (actual - expected).abs < 1.0,
                    "Incorrect screen rows or volume (#{result[:rows]}, #{actual})")
      { rows: rows, segments: result[:segments], volume_mm3: actual.round(3), expected_mm3: expected.round(3) }
    when :tubes
      length, expected = tube_reference
      actual = volume_mm3(entities)
      face_count = entities.grep(Sketchup::Face).length
      ensure_result(result[:segs] == TUBE_SEGMENTS && result[:miters] == TUBE_SEGMENTS - 1 &&
                    face_count == TUBE_SEGMENTS * TUBE_SIDES + 2 &&
                    (result[:path_mm] - length).abs < 0.01 && (actual - expected).abs < expected * 0.0001,
                    "Incorrect riser topology or volume (#{result.values_at(:segs, :miters, :path_mm)}, #{face_count}, #{actual})")
      { segments: TUBE_SEGMENTS, miters: result[:miters], faces: face_count,
        length_mm: length.round(3), volume_mm3: actual.round(3), expected_mm3: expected.round(3) }
    end.merge(open_or_reversed_edges: bad)
  end

  def check_one(model, tool, retain)
    container = scene_roles(model).fetch(tool)
    original = signature(container.entities)
    selection = select(model, tool)
    peers = container.entities.grep(Sketchup::ComponentInstance).reject { |item| selection.include?(item) }
    peer_snapshot = peers.to_h { |item| [item.persistent_id, signature([item])] }
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    answer = call_tool(tool, selection)
    milliseconds = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1_000).round(2)
    ensure_result(answer[:ok] && answer[:group]&.valid?, answer[:msg] || "#{tool} did not produce a valid result")
    begin
      facts = verify_tool(tool, answer, container, peer_snapshot)
    ensure
      Sketchup.undo
    end
    model.active_path = nil if model.active_path
    restored = scene_roles(model).fetch(tool)
    ensure_result(signature(restored.entities) == original, "#{tool} did not restore the fixture with one undo")
    if retain
      selection = select(model, tool)
      answer = call_tool(tool, selection)
      ensure_result(answer[:ok] && answer[:group]&.valid?, answer[:msg] || "#{tool} could not reproduce output")
      verify_tool(tool, answer, restored, peer_snapshot)
      mark(answer[:group], 'output', tool)
    end
    { ok: true, undo_restored: true, elapsed_ms: milliseconds }.merge(facts)
  rescue StandardError => error
    { ok: false, message: error.message, location: error.backtrace.first(4) }
  ensure
    model.active_path = nil if model == Sketchup.active_model && model.active_path
  end

  # Default leaves the original scene ready for another pass. With keep_outputs,
  # the verified output of each extension is regenerated once and named by role.
  def run(model, keep_outputs: false)
    before = manifest(model)
    ensure_result(before[:sources].values.all? { |source| source[:outputs].empty? },
                  'Open a clean copy of the dedicated fixture before running again')
    checks = {}
    TOOLS.each do |tool|
      checks[tool] = check_one(model, tool, keep_outputs)
      current = manifest(model)
      if current[:background_sha256] != before[:background_sha256]
        checks[tool] = { ok: false, message: 'Background geometry or instance data changed' }
        break
      end
    end
    after = manifest(model)
    background_intact = before[:background_sha256] == after[:background_sha256]
    restored = keep_outputs || before == after
    { ok: checks.length == TOOLS.length && checks.values.all? { |check| check[:ok] } && background_intact && restored,
      scene: ID, keep_outputs: keep_outputs, background_intact: background_intact,
      baseline_restored: keep_outputs ? nil : restored, checks: checks, manifest: after }
  rescue StandardError => error
    { ok: false, checks: { scene: { ok: false, message: error.message, location: error.backtrace.first(4) } } }
  end
end
