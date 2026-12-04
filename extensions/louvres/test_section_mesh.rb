require 'minitest/autorun'
require_relative 'studiox4_louvres/section_mesh'

class SectionMeshTest < Minitest::Test
  Mesh = StudioX4::Louvres::SectionMesh

  def outline
    [[[0, 0], [100, 0], [100, 80], [0, 80]], [[20, 30], [60, 30], [60, 50], [20, 50]]]
  end

  def check_closed(polygons, volume)
    edges = Hash.new { |hash, key| hash[key] = [] }
    six_volume = 0.0
    polygons.each do |points|
      points.each_with_index do |a, index|
        b = points[(index + 1) % points.length]
        edges[[a, b].sort] << (a <=> b)
      end
      a = points.first
      points.drop(1).each_cons(2) do |b, c|
        six_volume += a[0]*(b[1]*c[2]-b[2]*c[1]) + a[1]*(b[2]*c[0]-b[0]*c[2]) + a[2]*(b[0]*c[1]-b[1]*c[0])
      end
    end
    assert edges.values.all? { |dirs| dirs.size == 2 && dirs.sum.zero? }, edges.reject { |_, dirs| dirs.size == 2 && dirs.sum.zero? }.inspect
    assert_in_delta volume, six_volume / 6, 1e-6
  end

  def test_hole_wholly_inside_flat_row
    mesh = Mesh.new(outline)
    polys = mesh.row(10, [[0,0],[10,0],[10,50],[0,50]])
    check_closed(polys, (100*50 - 40*20)*10)
  end

  def test_tangent_hole_is_partitioned_into_watertight_cells
    mesh = Mesh.new([[[0,0],[1000,0],[1000,1000],[0,1000]], [[500,500],[700,700],[500,900],[300,700]]])
    mesh.row(500, [[0,0],[40,0],[40,450],[0,450]])
    assert_operator mesh.parts.size, :>, 1
    assert_equal 1, mesh.pieces
    mesh.parts.each do |cell|
      edge_counts = Hash.new(0)
      cell.each { |poly| poly.each_with_index { |a,i| edge_counts[[a,poly[(i+1)%poly.length]].sort] += 1 } }
      assert edge_counts.values.all? { |n| n == 2 }
    end
  end

  def test_budget_is_checked_while_intersecting_a_row
    mesh = Mesh.new(outline)
    assert_raises(RuntimeError) { mesh.row(10, [[0,0],[10,0],[10,50],[0,50]], remaining: 3) }
  end

  def test_aperture_crosses_a_sloped_crease
    mesh = Mesh.new(outline)
    # Depth ramps from 0 to 10, stays 10 over 20 units, then decreases to zero.
    polys = mesh.row(20, [[0,0],[10,10],[10,40],[0,30]])
    check_closed(polys, (300*100 - 20*10*40))
  end

  def test_tilted_peak_and_disconnected_intervals
    mesh = Mesh.new(outline)
    polys = mesh.row(30, [[0,0],[5,5],[5,15],[0,10]])
    check_closed(polys, 60*50)
  end

  def test_nearly_collinear_outline_survives_and_reports_submillimetric_detail
    mesh = Mesh.new([[[0.0, 0.0], [500.0, 0.02005], [1000.0, 0.04]]])
    section = [[0, 0], [1, 0], [1, 0.04], [0, 0.04]]
    polygons = mesh.row(0, section)

    check_closed(polygons, 0.025)
    assert_operator mesh.detail_size, :<, 0.0001
  end
end
