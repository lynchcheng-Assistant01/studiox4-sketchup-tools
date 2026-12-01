# Independent world-space measurements from oriented polygon loops, including holes.
# Run with Windows x64 Ruby. --reference allows the same measurement on other hosts.
require 'json'
require 'zlib'
require 'digest'

module X4MeshAudit
  extend self
  def leaf(mesh)
    coords = mesh.fetch('vertices_mm')
    faces = mesh.fetch('face_loops')
    raise 'Empty geometry' if coords.empty? || faces.empty?
    reference = coords.first
    relative = coords.map { |p| p.zip(reference).map { |a,b| a-b } }
    edges = Hash.new { |h,k| h[k] = [] }
    six = faces.each_with_index.map do |loops,fi|
      loops.sum do |indices|
        raise 'Invalid loop' unless indices.uniq.length >= 3 && indices.all? { |i| i.is_a?(Integer) && i.between?(0, coords.size-1) }
        indices.each_with_index do |a,i|
          b = indices[(i+1)%indices.length]
          edges[[a,b].minmax] << [fi,a <=> b]
        end
        a=relative.fetch(indices.first)
        indices.drop(1).each_cons(2).sum do |j,k|
          b=relative.fetch(j); c=relative.fetch(k)
          a[0]*(b[1]*c[2]-b[2]*c[1])+a[1]*(b[2]*c[0]-b[0]*c[2])+a[2]*(b[0]*c[1]-b[1]*c[0])
        end
      end
    end
    neighbors=Array.new(faces.size) { [] }
    defects=edges.count do |_,items|
      if items.length==2
        a,b=items
        neighbors[a[0]] << b[0]
        neighbors[b[0]] << a[0]
      end
      items.length!=2 || items.sum(&:last)!=0
    end
    visited = {}
    volumes = []
    faces.size.times do |i|
      next if visited[i]
      stack = [i]
      volume = 0.0
      until stack.empty?
        f=stack.pop
        next if visited[f]
        visited[f]=true
        volume+=six[f]/6.0
        stack.concat(neighbors[f])
      end
      volumes << volume.abs
    end
    {faces:faces.size,edges:edges.size,defects:defects,shells:volumes.length,volume_mm3:volumes.sum}
  end

  def measure(payload)
    raise 'Unknown snapshot' unless payload.fetch('schema')==1 && payload.fetch('units')=='mm' &&
                                   payload.fetch('geometries').keys.sort==%w[fillet louvres tiles tubes]
    roles=payload.fetch('geometries').to_h do |role,collections|
      measured=collections.map { |mesh| [mesh.fetch('path'),leaf(mesh)] }
      finish = role=='tiles' ? measured.select { |path,_| path.include?('磁磚') } : measured
      total = finish.sum { |_,x| x[:volume_mm3] }
      faces=measured.sum { |_,x| x[:faces] }
      defects=measured.sum { |_,x| x[:defects] }
      shell_count=finish.sum { |_,x| x[:shells] }
      expected, tolerance = case role
                            when 'tiles' then [333_727_650.0,1.0]
                            when 'fillet' then [5_571_019_130.061,5_571_019.14]
                            when 'louvres' then [120_994_890.784,1.0]
                            when 'tubes' then [72_259_678.771,1.0]
                            end
      shape_ok=case role
               when 'tiles' then shell_count==128
               when 'fillet' then faces==614 && shell_count==1
               when 'louvres' then shell_count>=61
               when 'tubes' then faces==1730 && shell_count==1
               end
      [role,{ok:shape_ok && defects.zero? && (expected-total).abs <= tolerance,
             faces:faces,closed_shells_measured:shell_count,open_or_misoriented_edges:defects,
             volume_mm3:total.round(3),reference_mm3:expected,tolerance_mm3:tolerance}]
    end
    {ok:roles.values.all? { |x| x[:ok] },roles:roles}
  end
end

if $PROGRAM_NAME == __FILE__
  reference = !!ARGV.delete('--reference')
  path,out=ARGV
  raise 'Usage: ruby mesh_audit.rb input.json.gz output.json' unless path && out
  win=RUBY_PLATFORM.match?(/mingw|mswin/) && [''].pack('p').bytesize==8
  raise "Requires Windows x64 Ruby (#{RUBY_PLATFORM})" unless reference || win
  payload=Zlib::GzipReader.open(path) { |gz| JSON.parse(gz.read.force_encoding('UTF-8')) }
  result=X4MeshAudit.measure(payload)
  tmp=payload.fetch('geometries').fetch('tubes').first.fetch('face_loops')
  removed=tmp.pop
  negative=X4MeshAudit.measure(payload).dig(:roles,'tubes')
  tmp << removed
  result[:missing_face_rejected] = !negative[:ok] && negative[:open_or_misoriented_edges] > 0
  result[:ok] &&= result[:missing_face_rejected]
  result.merge!(ruby:RUBY_DESCRIPTION,windows_x64:win,geometry_sha256:Digest::SHA256.file(path).hexdigest)
  File.binwrite(out,JSON.pretty_generate(result))
  exit(result[:ok] ? 0 : 1)
end
