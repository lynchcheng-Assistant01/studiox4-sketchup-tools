# © 2026 StudioX4 乘四建築師事務所
module StudioX4
  module Louvres
    # Intersect a face's boundary loops with a blade. Coordinates are
    # [length along blade, position across rows, depth normal to face].
    # Between two vertex heights, both the outline and section are linear.
    class SectionMesh
      EPS = 1e-8
      MAX_FACES = 300_000
      LIMIT_MESSAGE = '單批上限為 300,000 個葉片面。請加大間距或分區生成。'.freeze

      Edge = Struct.new(:s0, :q0, :s1, :q1) do
        def at(q)
          return s0 if (q - q0).abs < EPS
          return s1 if (q - q1).abs < EPS

          s0 + (s1 - s0) * ((q - q0) / (q1 - q0))
        end
      end
      Slice = Struct.new(:low, :high, :near_depth, :far_depth, :bottom, :top)

      attr_reader :pieces, :detail_size, :parts

      def initialize(loops)
        @edges = loops.flat_map { |vertices| edges_of(vertices) }.sort_by(&:q0)
        @cursor = 0
        @active = []
        @last_low = nil
      end

      def row(start, section, remaining: MAX_FACES)
        section_edges = edges_of(section.map { |depth, q| [depth, start + q] })
        bottom = section_edges.map(&:q0).min
        top = section_edges.map(&:q1).max
        edges = active_edges(bottom, top)
        levels = [bottom, top]
        (edges + section_edges).each do |edge|
          levels << edge.q0 if edge.q0 > bottom + EPS && edge.q0 < top - EPS
          levels << edge.q1 if edge.q1 > bottom + EPS && edge.q1 < top - EPS
        end
        @detail_size = top - bottom
        next_edge = 0
        live = []
        cap_count = 0
        slices = unique(levels).each_cons(2).map do |lo, hi|
          @detail_size = [@detail_size, hi - lo].min
          middle = (lo + hi) / 2.0
          live.reject! { |edge| edge.q1 <= middle }
          while (edge = edges[next_edge]) && edge.q0 < middle
            live << edge if edge.q1 > middle
            next_edge += 1
          end
          hits = live.sort_by { |edge| edge.at(middle) }
          cap_count += hits.length
          raise LIMIT_MESSAGE if cap_count > remaining
          near, far = crossings(section_edges, middle)
          raise '葉片截面不能閉合。' unless hits.length.even? && near && far

          low_spans = hits.each_slice(2).map { |a, b| [a.at(lo), b.at(lo)] }
          high_spans = hits.each_slice(2).map { |a, b| [a.at(hi), b.at(hi)] }
          Slice.new(lo, hi, [near.at(lo), near.at(hi)], [far.at(lo), far.at(hi)], low_spans, high_spans)
        end
        @pieces = component_count(slices)
        polygons = []
        previous_cuts = []
        slices.each_with_index do |slice, index|
          previous = index.zero? ? [] : slices[index - 1].top
          following = index + 1 == slices.length ? [] : slices[index + 1].bottom
          low_cuts = index.zero? ? unique(slice.bottom.flatten) : previous_cuts
          high_cuts = unique((slice.top + following).flatten)
          append_seam(polygons, low_cuts, previous, slice.bottom, slice.low,
                      slice.near_depth[0], slice.far_depth[0])
          append_shell(polygons, slice, low_cuts, high_cuts)
          if index == slices.length - 1
            append_seam(polygons, high_cuts, slice.top, [], slice.high,
                        slice.near_depth[1], slice.far_depth[1])
          end
          raise LIMIT_MESSAGE if polygons.length > remaining
          previous_cuts = high_cuts
        end
        axial_edges = Hash.new(0)
        tangent = false
        polygons.each do |poly|
          origin = poly.first
          nx = ny = nz = perimeter = 0.0
          poly.each_with_index do |point, i|
            other = poly[(i + 1) % poly.length]
            if point[0] == other[0] && point[1] == other[1] && (point[2] - other[2]).abs > EPS
              edge = [point[0], point[1]]
              axial_edges[edge] += 1
              tangent = true if axial_edges[edge] > 2
            end
            length = Math.sqrt((point[0]-other[0])**2 + (point[1]-other[1])**2 + (point[2]-other[2])**2)
            @detail_size = length if length > EPS && length < @detail_size
            perimeter += length
            ax, ay, az = point[0] - origin[0], point[1] - origin[1], point[2] - origin[2]
            bx, by, bz = other[0] - origin[0], other[1] - origin[1], other[2] - origin[2]
            nx += ay * bz - az * by
            ny += az * bx - ax * bz
            nz += ax * by - ay * bx
          end
          # Long edges can enclose a thin face. Twice the area divided by
          # perimeter gives a conservative width for the writer's scaling.
          if perimeter > EPS
            narrow = Math.sqrt(nx * nx + ny * ny + nz * nz) / perimeter
            @detail_size = narrow if narrow > EPS && narrow < @detail_size
          end
        end
        # A hole or notch touching a row end can create a four-face edge.
        # Keep the exact footprint and give touching volumes their own shells.
        # On tilted blades the outside edge may collapse to a vertex.
        # Two face fans meeting only there also require distinct solids.
        unless slices.empty?
          [slices.first.bottom, slices.last.top].each do |spans|
            tangent ||= spans.each_cons(2).any? { |a, b| (a[1] - b[0]).abs <= EPS }
          end
        end
        @parts = tangent ? closed_cells(slices, remaining) : nil
        polygons
      end

      private

      def closed_cells(slices, budget)
        result = []
        slices.each do |slice|
          slice.bottom.zip(slice.top).each do |bottom, top|
            next if bottom[1] - bottom[0] < EPS && top[1] - top[0] < EPS

            cell = Slice.new(slice.low, slice.high, slice.near_depth, slice.far_depth, [bottom], [top])
            low, high = unique(bottom), unique(top)
            polys = []
            append_shell(polys, cell, low, high)
            append_seam(polys, low, [], [bottom], slice.low, cell.near_depth[0], cell.far_depth[0])
            append_seam(polys, high, [top], [], slice.high, cell.near_depth[1], cell.far_depth[1])
            budget -= polys.length
            raise LIMIT_MESSAGE if budget.negative?
            result << polys
          end
        end
        result
      end

      # Count physically connected segments across successive spans. Spans
      # meeting at only one boundary point remain separately selectable pieces.
      def component_count(slices)
        return slices.first.bottom.length if slices.length == 1
        parents = []
        root = lambda do |id|
          while parents[id] != id
            parents[id] = parents[parents[id]]
            id = parents[id]
          end
          id
        end
        prior = []
        slices.each do |slice|
          now = []
          j = 0
          slice.bottom.each_with_index do |(left, right), index|
            j += 1 while j < prior.length && prior[j][1] <= left + EPS
            id = parents.length
            parents << id
            k = j
            while k < prior.length && prior[k][0] < right - EPS
              a, b, previous_id = prior[k]
              if [b, right].min - [a, left].max > EPS
                parents[root.call(previous_id)] = root.call(id)
              end
              k += 1
            end
            now << [*slice.top[index], id]
          end
          prior = now
        end
        parents.each_index.count { |i| parents[i] == i }
      end

      def edges_of(points)
        points.each_index.each_with_object([]) do |i, edges|
          a = points[i]
          b = points[(i + 1) % points.length]
          next if (a[1] - b[1]).abs <= EPS

          a, b = b, a if a[1] > b[1]
          edges << Edge.new(a[0].to_f, a[1].to_f, b[0].to_f, b[1].to_f)
        end
      end

      def active_edges(lo, hi)
        if @last_low && lo < @last_low
          @cursor = 0
          @active.clear
        end
        @last_low = lo
        @active.reject! { |edge| edge.q1 <= lo + EPS }
        while (edge = @edges[@cursor]) && edge.q0 < hi - EPS
          @active << edge if edge.q1 > lo + EPS
          @cursor += 1
        end
        @active
      end

      def crossings(edges, q)
        edges.select { |edge| edge.q0 < q && q < edge.q1 }.sort_by { |edge| edge.at(q) }
      end

      def unique(values)
        values.sort.each_with_object([]) do |value, out|
          out << value if out.empty? || value - out.last > EPS
        end
      end

      # Use exactly the same subdivision of a horizontal edge on both sides
      # of a slice. A hole or a concave notch may start or end on that line.
      def span_points(cuts, interval, q)
        l, r = interval
        i = cuts.bsearch_index { |s| s >= l - EPS }
        result = []
        while i && i < cuts.length && cuts[i] <= r + EPS
          result << [cuts[i], q]
          i += 1
        end
        result
      end

      def append_shell(polygons, slice, low_cuts, high_cuts)
        near_lo, near_hi = slice.near_depth
        far_lo, far_hi = slice.far_depth
        slice.bottom.zip(slice.top).each do |bottom, top|
          lower = span_points(low_cuts, bottom, slice.low)
          upper = span_points(high_cuts, top, slice.high)
          next if lower.empty? || upper.empty?

          near_low = lower.map { |s, q| [s, q, near_lo] }
          far_low = lower.map { |s, q| [s, q, far_lo] }
          near_high = upper.map { |s, q| [s, q, near_hi] }
          far_high = upper.map { |s, q| [s, q, far_hi] }
          polygons << (near_low + near_high.reverse).reverse
          polygons << (far_low + far_high.reverse)
          append_wall(polygons, near_low.last, near_high.last, far_high.last, far_low.last)
          append_wall(polygons, near_high.first, near_low.first, far_low.first, far_high.first)
        end
      end

      # A span covered on both sides is internal and has no wall. The other
      # spans close the two row ends and the horizontal boundaries of openings.
      def append_seam(polygons, cuts, below, above, q, near, far)
        return if (far - near).abs < EPS
        i = j = 0
        cuts.each_cons(2) do |l, r|
          middle = (l + r) / 2.0
          i += 1 while i < below.length && below[i][1] < middle
          j += 1 while j < above.length && above[j][1] < middle
          in_below = i < below.length && below[i][0] < middle
          in_above = j < above.length && above[j][0] < middle
          next if in_below == in_above

          l, r = r, l if in_below
          append_wall(polygons, [l, q, near], [r, q, near], [r, q, far], [l, q, far])
        end
      end

      def append_wall(polygons, a, b, c, d)
        points = [a, b]
        points << c if (b[2] - c[2]).abs > EPS
        points << d if (d[2] - a[2]).abs > EPS
        polygons << points if points.length >= 3
      end
    end
  end
end
