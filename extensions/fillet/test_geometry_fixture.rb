# frozen_string_literal: true

# Minimal SketchUp geometry/query doubles for the real Fillet solver in Ruby CLI.
# Native creation, undo, and transformations are also covered by test_quality.rb.
raise 'Run this fixture in a standalone Ruby process.' if defined?(Sketchup)

class Numeric
  def mm = to_f / 25.4
end

module Geom
  Vector3d = Struct.new(:x, :y, :z) do
    def *(vector)
      Vector3d.new(y * vector.z - z * vector.y,
                   z * vector.x - x * vector.z, x * vector.y - y * vector.x)
    end

    def %(vector) = x * vector.x + y * vector.y + z * vector.z
    def length = Math.sqrt(self % self)
    def scale(number) = Vector3d.new(x * number, y * number, z * number)
    def delta(other) = Vector3d.new(x - other.x, y - other.y, z - other.z)
    def transform(transform) = transform.call(self)
  end

  Point3d = Struct.new(:x, :y, :z) do
    def delta(other) = Vector3d.new(x - other.x, y - other.y, z - other.z)
    def translate(vector) = Point3d.new(x + vector.x, y + vector.y, z + vector.z)
    def offset(direction, distance) = translate(direction.scale(distance / direction.length))
    def distance(other) = delta(other).length

    def project_to_plane(plane)
      point, normal = plane
      translate(normal.scale(-(delta(point) % normal) / (normal % normal)))
    end

    def distance_to_plane(plane) = distance(project_to_plane(plane))

    def project_to_line(line)
      point, direction = line
      point.translate(direction.scale((delta(point) % direction) / (direction % direction)))
    end

    def self.linear_combination(first_weight, first, second_weight, second)
      new(*first.to_a.zip(second.to_a).map { |a, b| a * first_weight + b * second_weight })
    end
  end

  def self.intersect_plane_plane(first, second)
    p, n = first
    q, m = second
    direction = n * m
    denominator = direction % direction
    return if denominator <= 1.0e-18

    a = (m * direction).scale((n % p) / denominator)
    b = (direction * n).scale((m % q) / denominator)
    [Point3d.new(a.x + b.x, a.y + b.y, a.z + b.z), direction]
  end

  def self.intersect_line_plane(line, plane)
    point, direction = line
    origin, normal = plane
    denominator = normal % direction
    return if denominator.abs <= 1.0e-12

    point.translate(direction.scale((origin.delta(point) % normal) / denominator))
  end

  def self.intersect_line_line(first, second)
    p, u = first
    q, v = second
    normal = u * v
    denominator = normal % normal
    return if denominator <= 1.0e-18

    point = p.translate(u.scale(((q.delta(p) * v) % normal) / denominator))
    point if point.distance(point.project_to_line(second)) <= 1.0e-7
  end
end

X_AXIS = Geom::Vector3d.new(1.0, 0.0, 0.0)
Y_AXIS = Geom::Vector3d.new(0.0, 1.0, 0.0)
Z_AXIS = Geom::Vector3d.new(0.0, 0.0, 1.0)

def file_loaded?(_path) = true

module Sketchup
  class << self
    attr_accessor :active_model, :preferences, :preference_writes

    def require(_path) = nil
    def read_default(_section, key, default = nil) = preferences.fetch(key, default)

    def write_default(_section, key, value)
      preference_writes << [key, value]
      true
    end

    def parse_length(text)
      match = /\A(-?\d+(?:[.,]\d+)?)\s*(mm|cm|m|")\z/i.match(text)
      return unless match

      millimeters = { 'mm' => 1.0, 'cm' => 10.0, 'm' => 1000.0, '"' => 25.4 }.fetch(match[2].downcase)
      (match[1].tr(',', '.').to_f * millimeters).mm
    end
  end

  class Entity
    attr_reader :model, :parent
    attr_accessor :layer, :hidden

    def initialize(model, parent = model)
      @model = model
      @parent = parent
    end

    def entityID = object_id
    def valid? = true
    def hidden? = !!hidden
  end

  class Model
    attr_accessor :selection, :active_path
    attr_reader :entities, :operations

    def initialize
      @selection = []
      @entities = []
      @operations = []
    end

    def active_entities = Struct.new(:parent).new(active_path&.last&.definition || self)

    def start_operation(name, _disable_ui)
      operations << name
      false
    end
  end

  class ComponentDefinition
    attr_reader :instances, :entities

    def initialize
      @instances = []
      @entities = []
    end
  end

  class Instance < Entity
    attr_reader :definition
    attr_accessor :locked, :transformation

    def initialize(model, parent, definition, transformation)
      super(model, parent)
      @definition = definition
      @transformation = transformation
      definition.instances << self
    end

    def locked? = !!locked
  end

  class Group < Instance; end
  class ComponentInstance < Instance; end
  class ConstructionPoint < Entity; end
  class ConstructionLine < Entity; end

  class InstancePath
    def initialize(instances)
      @instances = instances
    end

    def transformation
      ->(vector) { @instances.reverse_each.reduce(vector) { |direction, instance| instance.transformation.call(direction) } }
    end
  end

  Vertex = Struct.new(:position, :edges, :faces) do
    def entityID = object_id
  end

  class Edge < Entity
    attr_reader :start, :end, :face_queries
    attr_accessor :soft, :smooth

    def initialize(model, parent, first, last)
      super(model, parent)
      @start, @end = first, last
      @faces = []
      @face_queries = 0
    end

    def faces
      @face_queries += 1
      @faces
    end

    def reset_face_queries = @face_queries = 0
    def attach(face) = @faces << face
    def soft? = !!soft
    def smooth? = !!smooth

    def reversed_in?(face)
      index = face.vertices.index(@end)
      face.vertices[(index + 1) % face.vertices.length].equal?(@start)
    end
  end

  Loop = Struct.new(:vertices, :edges) do
    def outer? = true
  end

  Mesh = Struct.new(:points) do
    def polygons = (2...points.length).map { |index| [1, index, index + 1] }
    def point_at(index) = points.fetch(index - 1)
  end

  class Face < Entity
    attr_reader :outer_loop
    attr_accessor :material, :back_material

    def initialize(model, parent, vertices, edges)
      super(model, parent)
      @outer_loop = Loop.new(vertices, edges)
    end

    def vertices = outer_loop.vertices
    def edges = outer_loop.edges
    def loops = [outer_loop]
    def mesh = Mesh.new(vertices.map(&:position))

    def normal
      a, b, c = vertices.map(&:position)
      cross = b.delta(a) * c.delta(a)
      cross.scale(1.0 / cross.length)
    end

    def plane = [vertices.first.position, normal]

    def reverse!
      vertices.reverse!
    end
  end
end

module UI
  class << self
    attr_accessor :inputs, :screens

    def inputbox(*fields)
      screens << fields
      response = inputs.shift
      response.respond_to?(:call) ? response.call : response
    end
  end
end

module StudioX4
  class << self
    attr_accessor :messages

    def title(_tool, _version, hint = nil) = hint
    def need_selection(_tool, message) = messages << message
    def say_error(_tool, message) = messages << message
    def say(_tool, message) = messages << message
    def done_text(total, notes) = ([total] + notes).join("\n")
  end
end

module FilletGeometryFixture
  module_function

  Scale = Struct.new(:factor) do
    def call(vector) = vector.scale(factor)
    def to_a = [factor, 0, 0, 0, 0, factor, 0, 0, 0, 0, factor, 0, 0, 0, 0, 1]
  end

  def mesh(model, coordinates, polygons, parent: model)
    vertices = coordinates.map do |position|
      Sketchup::Vertex.new(Geom::Point3d.new(*position.map(&:mm)), [], [])
    end
    edge_index = {}
    faces = polygons.map do |order|
      ring = order.map { |i| vertices.fetch(i) }
      edges = order.each_with_index.map do |index, i|
        other = order[(i + 1) % order.size]
        edge_index[[index, other].sort] ||= begin
          first, last = vertices.values_at(index, other)
          edge = Sketchup::Edge.new(model, parent, first, last)
          first.edges << edge
          last.edges << edge
          edge
        end
      end
      Sketchup::Face.new(model, parent, ring, edges).tap do |face|
        ring.each { |vertex| vertex.faces << face }
        edges.each { |edge| edge.attach(face) }
      end
    end
    parent.entities.concat(faces + edge_index.values)
    [faces, edge_index.values]
  end

  def box(model, width: 1000, depth: 1000, height: 700, omit: [], partitions: [], parent: model)
    points = [[0, 0, 0], [width, 0, 0], [width, depth, 0], [0, depth, 0],
              [0, 0, height], [width, 0, height], [width, depth, height], [0, depth, height]]
    sides = { bottom: [0, 3, 2, 1], top: [4, 5, 6, 7], front: [0, 1, 5, 4],
              right: [1, 2, 6, 5], back: [2, 3, 7, 6], left: [3, 0, 4, 7] }
    mesh(model, points, sides.reject { |key, _| omit.include?(key) }.values + partitions, parent: parent)
  end

  def polygons(result)
    (result.fetch(:quads) + result.fetch(:tris)).map do |points, outward|
      a = points.first
      signed = (1...points.size - 1).sum do |i|
        (points[i].delta(a) * points[i + 1].delta(a)) % outward
      end
      signed < 0 ? points.reverse : points
    end
  end

  def reconstruct(model, geometry)
    vertices = {}
    coordinates = []
    polygons = polygons(geometry).map do |points|
      points.map do |point|
        index = point.to_a.map { |value| (value * 1.0e7).round }
        vertices[index] ||= begin
          coordinates << point.to_a.map { |value| value * 25.4 }
          coordinates.length - 1
        end
      end
    end
    mesh(model, coordinates, polygons)
  end

  def volume_mm3(result)
    volume6 = polygons(result).sum do |points|
      a = points.first
      position = Geom::Vector3d.new(*a.to_a)
      (1...points.size - 1).sum { |i| position % (points[i].delta(a) * points[i + 1].delta(a)) }
    end
    volume6 * 25.4**3 / 6.0
  end

  def edge_incidence(result)
    polygons(result).each_with_object(Hash.new(0)) do |points, counts|
      keys = points.map { |point| point.to_a.map { |value| (value * 1.0e7).round } }
      keys.each_with_index { |point, i| counts[[point, keys[(i + 1) % keys.size]].sort] += 1 }
    end
  end
end
