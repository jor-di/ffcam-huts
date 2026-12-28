# Hut data shaped for the map (used by bin/build-site): FFCAM winter rooms folded into their
# guarded hut.

require "json"
require_relative "couchette"

module MapData
  module_function

  BOOKING_LINKS_FILE = File.join(Couchette::MANUAL_DIR, "booking_links.json")
  TYPE_OVERRIDES_FILE = File.join(Couchette::MANUAL_DIR, "type_overrides.json")
  FREE_ACCESS_FILE = File.join(Couchette::MANUAL_DIR, "free_access_huts.json")
  TRANSIT_FILE = File.join(Couchette::CATALOG_DIR, "hut_transit.json")
  ROUTES_FILE = File.join(Couchette::CATALOG_DIR, "hut_routes.json")
  RAIL_FILE = File.join(Couchette::CATALOG_DIR, "rail_lines.json")

  # The hut's FFCAM site; else its OSM website (only FFCAM ones for FFCAM huts: OSM may list other
  # sites). The `hut_url` column of the availability CSV.
  def hut_url(hut, osm_website)
    return hut["site"] if Py.truthy?(hut["site"])
    return osm_website if Py.truthy?(osm_website) && (osm_website.include?(".ffcam.fr") || hut.fetch("portal", "FFCAM") != "FFCAM")
    nil
  end

  # Chambéry (station): the usual way into the Alps, the list is sorted by distance from there.
  CHAMBERY = [45.5708, 5.9198].freeze

  # Straight-line (great-circle) distance in km from Chambéry, to 0.1 km.
  def km_from_chambery(lat, lon)
    r = Math::PI / 180
    lat0, lon0 = CHAMBERY
    a = Math.sin((lat - lat0) * r / 2)**2 + Math.cos(lat0 * r) * Math.cos(lat * r) * Math.sin((lon - lon0) * r / 2)**2
    (2 * 6371 * Math.asin(Math.sqrt(a))).round(1)
  end

  # Hand-kept card links (catalog/manual/booking_links.json): {hut id => {"site", "booking"}}.
  def load_booking_links(file = BOOKING_LINKS_FILE)
    File.exist?(file) ? JSON.parse(File.read(file, encoding: "UTF-8"))["huts"] : {}
  end

  # Type shown on the map when the portal's is wrong (catalog/manual/type_overrides.json): {id => {"type"}}.
  # Applied after the links and the winter-room merge, which keep reading the portal's type.
  def override_types(huts, file = TYPE_OVERRIDES_FILE)
    overrides = File.exist?(file) ? JSON.parse(File.read(file, encoding: "UTF-8"))["huts"] : {}
    overrides.each { |id, o| huts[id]["type"] = o.fetch("type") if huts.key?(id) }
    huts
  end

  # FFCAM refuges whose winter room is open without booking (catalog/manual/free_access_huts.json): "freeAccess" =>
  # true, and "freeBeds" => its beds when known. The map shows their nights without data « Non gardé · Accès libre ».
  def mark_free_access(huts, file = FREE_ACCESS_FILE)
    listed = File.exist?(file) ? JSON.parse(File.read(file, encoding: "UTF-8"))["huts"] : {}
    listed.each do |id, o|
      next unless huts.key?(id)
      huts[id]["freeAccess"] = true
      huts[id]["freeBeds"] = o["beds"] if o["beds"]
    end
    huts
  end

  # « Y aller sans voiture » (catalog/hut_transit.json, bin/refresh-transit): "transit" on each hut that has one, the
  # guarded hut's entry or else its winter room's (winterId). No file: nothing added. Run after merge_winter_rooms.
  def attach_transit(huts, file = TRANSIT_FILE)
    return huts unless File.exist?(file)
    data = JSON.parse(File.read(file, encoding: "UTF-8"))
    by_id = data.fetch("huts", {})
    huts.each_value do |h|
      t = by_id[h["id"]] || (h["winterId"] && by_id[h["winterId"]])
      h["transit"] = t if t
    end
    huts
  end

  # Booking form of the FFCAM centrale with the hut already chosen (works for every centrale id;
  # plain page, made to sit in an iframe): last resort for centrale huts without a booking page.
  def centrale_link(id, portal)
    origin = portal == "FFCAM" ? "" : "&apporigin=#{portal}"
    "https://centrale.ffcam.fr/index.php?structure=#{id}&mode=FORM&_lang=FR&init=1#{origin}"
  end

  # The two links of a hut's card: [site, booking]. catalog/manual/booking_links.json first, then:
  #   site     the hut's own website: `website` (catalog/manual/manual_huts.json), else the map URL (FFCAM site,
  #            Open System site, OSM website) unless it is a booking tool (refuge-pro.com).
  #   booking  <name>.ffcam.fr/reservation.html (centrale widget with the hut already chosen),
  #            reservation-hg.html for a « Non Gardé » winter room (same site as its guarded hut);
  #            the Refuge Pro calendar / WP Booking System page / booking page of a DISPO hut (catalog/huts.json `site`); the Open
  #            System site (its widget is on the home page); none for huts only bookable by
  #            phone / mail; else the centrale deep link.
  def links(hut, url, overrides = {})
    portal = hut.fetch("portal", "FFCAM")
    own = overrides.fetch(hut["id"], {})
    site = own["site"] || hut["website"] || (url unless url.to_s.include?("refuge-pro.com"))
    booking = own["booking"] ||
      if site.to_s.include?(".ffcam.fr")
        site.sub(%r{/?\z}, "/") + (hut["type"] == "refuge_non_garde" ? "reservation-hg.html" : "reservation.html")
      elsif %w[REFUGEPRO WPBS DISPO OPENSYSTEM].include?(portal) then hut["site"]
      elsif portal == "MANUAL" then nil
      else centrale_link(hut["id"], portal)
      end
    [site, booking]
  end

  # The centrale gives no real capacity: its totalAvailability follows the free beds (equal to them for
  # 3 309 of 4 280 open nights on 02/12/2026: Trois-Fours 35/35, then 6/6, then 37/37; elsewhere free + a few
  # beds held back). Drop it for every centrale hut, guarded or not: the map then shows « N pl. » like for
  # Open System huts rather than a false « N / N ». Refuge Pro's capacity is real (Laval: 38 every night) and stays.
  CENTRALE_PORTALS = %w[FFCAM VANOISE NEOUVIELLE BOREON].freeze
  def drop_centrale_capacity(huts)
    huts.each_value do |h|
      next unless CENTRALE_PORTALS.include?(h["portal"])
      h["nights"].each_value { |n| n["capacity"] = nil }
    end
    huts
  end

  # One marker per building: the FFCAM « X Non Gardé » entries (winter room, booked under their own
  # id) are folded into their guarded hut (same Couchette.norm name): each night of the guarded hut gets
  # a "winter" object, the map shows it when the guarded part is closed. Without a guarded
  # sibling in the list (Goûter, Tête Rousse…), a winter room stays a hut of its own.
  def merge_winter_rooms(huts)
    guarded = huts.values.reject { |h| h["type"] == "refuge_non_garde" }.group_by { |h| Couchette.norm(h["name"]) }
    huts.values.select { |h| h["type"] == "refuge_non_garde" }.each do |w|
      g = guarded[Couchette.norm(w["name"])]&.first or next
      w["nights"].each { |d, n| (g["nights"][d] ||= {})["winter"] = n }
      g["winterId"] = w["id"]
      g["winterBooking"] = w["booking"] if w["booking"]
      huts.delete(w["id"])
    end
    huts
  end

  # How the free beds of each night shown on the map moved over the last `days` days, from the
  # history (history/availability_YYYY-MM.csv, one row per change): {hut_id => {date => [[minute, beds], ...]}}.
  # minute: minutes since the start of the window (fetched_at - days); the first point is the night's state at that
  # start (minute 0), or its first row if it entered the fetched window later. beds: free beds, nil when unknown
  # (bookable « sur demande »), -1 when closed. Naive local times: a DST change shifts a point by an hour, harmless here.
  def night_history(history_dir, keys, fetched_at, days = 14)
    return {} if fetched_at.nil? || keys.empty?
    minute = ->(s) { y, mo, d, h, mi, se = s.scan(/\d+/).map(&:to_i); Time.utc(y, mo, d, h, mi, se || 0).to_i / 60 }
    stop = minute.(fetched_at)
    start = stop - days * 24 * 60
    out = {}
    # every file, not just from the window's month: a row is written only on a change, so the state at the window's
    # start can sit in any earlier month (a night unchanged since November, seen from mid-December)
    Dir[File.join(history_dir, "availability_*.csv")].sort.each do |f|
      Py.csv_dicts(File.read(f, encoding: "UTF-8")).each do |r|
        next unless keys.include?([r["hut_id"], r["date"]])
        m = minute.(r["fetched_at"])
        next if m > stop
        beds = r["opening"] == "CLOSE" ? -1 : (r["free_beds"].to_s.empty? ? nil : Integer(r["free_beds"], 10))
        pts = (out[r["hut_id"]] ||= {})[r["date"]] ||= []
        if m <= start then pts.replace([[0, beds]]) # state at the window's start: the last row before it
        elsif pts.last&.last != beds then pts << [m - start, beds]
        end
      end
    end
    out
  end

  # The highest free beds ever recorded for each night (every history file, so before the curve's window too), up to
  # fetched_at: {hut_id => {date => beds}}. Sets the top of the night's curve, so that a night that started full
  # 14 days ago still shows how many beds it once had. Nights never open with a known count are left out.
  def night_peaks(history_dir, keys, fetched_at)
    return {} if fetched_at.nil? || keys.empty?
    out = {}
    Dir[File.join(history_dir, "availability_*.csv")].sort.each do |f|
      Py.csv_dicts(File.read(f, encoding: "UTF-8")).each do |r|
        next unless keys.include?([r["hut_id"], r["date"]])
        next if r["opening"] == "CLOSE" || r["free_beds"].to_s.empty? || r["fetched_at"] > fetched_at
        beds = Integer(r["free_beds"], 10)
        h = out[r["hut_id"]] ||= {}
        h[r["date"]] = beds if beds > (h[r["date"]] || -1)
      end
    end
    out
  end
end
