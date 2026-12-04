# frozen_string_literal: true

# Ruby CLI fixture for actual build/graph geometry. Native writer checks live in test_tubes_quality.rb.
raise 'Load in a standalone Ruby process.' if defined?(Sketchup)

class Numeric
  def mm = to_f / 25.4
end

module Geom
  Vector3d = Struct.new(:x, :y, :z) do
    def %(v) = x * v.x + y * v.y + z * v.z

    def *(v)
      Vector3d.new(y * v.z - z * v.y, z * v.x - x * v.z, x * v.y - y * v.x)
    end

    def length = Math.sqrt(self % self)
  end

  Point3d = Struct.new(:x, :y, :z) do
    def vector_to(point) = Vector3d.new(point.x - x, point.y - y, point.z - z)
    def distance(point) = vector_to(point).length

    def offset(direction, distance)
      scale = distance / direction.length
      Point3d.new(x + direction.x * scale, y + direction.y * scale, z + direction.z * scale)
    end

    def transform(transformation)
      transformation.call(self)
    end
  end

  Translation = Struct.new(:x, :y, :z) do
    def call(point) = Point3d.new(point.x + x, point.y + y, point.z + z)
    def *(other) = Translation.new(x + other.x, y + other.y, z + other.z)
    def to_a = [x, y, z]
  end
end

module Sketchup
  class ModelObserver; end

  class << self
    attr_accessor :active_model, :preferences, :preference_writes

    def require(_path) = nil

    def read_default(_section, key, fallback = nil) = preferences.fetch(key, fallback)

    def write_default(_section, key, value)
      preferences[key] = value
      preference_writes << [key, value]
      true
    end
  end

  class Entity
    attr_reader :parent

    def initialize(parent)
      @parent = parent
      @attributes = {}
    end

    def valid? = true
    def entityID = object_id

    def get_attribute(dict, key, default = nil) = @attributes.fetch([dict, key], default)
    def set_attribute(dict, key, value) = @attributes[[dict, key]] = value
  end

  class Edge < Entity
    Vertex = Struct.new(:position)
    attr_reader :start, :end

    def initialize(parent, first, last)
      super(parent)
      @start, @end = Vertex.new(first), Vertex.new(last)
    end
  end

  Definition = Struct.new(:entities, :instances)

  class Group < Entity
    attr_reader :definition, :transformation

    def initialize(parent, contents, transformation = Geom::Translation.new(0, 0, 0))
      super(parent)
      @definition = Definition.new(contents, [self])
      @transformation = transformation
    end

    def entities = definition.entities
  end

  class ComponentInstance < Group; end

  class Model
    attr_accessor :selection, :active_path
    attr_reader :observers, :operations

    def initialize
      @selection = []
      @observers = []
      @operations = []
    end

    def edit_transform = Geom::Translation.new(0, 0, 0)
    def active_entities = Struct.new(:parent).new(Array(active_path).last&.definition || self)

    def add_observer(observer)
      observers << observer
      true
    end

    def remove_observer(observer) = observers.delete(observer)

    def start_operation(name, _disable_ui)
      operations << name
      false
    end
  end
end

module UI
  class << self
    attr_accessor :inputs, :screens, :confirm

    def inputbox(*arguments)
      screens << arguments
      input = inputs.shift
      input.respond_to?(:call) ? input.call(*arguments) : input
    end

    def messagebox(text, *_options) = confirm.call(text)
  end
end

MB_OKCANCEL = 1
IDOK = 1
IDCANCEL = 2

def file_loaded?(_path) = true

module StudioX4
  STAMP_DICT = 'StudioX4'
  class << self
    attr_accessor :messages

    def title(_name, _version, details = nil) = details
    def need_selection(_name, message) = messages << message
    def say_error(_name, message) = messages << message
    def say(_name, message) = messages << message
    def done_text(head, notes, fails) = ([head] + notes + fails).join("\n")

    def fingerprint(_path) = 'qa'
    def stamp_base(tool, version) = { 'tool' => tool, 'version' => version }
    def stamp!(entity, values)
      values.each { |key, value| entity.set_attribute(STAMP_DICT, key, value) }
      true
    end
    def stamp_model!(_model, _tool, _version) = true
  end
end

module TubesFixture
  module_function

  def point(values) = Geom::Point3d.new(*values.map(&:mm))

  def edge(model, a, b) = Sketchup::Edge.new(model, point(a), point(b))

  def segments(model, paths)
    entities = paths.map { |a, b| edge(model, a, b) }
    StudioX4::Tubes.collect_segments(entities)
  end

  def completed_result(geometry, options, _request)
    { ok: true, faces_made: geometry[:nfaces], segs: geometry[:segs_n], miters: geometry[:miters],
      straight: geometry[:straight], joints: geometry[:joints], area_mm2: geometry[:area_mm2],
      path_mm: geometry[:path_mm], notes: [], boundary_edges: geometry[:expected_boundary],
      nonmanifold_edges: 0, cap: options[:cap], fails: [] }
  end

  def polygons(result)
    (result.fetch(:quads) + result.fetch(:caps)).map do |points, outward|
      first = points.first
      normal = first.vector_to(points[1]) * first.vector_to(points[2])
      (normal % outward).negative? ? points.reverse : points
    end
  end

  def volume_mm3(result)
    signed = polygons(result).sum do |points|
      a = points.first
      pa = Geom::Vector3d.new(*a.to_a)
      (1...points.size - 1).sum { |i| pa % (a.vector_to(points[i]) * a.vector_to(points[i + 1])) }
    end
    signed * 25.4**3 / 6.0
  end

  def edge_incidence(result)
    polygons(result).each_with_object(Hash.new(0)) do |points, counts|
      keys = points.map { |point| point.to_a.map { |value| (value * 1.0e7).round } }
      keys.each_with_index { |point, i| counts[[point, keys[(i + 1) % keys.length]].sort] += 1 }
    end
  end
end
