# « Y aller sans voiture »: how to reach each hut's ski departure by train, coach or shuttle in winter (used by
# bin/refresh-departures, bin/refresh-transit and bin/build-site).
#
#   1. Departures (bin/refresh-departures, once): the ski-touring starts of each hut, from Skitour (its topos and
#      their « départ », counted), else the access points of the hut's Camptocamp page.
#   2. Transit (bin/refresh-transit, each winter): the GTFS timetables of transport.data.gouv.fr
#      (catalog/manual/transit_feeds.json) give the stops served between mid-December and mid-April and their lines;
#      for the chosen departure, the nearest served stop, the line that brings people there from a station (directly
#      or with one change), and the IGN walk (distance, D+) from the stop to the departure. Without a coach, the
#      nearest station and the road from there (taxi / hitchhiking time, bike D+).
#
# GTFS zips are read with `unzip -p` (no zip library in Ruby's standard library), line by line: stop_times.txt of a
# region weighs hundreds of MB once unzipped.

require "csv"
require "date"
require "json"
require "set"
require "uri"
require_relative "couchette"

module Transit
  module_function

  FEEDS_FILE = File.join(Couchette::MANUAL_DIR, "transit_feeds.json")
  DEPARTURES_FILE = File.join(Couchette::CATALOG_DIR, "hut_departures.json")
  OUTPUT = File.join(Couchette::CATALOG_DIR, "hut_transit.json")
  ROUTES_FILE = File.join(Couchette::CATALOG_DIR, "hut_routes.json") # the ways drawn on the 3D map (« mode épopée »)

  LINES_FILE = File.join(Couchette::CATALOG_DIR, "manual", "transit_lines.json") # lifts and rack railways without a GTFS

  ROAD_STEEP = 0.4        # a kilometre of the way steeper than this is no road: the Mont-Blanc tunnel, under the Aiguille du Midi (real ones: 0.24 at most)
  ROAD_BELOW_M = 400      # a road ending this far under the departure does not go there: the valley under the Montenvers, the Nid d'Aigle
  BY_HAND_NEAR_M = 300    # a stop of LINES_FILE this close to a departure is the departure (no IGN walk: up there it knows no path)
  STOP_MAX_M = 5000       # a served stop further than this (straight line) from the departure is not looked at
  WALK_MAX_M = 5000       # IGN walk from the stop to the departure: beyond, the stop does not count
  STATION_NEAR_M = 600    # a coach stop this close to a station is « at the station » (gare routière next to the SNCF, Bourg-Saint-Maurice funicular)
  CHANGE_M = 250          # two stops this close make a change between two lines
  TWIN_M = 1500           # a stop served on the way back only: the one of the way there is looked for this far
  ROAD_MAX_M = 40_000     # without a coach, the road from the station is shown up to this distance
  ROAD_MIN_M = 3000       # « sans attendre le car »: not worth showing for a station this close
  STATION_EDGE_M = 300    # a station at most this much further than the nearest stop is taken instead (train mode)
  STATIONS_COMPARED = 3   # stations whose road to the departure is measured, the shortest kept (Castérino: Saint-Dalmas, not Tende)
  STATION_DETOUR = 1.5    # up to this many times the nearest one's distance as the crow flies
  MIN_TOPO_SHARE = 0.3    # a departure needs this share of the main departure's topos to be chosen
  MIN_WEEKENDS = 0.5      # a coach line running on a smaller share of the winter's weekends, and on a smaller share
  MIN_DAYS = 0.25         # of its days, is left out
  RAIL_TYPES = [2, 100, 101, 102, 103, 105, 106, 107, 108, 109, 116, 117].freeze # GTFS route_type of trains

  def distance_m(lat1, lon1, lat2, lon2)
    p = Math::PI / 180
    a = Math.sin((lat2 - lat1) * p / 2)**2 + Math.cos(lat1 * p) * Math.cos(lat2 * p) * Math.sin((lon2 - lon1) * p / 2)**2
    12_742_000 * Math.asin(Math.sqrt(a))
  end

  # The winter to look at for a run on `today`: [from, to]. From the run date (or mid-December, whichever is later)
  # to mid-April; a run in summer looks at the coming winter.
  def winter_window(today)
    year = today.month >= 7 ? today.year : today.year - 1
    from = [today, Date.new(year, 12, 15)].max
    [from, Date.new(year + 1, 4, 15)]
  end

  # ---------- GTFS ----------
  ZIP_MAX_AGE = 24 * 3600 # seconds a downloaded GTFS file is reused

  # Download a GTFS file into the cache (named after its dataset, rank and update date). It is reused for a day only: the
  # update date cannot be trusted alone, a producer may replace the file while it stays the same (Grésivaudan, whose
  # ski lines N93 to N98 came in mid-December 2026 under a date of 24/11). The old file goes once the new one is there.
  def download(res, cache, fetch: Couchette.method(:fetch))
    path = File.join(cache, "#{res['key']}--#{res['updated']}.zip")
    return path if File.exist?(path) && File.size(path).positive? && Time.now - File.mtime(path) < ZIP_MAX_AGE
    body = Couchette.with_retries(3) { Couchette.polite(res["url"]) { fetch.call(res["url"], nil, Couchette::HEADERS, 300)[1] } }
    Dir[File.join(cache, "#{res['key']}--*.zip")].each { |old| File.delete(old) }
    File.binwrite(path, body)
    path
  end

  # Each row of a GTFS file as a Hash. `source`: a .zip, or a folder (tests). A missing file yields nothing.
  def each_row(source, name)
    return enum_for(:each_row, source, name) unless block_given?
    if File.directory?(source)
      path = File.join(source, name)
      return unless File.exist?(path)
      File.open(path, "r:bom|utf-8") { |io| rows(io) { |r| yield r } }
    else
      IO.popen(["unzip", "-p", source, name], "r:bom|utf-8", err: File::NULL) { |io| rows(io) { |r| yield r } }
    end
  end

  # CSV rows of an IO, fast: a line without quotes is split on commas, the others go through CSV.
  def rows(io)
    header = nil
    io.each_line do |line|
      line = line.chomp
      next if line.empty?
      cells = line.include?('"') ? CSV.parse_line(line) : line.split(",", -1)
      if header.nil?
        header = cells.map { |c| c.to_s.strip.delete_prefix("﻿") }
        next
      end
      yield header.zip(cells).to_h
    end
  end

  # service_id of the feed running at least one Saturday or Sunday of [from, to] (calendar.txt and calendar_dates.txt):
  # the map is for weekends, and a weekday-only line is a school bus (Altigo's S26 to the Briançon collège) or a commute.
  def active_services(source, from, to) = service_days(source, from, to).keys.to_set

  # The same services with their days in [from, to]: {service_id => Set of dates}.
  def service_days(source, from, to)
    days = Hash.new { |h, k| h[k] = Set.new }
    each_row(source, "calendar.txt") do |r|
      s, e = Date.strptime(r["start_date"], "%Y%m%d"), Date.strptime(r["end_date"], "%Y%m%d")
      week = %w[monday tuesday wednesday thursday friday saturday sunday].map { |k| r[k] == "1" }
      ([s, from].max..[e, to].min).each { |d| days[r["service_id"]] << d if week[d.cwday - 1] }
    end
    each_row(source, "calendar_dates.txt") do |r|
      d = Date.strptime(r["date"], "%Y%m%d")
      next unless d.between?(from, to)
      r["exception_type"] == "1" ? days[r["service_id"]] << d : days[r["service_id"]].delete(d)
    end
    days.select { |_, ds| ds.any? { |d| d.saturday? || d.sunday? } }
  end

  # The weekends among some days, each as its Saturday.
  def weekends(days) = days.filter_map { |d| d.saturday? ? d : d.sunday? ? d - 1 : nil }.to_set

  SMALL_WORDS = %w[de du des la le les et en sur sous a à au aux].freeze
  ACRONYMS = %w[SNCF OT EDF TGV TER ZA ZI ZAC RN RD CD SMC PEM].freeze

  # A name written in capitals made readable, word by word: « NEVACHE- VILLE HAUTE- OT » → « Nevache - Ville Haute -
  # OT », « LE BOURGET Mairie » → « Le Bourget Mairie », « LUZ-SAINT-SAUVEUR - Place » → « Luz-Saint-Sauveur - Place ».
  # Words with lower case letters are kept; codes (with digits) and ACRONYMS stay in capitals.
  def tidy(name)
    name = name.to_s.gsub(/\s*\((?:direction|dir\.|sens)\s[^)]*\)/i, "").squeeze(" ").strip.gsub(/\s*-\s+|\s+-\s*/, " - ")
    name.split(" ").each_with_index.map do |w, i|
      if w.match?(/\d|\p{Ll}/) || ACRONYMS.include?(w) || w.scan(/\p{L}/).size < 2 then w
      elsif i.positive? && SMALL_WORDS.include?(w.downcase) then w.downcase
      else w.downcase.gsub(/(\A|[-'’])(\p{L})/) { "#{$1}#{$2.upcase}" }.sub(/\A([DL])'/i) { "#{$1.downcase}'" }
      end
    end.join(" ").sub(/\A\p{Ll}/, &:upcase)
  end

  # The name shown for a line: its short name when it is a code (« S32 », « 55 », « D », « LIGNE 7 » → « 7 »), else
  # the long name (« Direction Le Fornet : Train rouge » → « Train rouge »); « Navette Arvieux » when the long name
  # is a generic « Navette hivernale station » and the short one a place.
  def line_label(short, long)
    short = short.to_s.strip.sub(/\Aligne\s+/i, "")
    long = long.to_s.squeeze(" ").strip
    long = long.split(" : ").last.strip if long.include?(" : ")
    return short if short.match?(/\A(?:[A-Z]{0,4}\d+[A-Z]?|[A-Z])\z/i)
    return "Navette #{short}" if long.match?(/\Anavette\b/i) && !short.empty? && short.match?(/\p{Ll}/) && !long.downcase.include?(short.downcase)
    return tidy(long[0, 40].strip) unless long.empty?
    short
  end

  # A school line: open to all on paper, but timed for pupils (down at 7 h, up at 17 h, school days only); taken for
  # a winter service, it would mislead (Grésivaudan's 322 to Prabert). M réso marks them with network_id SCOL.
  def school?(route)
    route["network_id"].to_s.match?(/\Ascol/i) || "#{route['route_long_name']} #{route['route_desc']}".match?(/scolaire/i)
  end

  # An on-demand line (transport à la demande): it runs only when booked. M réso marks them with network_id FLEXO and
  # describes the booking in booking_rules.txt without linking it to the stops; route_type 715 is « demand and
  # response bus ». Other feeds mark single stops with
  # drop_off_type 2 (the line's "ask"): booking then only when the trip ends there (Queyras shuttles).
  def on_demand?(route)
    route["route_type"] == "715" || route["network_id"].to_s.match?(/flexo|\Atad/i) || "#{route['route_long_name']} #{route['route_desc']}".match?(/sur réservation|à la demande|\bTAD\b/i)
  end

  # Median ride time in minutes of each wanted [route_id, board_stops, alight_stops] (raw GTFS ids; a stop is often two
  # platforms, one per direction) on the trips running in [from, to]: {wanted => minutes or nil}. A trip counts when it
  # passes one of the board stops, then one of the alight stops; without any, the trips the other way are read. A second reading of stop_times.txt, for the few lines
  # shown on the map.
  def ride_minutes(source, wanted, from:, to:)
    services = active_services(source, from, to)
    routes = wanted.map(&:first).to_set
    trips = {}
    each_row(source, "trips.txt") { |r| trips[r["trip_id"]] = r["route_id"] if routes.include?(r["route_id"]) && services.include?(r["service_id"]) }
    ends = wanted.flat_map { |_, a, b| a + b }.to_set
    seen = Hash.new { |h, k| h[k] = [] } # trip -> [[sequence, stop, seconds]]
    each_row(source, "stop_times.txt") do |r|
      next unless trips.key?(r["trip_id"]) && ends.include?(r["stop_id"])
      time = r["departure_time"].to_s.empty? ? r["arrival_time"] : r["departure_time"]
      next if time.to_s.empty?
      h, m, s = time.split(":").map(&:to_i)
      seen[r["trip_id"]] << [r["stop_sequence"].to_i, r["stop_id"], h * 3600 + m * 60 + s]
    end
    wanted.to_h do |w|
      route, *ends = w
      # the way there, else the way back (a stop served in one direction only)
      rides = [ends, ends.reverse].lazy.map do |board, alight|
        seen.filter_map do |trip, at|
          next unless trips[trip] == route
          at = at.sort
          a = at.find { |_, sid, _| board.include?(sid) } or next
          b = at.reverse.find { |seq, sid, _| alight.include?(sid) && seq > a[0] } or next
          (b[2] - a[2]) / 60.0
        end.sort
      end.find(&:any?) || []
      [w, rides.empty? ? nil : rides[rides.size / 2].round]
    end
  end

  # The way followed on the ground by each wanted [route_id, board_stops, alight_stops] (as in #ride_minutes), from
  # shapes.txt: {wanted => [[lon, lat], ...]}, without the lines whose feed draws no shape (Grésivaudan's N94). Among
  # the line's trips passing both ends, one in the right direction and with the fewest stops in between; its shape is
  # cut at the two stops. `at` gives a stop's [lat, lon] from its raw id.
  def ride_shapes(source, wanted, at:)
    routes = wanted.map(&:first).to_set
    trips = {}
    each_row(source, "trips.txt") { |r| trips[r["trip_id"]] = [r["route_id"], r["shape_id"], []] if routes.include?(r["route_id"]) && !r["shape_id"].to_s.empty? }
    return {} if trips.empty?
    each_row(source, "stop_times.txt") { |r| trips[r["trip_id"]]&.last&.push([r["stop_sequence"].to_i, r["stop_id"]]) }
    runs = trips.values.map { |route, shape, order| [route, shape, order.sort.map(&:last)] }.uniq
    picked = wanted.to_h do |w|
      route, board, alight = w
      best = runs.filter_map do |rt, shape, ids|
        next unless rt == route
        a, b = ids.index { |s| board.include?(s) }, ids.rindex { |s| alight.include?(s) }
        [[a < b ? 0 : 1, (b - a).abs], shape] if a && b && a != b
      end.min_by(&:first)
      [w, best&.last]
    end.compact
    points = Hash.new { |h, k| h[k] = [] }
    keep = picked.values.to_set
    each_row(source, "shapes.txt") { |r| points[r["shape_id"]] << [r["shape_pt_sequence"].to_i, r["shape_pt_lon"].to_f, r["shape_pt_lat"].to_f] if keep.include?(r["shape_id"]) }
    picked.filter_map do |w, shape|
      line = points[shape].sort_by(&:first).map { |x| x.drop(1) }
      next if line.size < 2
      a, b = [w[1], w[2]].map { |ids| lat, lon = at.call(ids.first); line.each_index.min_by { |i| distance_m(lat, lon, line[i][1], line[i][0]) } }
      next if a == b
      [w, a < b ? line[a..b] : line[b..a].reverse]
    end.to_h
  end

  # ---------- lines to draw ----------
  SIMPLIFY_DEG = 0.00012 # about 13 m: hairpins stay, a coach line of 30 km fits in a few hundred points

  # A [[lon, lat], ...] line without the points closer than `eps` degrees of latitude to it (Douglas-Peucker).
  def simplify(line, eps = SIMPLIFY_DEG)
    return line if line.size < 3
    keep = [0, line.size - 1].to_set
    todo = [[0, line.size - 1]]
    k = Math.cos(line[0][1] * Math::PI / 180)
    while (i, j = todo.pop)
      ax, ay = line[i]
      dx, dy = (line[j][0] - ax) * k, line[j][1] - ay
      len = dx * dx + dy * dy
      far, at = 0.0, nil
      (i + 1...j).each do |m|
        px, py = (line[m][0] - ax) * k, line[m][1] - ay
        t = len.zero? ? 0 : ((px * dx + py * dy) / len).clamp(0, 1)
        d = Math.hypot(px - t * dx, py - t * dy)
        far, at = d, m if d > far
      end
      next unless far > eps
      keep << at
      todo << [i, at] << [at, j]
    end
    keep.sort.map { |i| line[i] }
  end

  # A line as text, 5 decimals (Google's « encoded polyline »): 5 times shorter than JSON numbers.
  def encode_line(line)
    prev = [0, 0]
    line.flat_map do |lon, lat|
      now = [(lat * 1e5).round, (lon * 1e5).round]
      delta = now.zip(prev).map { |a, b| a - b }
      prev = now
      delta
    end.map do |v|
      v = v.negative? ? ~(v << 1) : v << 1
      out = +""
      while v >= 0x20
        out << ((0x20 | (v & 0x1f)) + 63).chr
        v >>= 5
      end
      out << (v + 63).chr
    end.join
  end

  # The stops of a feed served in [from, to], with their lines: {"stops" => [{id, name, lat, lon, rail, lines}],
  # "lines" => {route_id => {label, rail, stops}}}. Stops and lines get ids prefixed by `feed` (unique across feeds).
  # A line's "runs" are its distinct trips: {[stop ids in order] => departures in [from, to]}.
  def read_feed(source, feed:, from:, to:)
    services = service_days(source, from, to)
    return nil if services.empty?
    lines = {}
    each_row(source, "routes.txt") do |r|
      next if school?(r)
      lines[r["route_id"]] = { "label" => r["route_type"] == "7" ? "Funiculaire" : line_label(r["route_short_name"], r["route_long_name"]),
                               "rail" => RAIL_TYPES.include?(r["route_type"].to_i), "stops" => Set.new, "booking" => on_demand?(r), "ask" => Set.new }
    end
    trips = {}
    each_row(source, "trips.txt") { |r| trips[r["trip_id"]] = [r["route_id"], r["service_id"], []] if services.key?(r["service_id"]) && lines.key?(r["route_id"]) }
    each_row(source, "stop_times.txt") do |r|
      route, _, order = trips[r["trip_id"]]
      next unless route
      order << [r["stop_sequence"].to_i, r["stop_id"]]
      lines[route]["stops"] << r["stop_id"]
      lines[route]["ask"] << r["stop_id"] if r["drop_off_type"] == "2" # « phone the agency to arrange a drop off » there
    end
    lines.each_value { |l| l["runs"] = Hash.new(0) }
    trips.each_value { |route, sid, order| lines[route]["runs"][order.sort.map(&:last)] += services[sid].size if order.any? }
    lines.reject! { |_, l| l["stops"].empty? }
    # A line of a few days (ZOU's 50, from Marseille airport: 7 weekends of 15, no weekday but Fridays) would promise a
    # coach that is rarely there. A shuttle of the school holidays is kept: few weekends, but every day of several weeks
    # (La Grave's N5). Counted up to the feed's last day: some feeds publish a few weeks ahead only.
    all = services.values.reduce(Set.new, :|)
    ran = Hash.new { |h, k| h[k] = Set.new }
    trips.values.map { |route, sid, _| [route, sid] }.uniq.each { |route, sid| ran[route].merge(services[sid]) }
    lines.each do |rid, l|
      l["weekends"] = weekends(ran[rid]).size.to_f / weekends(all).size
      l["days"] = ran[rid].size.to_f / all.size
    end
    lines.reject! { |_, l| !l["rail"] && l["weekends"] < MIN_WEEKENDS && l["days"] < MIN_DAYS }
    by_stop = Hash.new { |h, k| h[k] = [] }
    lines.each { |rid, l| l["stops"].each { |s| by_stop[s] << rid } }
    stops = []
    each_row(source, "stops.txt") do |s|
      rids = by_stop[s["stop_id"]]
      next if rids.empty? || s["stop_lat"].to_s.empty?
      stops << { "id" => "#{feed}:#{s['stop_id']}", "name" => tidy(s["stop_name"]), "lat" => s["stop_lat"].to_f, "lon" => s["stop_lon"].to_f,
                 "rail" => rids.any? { |rid| lines[rid]["rail"] }, "lines" => rids.map { |rid| "#{feed}:#{rid}" } }
    end
    { "stops" => stops, "lines" => lines.to_h { |rid, l| ["#{feed}:#{rid}", { "label" => l["label"], "rail" => l["rail"], "weekends" => l["weekends"], "days" => l["days"], "booking" => l["booking"], "ask" => l["ask"].map { |s| "#{feed}:#{s}" }, "stops" => l["stops"].map { |s| "#{feed}:#{s}" },
                                                                             "runs" => l["runs"].to_h { |ids, n| [ids.map { |s| "#{feed}:#{s}" }, n] } }] } }
  end

  # The lines of LINES_FILE in the shape of #read_feed, one per line: [[data, kind, stale], ...]. stale: the season
  # written there ended before `from`.
  def lines_by_hand(lines, from)
    lines.map do |l|
      id = "manual:#{l['id']}"
      ends = %w[from to].map { |k| l[k].merge("id" => "#{id}-#{k}", "rail" => false, "lines" => [id], "by_hand" => true) }
      ids = ends.map { |s| s["id"] }
      line = { "label" => l["label"], "rail" => false, "booking" => false, "ask" => [], "stops" => ids, "runs" => { ids => 1, ids.reverse => 1 },
               "min" => l["min"], "line" => l["line"], "source" => l["source"] }
      [{ "stops" => ends, "lines" => { id => line } }, l["kind"], Date.parse(l["season"][1]) < from]
    end
  end

  # ---------- the network: every served stop of every feed, with a grid to find what is near ----------
  class Network
    attr_reader :stops, :lines

    CELL = 0.02 # degrees, ~2 km north-south

    def initialize
      @stops, @lines, @kind, @stale = {}, {}, {}, Set.new
      @grid = Hash.new { |h, k| h[k] = [] }
    end

    # Add a feed read by Transit.read_feed. kind: "car" / "navette" / "train"; stale: last winter's timetable.
    def add(data, kind:, stale: false)
      data["lines"].each do |id, l|
        @lines[id] = l
        @kind[id] = l["rail"] ? "train" : kind
        @stale << id if stale
      end
      data["stops"].each do |s|
        @stops[s["id"]] = s
        @grid[cell(s["lat"], s["lon"])] << s
      end
      self
    end

    def kind(line) = @kind[line]
    def stale?(line) = @stale.include?(line)

    def cell(lat, lon) = [(lat / CELL).floor, (lon / CELL).floor]

    # Served stops within `radius` metres of a point, nearest first: [[distance, stop]].
    def near(lat, lon, radius)
      n = (radius / 1500.0).ceil # cells are >= 1.5 km wide at these latitudes
      cy, cx = cell(lat, lon)
      found = []
      (cy - n..cy + n).each do |y|
        (cx - n..cx + n).each do |x|
          @grid.fetch([y, x], []).each do |s|
            d = Transit.distance_m(lat, lon, s["lat"], s["lon"])
            found << [d, s] if d <= radius
          end
        end
      end
      found.sort_by(&:first)
    end

    # The stops of `line` within `radius` metres of stop `id` (itself included): the platforms of both directions.
    def platforms(line, id, radius = CHANGE_M)
      s = @stops[id] or return [id]
      @lines[line]["stops"].select { |o| (t = @stops[o]) && Transit.distance_m(s["lat"], s["lon"], t["lat"], t["lon"]) <= radius }
    end

    def station_near(lat, lon, radius = STATION_NEAR_M) = near(lat, lon, radius).find { |_, s| s["rail"] }&.last

    # How many times this winter one trip of `line` links stops `a` and `b` (any platform of each), in its busier
    # direction: a stop may be served one way only, its twin of the other side being further than CHANGE_M (Le Lauzet,
    # Le Barattet). Serving both stops is not enough: Les Arcs' shuttle 2 climbs from the valley once a day and stops at
    # Arc 1600, its other trips going on to Arc 2000.
    def departures(line, a, b)
      (@departures ||= {})[[line, a, b]] ||= begin
        pa, pb = platforms(line, a).to_set, platforms(line, b).to_set
        [[pa, pb], [pb, pa]].map do |from, to|
          @lines[line]["runs"].sum { |ids, n| (i = ids.index { |s| from.include?(s) }) && ids.rindex { |s| to.include?(s) }.to_i > i ? n : 0 }
        end.max
      end
    end

    # Does a trip of `line` set people down at stop `to` (or its twin across the road) after `from`?
    def arrives?(line, from, to)
      pa, pb = platforms(line, from).to_set, platforms(line, to).to_set
      @lines[line]["runs"].any? { |ids, _| (i = ids.index { |s| pa.include?(s) }) && ids.rindex { |s| pb.include?(s) }.to_i > i }
    end

    # Where `line`, taken at `from`, sets people down for `stop`: that stop, or when it is served on the way back only
    # (Le Lauzet, whose two stops are 500 m apart), the nearest one to `toward` ([lat, lon]) served on the way there.
    def set_down(line, from, stop, toward)
      return stop if arrives?(line, from, stop["id"])
      @lines[line]["stops"].filter_map { |id| @stops[id] }
                           .select { |s| Transit.distance_m(s["lat"], s["lon"], stop["lat"], stop["lon"]) <= TWIN_M && arrives?(line, from, s["id"]) }
                           .min_by { |s| Transit.distance_m(s["lat"], s["lon"], *toward) } || stop
    end

    # The station from which `line` brings people to stop `to` (one of its stops within STATION_NEAR_M of a station):
    # [station, that stop], nil if none. When there are several, the one nearest to `toward` ([lat, lon]), taken at the
    # stop nearest to it.
    def station_of(line, toward, to)
      @station_of ||= {}
      found = @station_of[line] ||= @lines[line]["stops"].filter_map do |sid|
        s = @stops[sid] or next
        (st = station_near(s["lat"], s["lon"])) && [st, s]
      end
      found.select { |_, s| departures(line, s["id"], to).positive? }
           .min_by { |st, s| [Transit.distance_m(toward[0], toward[1], st["lat"], st["lon"]), Transit.distance_m(s["lat"], s["lon"], st["lat"], st["lon"])] }
    end

    # How to come from a station to `stop`: [station, [line, ...], [[board, alight], ...]] with one line (direct) or
    # two (one change, the first line going to the station), and the stop ids where each is taken and left; nil if no
    # station is reachable with at most one change. With a change, the pair of lines running most often (the number of
    # departures of the rarer one): the funicular to Arc 1600, not the 7:00 shuttle.
    def from_station(stop, toward)
      coach = stop["lines"].reject { |l| @lines[l]["rail"] }
      coach.each { |l| (st, b = station_of(l, toward, stop["id"])) and return [st, [l], [[b["id"], stop["id"]]]] }
      best, most = nil, 0
      coach.each do |l|
        @lines[l]["stops"].each do |sid|
          s = @stops[sid] or next
          n = departures(l, sid, stop["id"])
          next unless n > most
          near(s["lat"], s["lon"], CHANGE_M).each do |_, t|
            (t["lines"] - coach).each do |l2|
              next if @lines[l2]["rail"]
              st, b = station_of(l2, toward, t["id"])
              next unless st
              often = [n, departures(l2, b["id"], t["id"])].min
              best, most = [st, [l2, l], [[b["id"], t["id"]], [sid, stop["id"]]]], often if often > most
            end
          end
        end
      end
      best
    end

    # The nearest station to a point within `radius` metres.
    def nearest_station(lat, lon) = nearest_stations(lat, lon).first

    # The nearest station, and the next ones not much farther (at most STATIONS_COMPARED): as the crow flies, a pass may
    # hide that the road goes by the second one.
    def nearest_stations(lat, lon, radius = 60_000)
      found = near(lat, lon, radius).select { |_, s| s["rail"] }
      return [] if found.empty?
      found.take_while { |d, _| d <= found[0][0] * STATION_DETOUR }.map(&:last).each_with_object([]) do |s, kept|
        kept << s if kept.none? { |k| Transit.distance_m(k["lat"], k["lon"], s["lat"], s["lon"]) < 500 } # its platforms, or another feed's
      end.first(STATIONS_COMPARED)
    end
  end

  # ---------- departures ----------
  # The departures worth looking at: the main one (most topos) and those with at least MIN_TOPO_SHARE of its topos.
  # Camptocamp's access points have no topo count: all are kept.
  def eligible(departures)
    top = departures.map { |d| d["topos"].to_i }.max.to_i
    return departures if top.zero?
    departures.select { |d| d["topos"].to_i >= top * MIN_TOPO_SHARE }
  end

  # The departures (ids) of the « Parking : » line of a refuge's Skitour page.
  def skitour_parking_ids(html)
    html[%r{<strong>\s*Parking\s*:\s*</strong>(.*?)</p>}m, 1].to_s.scan(%r{href="/departs/(\d+)}).flatten.uniq
  end

  # ---------- IGN ----------
  IGN_ROUTE = "https://data.geopf.fr/navigation/itineraire"
  IGN_ALTI = "https://data.geopf.fr/altimetrie/1.0/calcul/alti/rest/elevation.json"
  IGN_REVERSE = "https://data.geopf.fr/geocodage/reverse"

  def ign_json(url)
    Couchette.with_retries(3) { Couchette.polite(url) { JSON.parse(Couchette.utf8(Couchette.fetch(url, nil, Couchette::HEADERS, 20)[1])) } }
  end

  # IGN route from a to b ([lat, lon]): {"m", "min", "line" => [[lon, lat], ...]}. profile pedestrian / car,
  # optimization shortest / fastest.
  def ign_route(a, b, profile, optimization)
    q = URI.encode_www_form("resource" => "bdtopo-osrm", "profile" => profile, "optimization" => optimization,
                            "start" => format("%.6f,%.6f", a[1], a[0]), "end" => format("%.6f,%.6f", b[1], b[0]),
                            "geometryFormat" => "geojson", "getSteps" => "false")
    r = ign_json("#{IGN_ROUTE}?#{q}")
    { "m" => r["distance"].to_f.round, "min" => (r["duration"].to_f / 60).round, "line" => r["geometry"]["coordinates"] }
  end

  # The commune of a point (IGN reverse geocoding, nearest address within 1 km), nil if none (abroad).
  def commune(lat, lon)
    q = URI.encode_www_form("lon" => format("%.6f", lon), "lat" => format("%.6f", lat), "index" => "address", "limit" => "1")
    f = ign_json("#{IGN_REVERSE}?#{q}").fetch("features", []).first
    f && f.dig("properties", "distance").to_f <= 1000 ? f.dig("properties", "city") : nil
  end

  # A stop's name with its commune in front (« Champagny-en-Vanoise, Office du Tourisme »), unless the name already
  # holds it (« Domène, Domène Mairie », « Gare de Bourg-Saint-Maurice ») or the commune is unknown.
  def with_commune(name, commune)
    key = ->(s) { s.to_s.unicode_normalize(:nfkd).gsub(/\p{Mn}/, "").downcase.gsub(/[^a-z0-9]+/, " ").strip }
    return name if commune.to_s.empty? || key[name].include?(key[commune])
    "#{commune}, #{name}"
  end

  # Ground altitude along a line (at most ~150 points, 100 per request), from the RGE ALTI.
  def ign_altitudes(line) = ign_points(line).map(&:last)

  # The line's sampled points with their altitude: [[lon, lat, z], ...].
  def ign_points(line)
    step = [1, line.size / 150].max
    pts = line.each_slice(step).map(&:first)
    pts << line.last unless pts.last == line.last
    pts.zip(ign_z(pts)).map { |(lon, lat), z| [lon, lat, z] }
  end

  def ign_z(pts)
    pts.each_slice(100).flat_map do |chunk|
      q = URI.encode_www_form("lon" => chunk.map { |p| format("%.6f", p[0]) }.join("|"), "lat" => chunk.map { |p| format("%.6f", p[1]) }.join("|"),
                              "resource" => "ign_rge_alti_wld", "zonly" => "true")
      ign_json("#{IGN_ALTI}?#{q}")["elevations"].map(&:to_f)
    end
  end

  # Climb and descent of a profile, ignoring wiggles under `threshold` metres (noise of the elevation model).
  def gain(z, threshold = 3)
    up = down = 0.0
    ref = z.first
    z.drop(1).each do |v|
      if v - ref >= threshold then up += v - ref; ref = v
      elsif ref - v >= threshold then down += ref - v; ref = v
      end
    end
    [up.round, down.round]
  end

  # Walk from a to b: {"m", "up", "down"}.
  def walk(a, b)
    r = ign_route(a, b, "pedestrian", "shortest")
    up, down = gain(ign_altitudes(r["line"]))
    { "m" => r["m"], "up" => up, "down" => down }
  end

  # Road from a station to a departure: taxi / hitchhiking (fastest car route: distance, minutes), and bike (the
  # shortest car route, with its D+, D- and profile; the IGN has no bike profile).
  def road(a, b)
    fast = ign_route(a, b, "car", "fastest")
    short = ign_route(a, b, "car", "shortest")
    pts = ign_points(short["line"])
    up, down = gain(pts.map(&:last))
    { "m" => fast["m"], "min" => fast["min"], "bike" => { "m" => short["m"], "up" => up, "down" => down, "profile" => profile(pts) } }
  end

  PROFILE_POINTS = 40

  # A profile to draw: about PROFILE_POINTS [km (one decimal), altitude (m)] pairs, evenly spaced along the way.
  def profile(pts)
    at = [0.0]
    pts.each_cons(2) { |(x1, y1, _), (x2, y2, _)| at << at.last + distance_m(y1, x1, y2, x2) }
    total = at.last
    return [] if total.zero?
    j = 0
    (0..PROFILE_POINTS).map do |i|
      d = total * i / PROFILE_POINTS
      j += 1 while j < at.size - 2 && at[j + 1] < d
      f = at[j + 1] == at[j] ? 0 : (d - at[j]) / (at[j + 1] - at[j])
      [(d / 1000).round(1), (pts[j][2] + f.clamp(0, 1) * (pts[j + 1][2] - pts[j][2])).round]
    end
  end

  # Walk and road results kept in a JSON file between runs (cache/ign.json), keyed by profile and both ends: a rerun
  # after an IGN outage only asks for what is missing. Thread-safe; saved by #save.
  class IgnCache
    def initialize(path)
      @path, @lock = path, Mutex.new
      @data = File.exist?(path) ? JSON.parse(File.read(path)) : {}
    end

    def fetch(kind, a, b)
      key = format("%s %.5f,%.5f %.5f,%.5f", kind, *a, *b)
      hit = @lock.synchronize { @data[key] }
      return hit if hit
      value = yield
      @lock.synchronize { @data[key] = value }
      value
    end

    def walker = ->(a, b) { fetch("walk", a, b) { Transit.walk(a, b) } }
    def roader = ->(a, b) { fetch("road2", a, b) { Transit.road(a, b) } } # road2: with the bike profile
    # an IGN route's line, encoded (Transit.encode_line): profile and optimization as in Transit.ign_route
    def line(a, b, profile, optimization)
      fetch("line #{profile} #{optimization}", a, b) { Transit.encode_line(Transit.simplify(Transit.ign_route(a, b, profile, optimization)["line"])) }
    end
    def namer = ->(lat, lon) { fetch("commune", [lat, lon], [0, 0]) { Transit.commune(lat, lon) } }

    def save
      @lock.synchronize { File.write(@path, JSON.generate(@data)) }
    end
  end

  # ---------- one hut ----------
  # How to reach a hut without a car, from its departures and the network: the hash written to hut_transit.json, or
  # nil. `walker` / `roader` / `namer` stand for Transit.walk / Transit.road / Transit.commune (tests pass fakes; without
  # a namer, stop names stay as the feeds write them).
  def plan(departures, net, walker: method(:walk), roader: method(:road), namer: nil)
    place = ->(s) { namer ? with_commune(s["name"], namer.call(s["lat"], s["lon"])) : s["name"] }
    return nil if departures.nil? || departures.empty?
    main = departures.max_by { |d| d["topos"].to_i }
    count = departures.size
    cands = eligible(departures).filter_map do |d|
      near = net.near(d["lat"], d["lon"], STOP_MAX_M)
      d_, s = near.first
      next unless s
      rail = near.find { |_, x| x["rail"] } # a station next to the departure beats a shuttle stop in front of it
      d_, s = rail if rail && rail[0] <= d_ + STATION_EDGE_M
      [s["by_hand"] && d_ <= BY_HAND_NEAR_M ? 0 : d_, d, s]
    end.sort_by { |d_, d, _| [d_, -d["topos"].to_i] }
    cands.each do |d_, dep, stop|
      unless stop["rail"]
        station, lines, boards = net.from_station(stop, [dep["lat"], dep["lon"]])
        if boards
          stop = net.set_down(lines.last, boards.last[0], stop, [dep["lat"], dep["lon"]])
          boards = [*boards[0..-2], [boards.last[0], stop["id"]]]
        end
      end
      w = d_.zero? && stop["by_hand"] ? { "m" => 0, "up" => 0, "down" => 0 } : walker.call([stop["lat"], stop["lon"]], [dep["lat"], dep["lon"]])
      next if w["m"] > WALK_MAX_M
      # "at": the ends' [lat, lon], read by bin/refresh-transit for the lines to draw, then dropped
      out = { "dep" => dep_info(dep, main, count), "stop" => stop["name"], "walk" => w, "at" => { "stop" => pos(stop), "dep" => pos(dep) } }
      if stop["rail"]
        out.merge!("mode" => "train", "station" => stop["name"], "legs" => [])
        out["at"]["station"] = pos(stop)
      else
        line = lines&.last || stop["lines"].find { |l| !net.lines[l]["rail"] }
        legs = (lines || [line]).each_with_index.map do |l, i|
          info = net.lines[l]
          leg = { "line" => info["label"], "kind" => net.kind(l), "booking" => info["booking"] || nil, "min" => info["min"], "source" => info["source"] }.compact
          leg["to"] = place[net.stops[boards[i][1]]] if boards
          # [line, board platforms, alight platforms]: read by bin/refresh-transit for the ride time, then dropped
          leg["ride"] = [l, net.platforms(l, boards[i][0]), net.platforms(l, boards[i][1])] if boards
          leg
        end
        last = net.lines[(lines || [line]).last]
        legs.last["booking"] = true if last["ask"]&.include?(stop["id"])
        legs.last["to"] = place[stop]
        out.merge!("mode" => "bus", "legs" => legs)
        out["station"] = station["name"] if station
        out["stale"] = true if (lines || [line]).any? { |l| net.stale?(l) }
        st, r = by_road(station ? [station] : net.nearest_stations(dep["lat"], dep["lon"]), dep, roader)
        if st
          out["at"]["station"] = pos(st)
          out["road"] = r.merge("from" => st["name"]) if r["m"].between?(ROAD_MIN_M, 60_000) && drivable?(r, dep)
        end
      end
      return out
    end
    # no coach: the nearest station, then the road to the main departure
    st = net.nearest_station(main["lat"], main["lon"]) or return nil
    if distance_m(st["lat"], st["lon"], main["lat"], main["lon"]) < ROAD_MIN_M # the station is a walk away
      w = walker.call([st["lat"], st["lon"]], [main["lat"], main["lon"]])
      return { "mode" => "train", "dep" => dep_info(main, main, count), "stop" => st["name"], "station" => st["name"], "walk" => w, "legs" => [], "at" => { "station" => pos(st), "stop" => pos(st), "dep" => pos(main) } } if w["m"] <= WALK_MAX_M
    end
    st, r = by_road(net.nearest_stations(main["lat"], main["lon"]), main, roader)
    return nil unless r["m"].between?(ROAD_MIN_M, ROAD_MAX_M) && drivable?(r, main) # under: the road stops short of the departure (Montenvers, by rack railway)
    { "mode" => "road", "dep" => dep_info(main, main, count), "station" => st["name"], "road" => r.merge("from" => st["name"]), "at" => { "station" => pos(st), "dep" => pos(main) } }
  end

  # The IGN takes the nearest road to a point whatever its height: false when the way climbs like a cable car,
  # or stops far under the departure.
  def drivable?(road, dep)
    pts = road.dig("bike", "profile") || []
    return false if pts.any? && dep["ele"] && dep["ele"] - pts.last[1] > ROAD_BELOW_M
    pts.each_with_index.none? do |(km, z), i|
      far, up = pts[i + 1..].find { |k, _| k >= km + 1 }
      far && (up - z) / ((far - km) * 1000.0) > ROAD_STEEP
    end
  end

  # [station, road] of the shortest road to the departure, nil without a station.
  def by_road(stations, dep, roader)
    stations.map { |s| [s, roader.call([s["lat"], s["lon"]], [dep["lat"], dep["lon"]])] }.min_by { |_, r| r["m"] }
  end

  def pos(place) = [place["lat"], place["lon"]]

  # #plan, with "others": the hut's other departures, each with its own way there (#plan as if it were the only
  # departure: {"dep" => {name, ele}, mode, ...}), or only {"dep"} when none reaches it. Shown in the detail, where a
  # click shows that departure's way instead.
  # `fallback` (Camptocamp's access points of a hut that Skitour knows) is tried only when no departure gives a way;
  # the unreachable departures then stay in "others".
  def plan_all(departures, net, fallback: nil, **ways)
    out = plan(departures, net, **ways)
    if out.nil? && fallback&.any?
      out = plan(fallback, net, **ways) or return nil
      departures = fallback + departures
    end
    return nil unless out
    others = departures.reject { |d| d["name"] == out["dep"]["name"] }.uniq { |d| d["name"] }.map do |d|
      q = plan([d], net, **ways) || {}
      q.merge("dep" => { "name" => d["name"], "ele" => d["ele"] }.compact)
    end
    others.any? ? out.merge("others" => others) : out
  end

  def dep_info(dep, main, count)
    { "name" => dep["name"], "ele" => dep["ele"], "topos" => dep["topos"], "main" => dep.equal?(main), "count" => count, "source" => dep["source"] }.compact
  end
end
