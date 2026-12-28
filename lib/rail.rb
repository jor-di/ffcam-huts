# The railway lines drawn by the map's « mode épopée »: those a passenger train runs on this winter, near the huts
# (catalog/rail_lines.json, made by bin/refresh-transit).
#
# The trains' timetables hold no shape. So: the shapes of the national network (SNCF Réseau, « Formes des lignes du
# RFN »: open data, no key), the lines in use only, made into a graph; then, for each pair of stations that a train
# links without a stop in between, the shortest way along the tracks. The stretches so covered are kept.

require "json"
require_relative "couchette"
require_relative "transit"

module Rail
  module_function

  OUTPUT = File.join(Couchette::CATALOG_DIR, "rail_lines.json")
  SHAPES = "https://ressources.data.sncf.com/api/explore/v2.1/catalog/datasets/formes-des-lignes-du-rfn/exports/geojson"
  SHAPES_MAX_AGE = 30 * 24 * 3600
  STEP_M = 100          # points at most this far apart along a line, to find what is near
  JOIN_M = 200          # the end of a line this close to another one is a junction
  STATION_M = 400       # a station this close to a line is on it
  PAIR_MAX_M = 60_000   # further apart, the trains that stop in between tell the way better
  DETOUR = 2.0          # a way longer than this times the straight line (plus 5 km) is not the train's
  HUT_M = 80_000        # nothing is drawn further than this from every hut
  SIMPLIFY_DEG = 0.0002 # about 22 m

  # The lines in use, as [[lon, lat], ...], from the SNCF file (kept a month in the cache).
  def shapes(cache)
    path = File.join(cache, "rfn.json")
    unless File.exist?(path) && Time.now - File.mtime(path) < SHAPES_MAX_AGE
      body = Couchette.with_retries(3) { Couchette.fetch(SHAPES, nil, Couchette::HEADERS, 120)[1] }
      JSON.parse(Couchette.utf8(body)).fetch("features") # raises on anything else than the file
      File.binwrite(path, body)
    end
    JSON.parse(File.read(path, encoding: "UTF-8"))["features"].select { |f| f.dig("properties", "mnemo") == "EXPLOITE" && f["geometry"] }.flat_map do |f|
      g = f["geometry"]
      g["type"] == "MultiLineString" ? g["coordinates"] : [g["coordinates"]]
    end
  end

  # The pairs of consecutive stops of the network's trains: [[[lat, lon], [lat, lon]], ...], each once.
  def pairs(net)
    net.lines.values.select { |l| l["rail"] }.flat_map { |l| l["runs"].keys }.flat_map { |ids| ids.each_cons(2).map(&:sort) }.uniq.filter_map do |ids|
      a, b = ids.map { |id| net.stops[id] }
      [Transit.pos(a), Transit.pos(b)] if a && b
    end.uniq
  end

  def metres(a, b) = Transit.distance_m(a[1], a[0], b[1], b[0]) # [lon, lat] points

  # The line with points added so that none is further than STEP_M from the next.
  def dense(line)
    line.each_cons(2).flat_map do |a, b|
      n = [(metres(a, b) / STEP_M).ceil, 1].max
      (0...n).map { |i| [a[0] + (b[0] - a[0]) * i / n, a[1] + (b[1] - a[1]) * i / n] }
    end << line.last
  end

  # The stretches of `lines` used by the trains of `pairs`: [[[lon, lat], ...], ...].
  def used(lines, pairs)
    lines = lines.select { |l| l.size > 1 }.map { |l| dense(l) }
    grid = Hash.new { |h, k| h[k] = [] }
    cell = ->(p) { [(p[0] / 0.01).floor, (p[1] / 0.01).floor] }
    lines.each_with_index { |l, i| l.each_with_index { |p, j| grid[cell[p]] << [i, j] } }
    # the nearest point of each line within `radius` metres (under a cell, 700 m) of a point: {line => [index, metres]}
    near = lambda do |p, radius|
      cx, cy = cell[p]
      (-1..1).to_a.product([-1, 0, 1]).flat_map { |dx, dy| grid.fetch([cx + dx, cy + dy], []) }
             .map { |i, j| [i, j, metres(p, lines[i][j])] }.select { |_, _, d| d <= radius }
             .group_by(&:first).transform_values { |v| v.min_by(&:last).drop(1) }
    end
    # nodes: [line, index] where a way may start, end or turn; links between them
    links = Hash.new { |h, k| h[k] = {} }
    stops = Hash.new { |h, k| h[k] = [0, lines[k].size - 1] }
    link = ->(a, b, d) { links[a][b] = links[b][a] = d }
    lines.each_with_index do |l, i|
      stops[i]
      [0, l.size - 1].each { |j| near[l[j], JOIN_M].each { |k, (m, d)| next if k == i; stops[k] |= [m]; link[[i, j], [k, m], d] } }
    end
    stations = pairs.flatten(1).uniq.to_h { |lat, lon| [[lat, lon], near[[lon, lat], STATION_M]] }
    stations.each { |s, found| found.each { |k, (m, d)| stops[k] |= [m]; link[[:station, s], [k, m], d] } }
    stops.each do |i, js|
      js.sort.each_cons(2) { |a, b| link[[i, a], [i, b], (a...b).sum { |j| metres(lines[i][j], lines[i][j + 1]) }] }
    end
    kept = Hash.new { |h, k| h[k] = {} } # line => {first index => last index}
    pairs.each do |a, b|
      far = Transit.distance_m(*a, *b)
      next if far > PAIR_MAX_M || stations[a].empty? || stations[b].empty?
      (shortest(links, [:station, a], [:station, b], far * DETOUR + 5000) || []).each_cons(2) do |(i, m), (k, n)|
        kept[i][[m, n].min] = [m, n].max if i == k && i != :station
      end
    end
    kept.flat_map do |i, spans|
      spans.sort.each_with_object([]) { |(m, n), out| out.any? && m <= out.last[1] ? out.last[1] = [out.last[1], n].max : out << [m, n] }
           .map { |m, n| lines[i][m..n] }
    end
  end

  # Dijkstra: the nodes from a to b, nil when there is no way under `max` metres.
  def shortest(links, a, b, max)
    dist, from, done = { a => 0.0 }, {}, {}
    until dist.empty?
      node, d = dist.min_by(&:last)
      dist.delete(node)
      return nil if d > max
      done[node] = true
      if node == b
        path = [b]
        path << from[path.last] while from[path.last]
        return path.reverse
      end
      links[node].each do |to, w|
        next if done[to] || (to[0] == :station && to != b) # through a station: along its tracks, not across its square
        next if dist[to] && dist[to] <= d + w
        dist[to] = d + w
        from[to] = node
      end
    end
  end

  # The parts of a line within HUT_M of a hut ([lat, lon]).
  def around(line, huts)
    line.each_slice(20).map { |s| [s, huts.any? { |lat, lon| Transit.distance_m(lat, lon, s[0][1], s[0][0]) <= HUT_M }] }
        .chunk_while { |x, y| x[1] == y[1] }.select { |c| c[0][1] }.map { |c| c.flat_map(&:first) }.select { |l| l.size > 1 }
  end

  # Everything: encoded lines, longest first.
  def lines(net, huts, cache)
    used(shapes(cache), pairs(net)).flat_map { |l| around(l, huts) }.sort_by { |l| -l.size }
                                   .map { |l| Transit.encode_line(Transit.simplify(l, SIMPLIFY_DEG)) }
  end
end
