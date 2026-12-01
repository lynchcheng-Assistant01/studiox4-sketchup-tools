# Export only the four labelled outputs of the synthetic fixture. World units are mm.
require 'json'
require 'zlib'
module X4SceneGeometry
  extend self
  def walk(entities, transform, names, out)
    faces = entities.grep(Sketchup::Face)
    if faces.any?
      vertices = []
      index = {}
      loops = faces.map do |face|
        face.loops.map do |loop|
          loop.vertices.map do |vertex|
            index[vertex.persistent_id] ||= begin
              vertices << vertex.position.transform(transform).to_a.map { |x| x.to_mm.round(8) }
              vertices.length - 1
            end
          end
        end
      end
      out << {path:names,vertices_mm:vertices,face_loops:loops}
    end
    entities.each do |item|
      next unless X4ComplexScene.instance?(item)
      walk(item.definition.entities,transform * item.transformation,names+[item.name],out)
    end
  end
  def write(model, file)
    manifest = X4ComplexScene.manifest(model)
    geometries = X4ComplexScene.scene_roles(model).reject { |key,_| key == :background }.to_h do |key,holder|
      output = X4ComplexScene.direct_outputs(holder,key)
      raise "Missing or ambiguous output for #{key}" unless output.size == 1
      instance = output.first
      leaves = []
      walk(instance.definition.entities,holder.transformation * instance.transformation,[instance.name],leaves)
      raise "No measurable surface for #{key}" if leaves.empty?
      [key,leaves]
    end
    payload = {schema:1,fixture:manifest[:scene],units:'mm',geometries:geometries}
    Zlib::GzipWriter.open(file) { |gz| gz.write(JSON.generate(payload)) }
    geometries.to_h { |key,leaves| [key,{collections:leaves.size,faces:leaves.sum { |l| l[:face_loops].size }}] }
  end
end
