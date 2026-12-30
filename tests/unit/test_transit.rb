require_relative "test_helper"
require File.join(LIB, "transit")

# lib/transit.rb (« Y aller sans voiture »): GTFS reading, winter service, station connections, choice of departure.
class TestTransit < Minitest::Test
  WINTER = [Date.new(2026, 12, 15), Date.new(2027, 4, 15)].freeze

  # A tiny network written as GTFS text files: a station (Saint-Jean), coach S32 from its gare routière to Saint-Sorlin,
  # coach S82 from the station to Val d'Isère, the Train rouge shuttle from there to Le Fornet, and a summer-only line.
  def gtfs(dir)
    files = {
      "calendar.txt" => <<~CSV,
        service_id,monday,tuesday,wednesday,thursday,friday,saturday,sunday,start_date,end_date
        WIN,1,1,1,1,1,1,1,20261201,20270420
        SUM,1,1,1,1,1,1,1,20270701,20270831
        GONE,0,0,0,0,0,1,0,20261201,20261231
      CSV
      "calendar_dates.txt" => <<~CSV,
        service_id,date,exception_type
        GONE,20261219,2
        GONE,20261226,2
      CSV
      "routes.txt" => <<~CSV,
        route_id,route_short_name,route_long_name,route_type,network_id
        TER,,Chambéry - Modane,2,
        S32,S32,"SAINT JEAN DE MAURIENNE Gare routiere - SAINT SORLIN, L'Oree",3,
        S82,S82,BOURG SAINT MAURICE - VAL D'ISERE,3,
        RT,RT,Direction Le Fornet : Train rouge,3,
        T77,T77,BOURG D'OISANS - LA BERARDE,3,
        SAT,SAT,Samedis de décembre,3,
        322,322,322,3,SCOL
        58,58,REVEL Village / DOMÈNE Les Arnauds,3,FLEXO
      CSV
      "trips.txt" => <<~CSV,
        route_id,service_id,trip_id
        TER,WIN,t1
        S32,WIN,t2
        S82,WIN,t3
        RT,WIN,t4
        T77,SUM,t5
        SAT,GONE,t6
        322,WIN,t7
        58,WIN,t8
      CSV
      "stop_times.txt" => <<~CSV,
        trip_id,arrival_time,departure_time,stop_id,stop_sequence
        t1,08:00:00,08:00:00,STJ,1
        t1,08:30:00,08:30:00,BSM,2
        t2,09:00:00,09:00:00,GR,1
        t2,10:00:00,10:00:00,ORE,2
        t3,09:00:00,09:00:00,BSMGR,1
        t3,10:00:00,10:00:00,VDI,2
        t4,10:10:00,10:10:00,VDI2,1
        t4,10:20:00,10:20:00,FOR,2
        t5,09:00:00,09:00:00,BER,1
        t6,09:00:00,09:00:00,SATS,1
        t7,07:10:00,07:10:00,PRA,1
        t8,08:09:00,08:09:00,GEY,1
      CSV
      "stops.txt" => <<~CSV,
        stop_id,stop_name,stop_lat,stop_lon
        STJ,Saint-Jean-de-Maurienne,45.2760,6.3460
        BSM,Bourg-Saint-Maurice,45.6180,6.7700
        GR,Gare routière,45.2768,6.3468
        ORE,L'Orée des Pistes,45.2200,6.2300
        BSMGR,Gare Routière,45.6185,6.7705
        VDI,Val d'Isère Gare routière,45.4480,6.9800
        VDI2,Gare routière – Funival,45.4481,6.9801
        FOR,Téléphérique du Fornet,45.4250,7.0150
        BER,La Bérarde,44.9340,6.2930
        SATS,Arrêt du samedi,45.5000,6.5000
        PRA,Prabert,45.2518,5.9700
        GEY,Le Geymond,45.1900,5.9000
      CSV
    }
    files.each { |name, body| File.write(File.join(dir, name), body) }
    dir
  end

  def network(dir)
    data = Transit.read_feed(gtfs(dir), feed: "f", from: WINTER[0], to: WINTER[1])
    Transit::Network.new.add(data, kind: "car")
  end

  def test_winter_window
    assert_equal [Date.new(2026, 12, 15), Date.new(2027, 4, 15)], Transit.winter_window(Date.new(2026, 12, 13))
    assert_equal [Date.new(2027, 1, 4), Date.new(2027, 4, 15)], Transit.winter_window(Date.new(2027, 1, 4))
    assert_equal [Date.new(2027, 12, 15), Date.new(2028, 4, 15)], Transit.winter_window(Date.new(2027, 8, 1))
  end

  def test_line_label
    assert_equal "S32", Transit.line_label("S32", "SAINT JEAN - SAINT SORLIN")
    assert_equal "55", Transit.line_label("55", "BRIANCON - GRENOBLE")
    assert_equal "Train rouge", Transit.line_label("RT", "Direction Le Fornet : Train rouge")
    assert_equal "Navette Bagnères / La Mongie", Transit.line_label("", "Navette Bagnères / La Mongie")
    assert_equal "7", Transit.line_label("LIGNE 7", "LIGNE 7 BRIANCON <> NEVACHE")
    assert_equal "Navette Arvieux", Transit.line_label("Arvieux", "Navette hivernale station")
    assert_equal "Montgenèvre Front de Neige N1", Transit.line_label("MTG FRONT NEIGE N1", "MONTGENÈVRE FRONT DE NEIGE N1")
  end

  def test_tidy
    assert_equal "Nevache - Ville Haute - OT", Transit.tidy("NEVACHE- VILLE HAUTE- OT")
    assert_equal "Les Houches - Gare SNCF", Transit.tidy("LES HOUCHES - GARE SNCF")
    assert_equal "L'Orée des Pistes", Transit.tidy("L'ORÉE DES PISTES")
    assert_equal "Val d'Isère", Transit.tidy("Val d'Isère")
    assert_equal "Le Bourget Mairie", Transit.tidy("LE BOURGET Mairie")
    assert_equal "Luz-Saint-Sauveur - Place 8 Mai 1945", Transit.tidy("LUZ-SAINT-SAUVEUR - Place 8 Mai 1945")
    assert_equal "Saint-Girons - PEM (ancienne Gare)", Transit.tidy("SAINT-GIRONS - PEM (ancienne Gare)")
    assert_equal "Le Lauzet", Transit.tidy("Le Lauzet (Direction Briançon)")
  end

  def test_active_services_and_winter_stops
    Dir.mktmpdir do |dir|
      gtfs(dir)
      # GONE runs on the saturdays of December but its two days in the window are removed by calendar_dates
      assert_equal Set["WIN"], Transit.active_services(dir, *WINTER)
      data = Transit.read_feed(dir, feed: "f", from: WINTER[0], to: WINTER[1])
      names = data["stops"].map { |s| s["name"] }
      refute_includes names, "La Bérarde", "summer-only line"
      refute_includes names, "Arrêt du samedi"
      refute_includes names, "Prabert", "only a school line (network_id SCOL) stops there"
      assert data["stops"].find { |s| s["name"] == "Saint-Jean-de-Maurienne" }["rail"]
      refute data["stops"].find { |s| s["name"] == "L'Orée des Pistes" }["rail"]
      assert data["lines"]["f:58"]["booking"], "Flexo: on demand"
      refute data["lines"]["f:S32"]["booking"]
      assert_nil Transit.read_feed(dir, feed: "f", from: Date.new(2027, 5, 1), to: Date.new(2027, 6, 1)), "no service: nil"
    end
  end

  def test_station_direct_and_with_a_change
    Dir.mktmpdir do |dir|
      net = network(dir)
      ore = net.stops["f:ORE"]
      station, lines = net.from_station(ore, [45.22, 6.23])
      assert_equal "Saint-Jean-de-Maurienne", station["name"]
      assert_equal ["f:S32"], lines
      station, lines = net.from_station(net.stops["f:FOR"], [45.425, 7.015])
      assert_equal "Bourg-Saint-Maurice", station["name"]
      assert_equal ["f:S82", "f:RT"], lines, "S82 to Val d'Isère, then the Train rouge"
    end
  end

  def test_ride_minutes
    Dir.mktmpdir do |dir|
      gtfs(dir)
      want = [["S32", %w[GR GR2], ["ORE"]], ["S82", ["VDI"], ["BSMGR"]]]
      assert_equal({ want[0] => 60, want[1] => 60 }, Transit.ride_minutes(dir, want, from: WINTER[0], to: WINTER[1]),
                   "S32: 09:00 → 10:00; S82 only runs from Bourg to Val d'Isère in this feed: the time of that way")
      none = ["S82", ["ORE"], ["BSMGR"]]
      assert_equal({ none => nil }, Transit.ride_minutes(dir, [none], from: WINTER[0], to: WINTER[1]), "no trip links them")
    end
  end

  def test_with_commune
    assert_equal "Champagny-en-Vanoise, Office du Tourisme", Transit.with_commune("Office du Tourisme", "Champagny-en-Vanoise")
    assert_equal "Domène, Domène Mairie", Transit.with_commune("Domène, Domène Mairie", "Domène")
    assert_equal "Val d'Isère Gare routière", Transit.with_commune("Val d'Isère Gare routière", "Val-d'Isère"), "accents, hyphens and case ignored"
    assert_equal "L'Orée des Pistes", Transit.with_commune("L'Orée des Pistes", nil), "abroad: no commune"
  end

  def test_plan_names_the_commune_of_the_stops
    Dir.mktmpdir do |dir|
      namer = ->(lat, _lon) { lat > 45.4 ? "Val-d'Isère" : "Saint-Sorlin-d'Arves" }
      p = Transit.plan([{ "name" => "Le Fornet", "lat" => 45.4251, "lon" => 7.0151, "topos" => 4 }], network(dir), walker: WALK, roader: ROAD, namer: namer)
      assert_equal ["Val d'Isère Gare routière", "Val-d'Isère, Téléphérique du Fornet"], p["legs"].map { |l| l["to"] }
    end
  end

  def test_profile_is_evenly_spaced
    pts = [[6.0, 45.0, 500.0], [6.0, 45.009, 600.0], [6.0, 45.018, 1000.0]] # two ~1 km steps north
    prof = Transit.profile(pts)
    assert_equal Transit::PROFILE_POINTS + 1, prof.size
    assert_equal [0.0, 500], prof.first
    assert_equal [2.0, 1000], prof.last
    assert_equal 600, prof[Transit::PROFILE_POINTS / 2][1], "halfway: the middle point"
    assert_equal [], Transit.profile([[6.0, 45.0, 500.0]])
  end

  def test_plan_all_gives_each_other_departure_its_way
    Dir.mktmpdir do |dir|
      net = network(dir)
      deps = [{ "name" => "L'Orée", "lat" => 45.2201, "lon" => 6.2301, "ele" => 1600, "topos" => 3 },
              { "name" => "Le Fornet", "lat" => 45.4258, "lon" => 7.0158, "ele" => 1930, "topos" => 1 },
              { "name" => "Nulle part", "lat" => 44.0, "lon" => 3.0, "topos" => 1 }]
      p = Transit.plan_all(deps, net, walker: WALK, roader: ROAD)
      assert_equal "L'Orée", p["dep"]["name"]
      assert_equal ["Le Fornet", "Nulle part"], p["others"].map { |o| o["dep"]["name"] }
      assert_equal({ "name" => "Le Fornet", "ele" => 1930 }, p["others"][0]["dep"])
      assert_equal %w[S82 Train\ rouge], p["others"][0]["legs"].map { |l| l["line"] }
      assert_equal({ "dep" => { "name" => "Nulle part" } }, p["others"][1], "no way to it: the name only")
      assert_nil Transit.plan_all(deps.first(1), net, walker: WALK, roader: ROAD)["others"]
    end
  end

  def test_plan_all_falls_back_on_camptocamp_only_when_nothing_is_reached
    Dir.mktmpdir do |dir|
      net = network(dir)
      nowhere = [{ "name" => "La Bérarde", "lat" => 44.0, "lon" => 3.0, "topos" => 1, "source" => "skitour" }]
      c2c = [{ "name" => "Le Fornet", "lat" => 45.4258, "lon" => 7.0158, "source" => "c2c" }]
      p = Transit.plan_all(nowhere, net, fallback: c2c, walker: WALK, roader: ROAD)
      assert_equal "Le Fornet", p["dep"]["name"]
      assert_equal [{ "dep" => { "name" => "La Bérarde" } }], p["others"], "the Skitour departure stays, unreachable"
      orée = [{ "name" => "L'Orée", "lat" => 45.2201, "lon" => 6.2301, "topos" => 1, "source" => "skitour" }]
      p = Transit.plan_all(orée, net, fallback: c2c, walker: WALK, roader: ROAD)
      assert_equal "L'Orée", p["dep"]["name"]
      assert_nil p["others"], "Skitour reached: Camptocamp is not used"
    end
  end

  def test_active_services_need_a_weekend_day
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "calendar.txt"), <<~CSV)
        service_id,monday,tuesday,wednesday,thursday,friday,saturday,sunday,start_date,end_date
        SCHOOL,1,1,0,1,1,0,0,20261203,20270425
        DAILY,1,1,1,1,1,1,1,20261203,20270425
        FEB,0,0,0,0,0,0,0,20261203,20270425
      CSV
      File.write(File.join(dir, "calendar_dates.txt"), "service_id,date,exception_type\nFEB,20270213,1\n")
      assert_equal Set["DAILY", "FEB"], Transit.active_services(dir, *WINTER), "a weekday-only service is a school bus"
    end
  end

  def test_gain_ignores_small_wiggles
    assert_equal [100, 0], Transit.gain([1000, 1001, 1000, 1002, 1050, 1049, 1100])
    assert_equal [20, 30], Transit.gain([1000, 1020, 990])
  end

  WALK = ->(a, b) { { "m" => (Transit.distance_m(a[0], a[1], b[0], b[1]) * 1.3).round, "up" => 10, "down" => 0 } }
  ROAD = ->(_a, _b) { { "m" => 24_600, "min" => 36, "bike" => { "m" => 24_000, "up" => 1283, "down" => 171 } } }

  def test_plan_coach_from_the_station
    Dir.mktmpdir do |dir|
      net = network(dir)
      deps = [{ "name" => "Col de la Croix de Fer", "lat" => 45.20, "lon" => 6.20, "ele" => 2064, "topos" => 6 },
              { "name" => "Saint-Sorlin-d'Arves", "lat" => 45.2205, "lon" => 6.2305, "ele" => 1648, "topos" => 2 },
              { "name" => "Plan du Suet", "lat" => 45.19, "lon" => 6.25, "ele" => 1790, "topos" => 1 }]
      p = Transit.plan(deps, net, walker: WALK, roader: ROAD)
      assert_equal "bus", p["mode"]
      assert_equal "Saint-Sorlin-d'Arves", p["dep"]["name"], "the departure next to the stop, though not the main one"
      refute p["dep"]["main"]
      assert_equal 3, p["dep"]["count"]
      assert_equal "Saint-Jean-de-Maurienne", p["station"]
      assert_equal [{ "line" => "S32", "kind" => "car", "to" => "L'Orée des Pistes", "ride" => ["f:S32", ["f:GR"], ["f:ORE"]] }], p["legs"]
      assert_equal 24_600, p["road"]["m"]
      assert_equal "Saint-Jean-de-Maurienne", p["road"]["from"]
    end
  end

  def test_plan_two_legs_names_the_change
    Dir.mktmpdir do |dir|
      p = Transit.plan([{ "name" => "Le Fornet", "lat" => 45.4251, "lon" => 7.0151, "topos" => 4 }], network(dir), walker: WALK, roader: ROAD)
      assert_equal [{ "line" => "S82", "kind" => "car", "to" => "Val d'Isère Gare routière", "ride" => ["f:S82", ["f:BSMGR"], ["f:VDI"]] },
                    { "line" => "Train rouge", "kind" => "car", "to" => "Téléphérique du Fornet", "ride" => ["f:RT", ["f:VDI2"], ["f:FOR"]] }], p["legs"]
    end
  end

  def test_plan_without_coach_takes_the_road_from_the_station
    Dir.mktmpdir do |dir|
      p = Transit.plan([{ "name" => "Prabert", "lat" => 45.33, "lon" => 6.20, "topos" => 20 }], network(dir), walker: WALK, roader: ROAD)
      assert_equal "road", p["mode"]
      assert_equal "Prabert", p["dep"]["name"]
      assert_equal "Saint-Jean-de-Maurienne", p["station"]
      assert_equal 1283, p["road"]["bike"]["up"]
      far = ->(_a, _b) { { "m" => 52_000, "min" => 60, "bike" => { "m" => 50_000, "up" => 900, "down" => 100 } } }
      assert_nil Transit.plan([{ "name" => "Prabert", "lat" => 45.33, "lon" => 6.20, "topos" => 20 }], network(dir), walker: WALK, roader: far)
    end
  end

  def test_plan_station_at_the_departure
    Dir.mktmpdir do |dir|
      p = Transit.plan([{ "name" => "Gare", "lat" => 45.2762, "lon" => 6.3462, "topos" => 1 }], network(dir), walker: WALK, roader: ROAD)
      assert_equal "train", p["mode"]
      assert_equal [], p["legs"]
      assert_equal "Saint-Jean-de-Maurienne", p["station"]
    end
  end

  def test_station_beats_a_coach_stop_just_in_front
    Dir.mktmpdir do |dir|
      p = Transit.plan([{ "name" => "Gare routière", "lat" => 45.2769, "lon" => 6.3469, "topos" => 1 }], network(dir), walker: WALK, roader: ROAD)
      assert_equal "train", p["mode"], "the station is 110 m further than the coach stop: no « car » nor « sans attendre le car »"
      assert_nil p["road"]
    end
  end

  def test_plan_without_coach_near_a_station_walks
    Dir.mktmpdir do |dir|
      p = Transit.plan([{ "name" => "Près de la gare", "lat" => 45.2900, "lon" => 6.3460, "topos" => 3 }], network(dir), walker: WALK, roader: ROAD)
      assert_equal "train", p["mode"], "1.5 km from the station, no coach: a walk, not « 1 km by road »"
      assert_equal "Saint-Jean-de-Maurienne", p["station"]
      assert_nil p["road"]
    end
  end

  def test_minor_departures_are_not_chosen
    deps = [{ "name" => "A", "topos" => 10 }, { "name" => "B", "topos" => 3 }, { "name" => "C", "topos" => 2 }]
    assert_equal %w[A B], Transit.eligible(deps).map { |d| d["name"] }
    c2c = [{ "name" => "X" }, { "name" => "Y" }]
    assert_equal c2c, Transit.eligible(c2c), "Camptocamp access points have no count: all kept"
  end

  # A file replaced under the same update date must be seen: a zip is reused for a day, then downloaded again.
  def test_download_reuses_a_zip_for_a_day_only
    Dir.mktmpdir do |dir|
      res = { "key" => "tougo--r0", "updated" => "2026-11-24", "url" => "https://example.test/gtfs" }
      path = File.join(dir, "tougo--r0--2026-11-24.zip")
      File.write(path, "old")
      assert_equal path, Transit.download(res, dir, fetch: ->(*) { flunk "downloaded again" })
      two_days_ago = Time.now - 2 * 86_400
      File.utime(two_days_ago, two_days_ago, path)
      Transit.download(res, dir, fetch: ->(*) { [200, "new"] })
      assert_equal "new", File.read(path)
    end
  end

  # A stop a short walk from the station is linked to it (Bourg-Saint-Maurice: the funicular is 500 m away), not one further.
  def test_station_near_a_stop_within_a_short_walk
    net = Transit::Network.new
    net.add({ "stops" => [{ "id" => "t:BSM", "name" => "Bourg-Saint-Maurice", "lat" => 45.6189, "lon" => 6.7709, "rail" => true, "lines" => [] }], "lines" => {} }, kind: "train")
    assert_equal "Bourg-Saint-Maurice", net.station_near(45.61436, 6.77377)&.fetch("name")
    assert_nil net.station_near(45.6120, 6.7647)
  end

  # Les Arcs: shuttle 2 serves the valley and Arc 2000, but no trip links them; the funicular, more frequent than the
  # 7:00 shuttle, does with a change at Arc 1600. « Down » is only served on the way down.
  def test_a_line_must_link_the_stops_in_one_trip
    Dir.mktmpdir do |dir|
      { "calendar.txt" => "service_id,monday,tuesday,wednesday,thursday,friday,saturday,sunday,start_date,end_date\nW,1,1,1,1,1,1,1,20261201,20270420\n",
        "routes.txt" => "route_id,route_short_name,route_long_name,route_type\nT,,Train,2\n2,2,2 - ARC 2000,3\n4,4,4,3\nF,FUNICULAIRE,Bourg - Arc 1600,7\n",
        "trips.txt" => "route_id,service_id,trip_id\nT,W,t\n2,W,early\n2,W,up\n4,W,down\nF,W,f1\nF,W,f2\n",
        "stop_times.txt" => <<~CSV,
          trip_id,arrival_time,departure_time,stop_id,stop_sequence
          t,08:00:00,08:00:00,BSM,1
          early,07:00:00,07:00:00,LOW,1
          early,07:25:00,07:25:00,MID,2
          up,09:00:00,09:00:00,MID,1
          up,09:30:00,09:30:00,TOP,2
          down,17:00:00,17:00:00,DOWN,1
          down,17:20:00,17:20:00,LOW,2
          f1,08:00:00,08:00:00,LOW,1
          f1,08:07:00,08:07:00,MID,2
          f2,10:00:00,10:00:00,LOW,1
          f2,10:07:00,10:07:00,MID,2
        CSV
        "stops.txt" => "stop_id,stop_name,stop_lat,stop_lon\nBSM,Bourg-Saint-Maurice,45.6189,6.7709\nLOW,Funiculaire,45.6144,6.7738\nMID,Arc 1600,45.5985,6.7956\nTOP,Arc 2000,45.5717,6.8333\nDOWN,Down,45.5900,6.7000\n"
      }.each { |name, body| File.write(File.join(dir, name), body) }
      net = Transit::Network.new.add(Transit.read_feed(dir, feed: "f", from: WINTER[0], to: WINTER[1]), kind: "navette")
      station, lines, boards = net.from_station(net.stops["f:TOP"], [45.57, 6.83])
      assert_equal "Bourg-Saint-Maurice", station["name"]
      assert_equal ["f:F", "f:2"], lines
      assert_equal [["f:LOW", "f:MID"], ["f:MID", "f:TOP"]], boards
      assert_equal "Funiculaire", net.lines["f:F"]["label"]
      assert_equal ["f:4"], net.from_station(net.stops["f:DOWN"], [45.59, 6.7])[1]
      wanted = ["4", ["LOW"], ["DOWN"]]
      assert_equal({ wanted => 20 }, Transit.ride_minutes(dir, [wanted], from: WINTER[0], to: WINTER[1]))
    end
  end

  # Le Lauzet: two stops 500 m apart, one per direction. The one by the departure is served on the way back only.
  def test_the_stop_is_the_one_served_on_the_way_there
    Dir.mktmpdir do |dir|
      { "calendar.txt" => "service_id,monday,tuesday,wednesday,thursday,friday,saturday,sunday,start_date,end_date\nW,1,1,1,1,1,1,1,20261201,20270420\n",
        "routes.txt" => "route_id,route_short_name,route_long_name,route_type\nT,,Train,2\n55,55,Briançon - Grenoble,3\n",
        "trips.txt" => "route_id,service_id,trip_id\nT,W,t\n55,W,there\n55,W,back\n",
        "stop_times.txt" => <<~CSV,
          trip_id,arrival_time,departure_time,stop_id,stop_sequence
          t,08:00:00,08:00:00,BRI,1
          there,09:00:00,09:00:00,GR,1
          there,09:50:00,09:50:00,UP,2
          there,10:00:00,10:00:00,COL,3
          back,17:00:00,17:00:00,COL,1
          back,17:10:00,17:10:00,DOWN,2
          back,18:00:00,18:00:00,GR,3
        CSV
        "stops.txt" => "stop_id,stop_name,stop_lat,stop_lon\nBRI,Briançon,44.8890,6.6330\nGR,Gare,44.8892,6.6332\nUP,Le Lauzet (Direction Grenoble),45.01847,6.46571\nDOWN,Le Lauzet (Direction Briançon),45.01412,6.46734\nCOL,Col du Lautaret,45.0350,6.4050\n"
      }.each { |name, body| File.write(File.join(dir, name), body) }
      net = Transit::Network.new.add(Transit.read_feed(dir, feed: "f", from: WINTER[0], to: WINTER[1]), kind: "car")
      walked = []
      p = Transit.plan([{ "name" => "Le Lauzet", "lat" => 45.0140, "lon" => 6.4675, "topos" => 4 }], net, walker: ->(a, b) { walked << a; WALK.call(a, b) }, roader: ROAD)
      assert_equal [[45.01847, 6.46571]], walked, "the walk starts where the coach stops on the way there"
      assert_equal "Le Lauzet", p["stop"]
      assert_equal ["f:55", ["f:GR"], ["f:UP"]], p["legs"][0]["ride"]
      assert_equal net.stops["f:DOWN"], net.set_down("f:55", "f:COL", net.stops["f:DOWN"], [45.0140, 6.4675]), "from the pass, it is the right one"
    end
  end

  # Over the period the feed publishes (here January), a coach of a few days is left out; one of every weekend, or of
  # every day of the holidays, is kept.
  def test_a_line_of_a_few_days_is_left_out
    Dir.mktmpdir do |dir|
      { "calendar.txt" => "service_id,monday,tuesday,wednesday,thursday,friday,saturday,sunday,start_date,end_date\nALL,1,1,1,1,1,1,1,20270101,20270131\nSAT,0,0,0,0,0,1,0,20270101,20270131\nHOL,1,1,1,1,1,1,1,20270104,20270117\nFEW,0,0,0,0,0,1,1,20270108,20270110\n",
        "routes.txt" => "route_id,route_short_name,route_long_name,route_type\nA,A,A,3\nB,50,Airport,3\nT,,Train,2\nW,W,W,3\nH,H,H,3\n",
        "trips.txt" => "route_id,service_id,trip_id\nA,ALL,a\nB,FEW,b\nT,FEW,t\nW,SAT,w\nH,HOL,h\n",
        "stop_times.txt" => "trip_id,arrival_time,departure_time,stop_id,stop_sequence\na,08:00:00,08:00:00,S1,1\nb,08:00:00,08:00:00,S2,1\nt,08:00:00,08:00:00,S3,1\nw,08:00:00,08:00:00,S1,1\nh,08:00:00,08:00:00,S1,1\n",
        "stops.txt" => "stop_id,stop_name,stop_lat,stop_lon\nS1,One,45.1,6.1\nS2,Two,45.2,6.2\nS3,Three,45.3,6.3\n"
      }.each { |name, body| File.write(File.join(dir, name), body) }
      data = Transit.read_feed(dir, feed: "f", from: WINTER[0], to: WINTER[1])
      assert_equal %w[f:A f:H f:T f:W], data["lines"].keys.sort, "trains are kept whatever their days"
      assert_equal %w[One Three], data["stops"].map { |s| s["name"] }.sort
    end
  end

  # ---------- lines to draw ----------
  def test_encode_line
    # the example of Google's documentation
    assert_equal "_p~iF~ps|U_ulLnnqC_mqNvxq`@", Transit.encode_line([[-120.2, 38.5], [-120.95, 40.7], [-126.453, 43.252]])
  end

  def test_simplify_keeps_corners_and_ends
    line = [[6.0, 45.0], [6.01, 45.00001], [6.02, 45.0], [6.02, 45.01], [6.02, 45.02]]
    assert_equal [[6.0, 45.0], [6.02, 45.0], [6.02, 45.02]], Transit.simplify(line)
    loop_line = [[6.0, 45.0], [6.01, 45.01], [6.0, 45.0]] # back to where it starts
    assert_equal loop_line, Transit.simplify(loop_line)
  end

  def test_the_station_with_the_shortest_road_not_the_nearest_as_the_crow_flies
    at = ->(id, lat) { { "id" => id, "name" => id, "lat" => lat, "lon" => 7.5, "rail" => true, "lines" => [] } }
    net = Transit::Network.new # 6.7, 7.2 and 13 km away
    net.add({ "stops" => [at["Tende", 44.06], at["Saint-Dalmas", 44.185], at["Loin", 44.003]], "lines" => {} }, kind: "rail", stale: false)
    asked = []
    roader = lambda do |a, _|
      asked << a[0]
      { "m" => a[0] == 44.185 ? 12_870 : 17_700, "min" => 12, "bike" => { "m" => 1, "up" => 1, "down" => 0 } }
    end
    p = Transit.plan([{ "name" => "Castérino", "lat" => 44.12, "lon" => 7.5 }], net, walker: WALK, roader: roader)
    assert_equal ["road", "Saint-Dalmas", "Saint-Dalmas"], [p["mode"], p["station"], p["road"]["from"]]
    assert_equal [44.06, 44.185], asked # the far one is not measured
  end

  def by_hand(last_day, from: Date.new(2026, 12, 15))
    Transit.lines_by_hand([{ "id" => "midi", "label" => "Téléphérique", "kind" => "cable", "min" => 20, "season" => ["2026-12-19", last_day], "source" => "https://exemple.fr/",
                             "from" => { "name" => "Bas", "lat" => 45.9181, "lon" => 6.8702 }, "to" => { "name" => "Aiguille du Midi", "lat" => 45.8794, "lon" => 6.8869 },
                             "line" => [[6.8702, 45.9181], [6.8869, 45.8794]] }], from)
  end

  def midi(net, roader)
    Transit.plan([{ "name" => "Aiguille du Midi", "lat" => 45.8791, "lon" => 6.887, "ele" => 3842, "topos" => 4 }], net, walker: ->(*) { { "m" => 9000, "up" => 2800, "down" => 0 } }, roader: roader)
  end

  TUNNEL = ->(_a, _b) { { "m" => 8301, "min" => 13, "bike" => { "m" => 7824, "up" => 2680, "down" => 17, "profile" => [[0.0, 1010], [5.0, 1270], [6.0, 2100], [7.8, 3689]] } } }

  def chamonix
    Transit::Network.new.add({ "stops" => [{ "id" => "t:CH", "name" => "Chamonix", "lat" => 45.9161, "lon" => 6.8697, "rail" => true, "lines" => [] }], "lines" => {} }, kind: "train")
  end

  def test_a_road_in_a_tunnel_under_the_departure_is_no_way_there
    assert_nil midi(chamonix, TUNNEL)
    assert Transit.drivable?(ROAD.call(nil, nil), { "ele" => 1500 })
    steep = { "bike" => { "profile" => [[0.0, 1000], [1.0, 1240], [1.2, 1300]] } }
    assert Transit.drivable?(steep, { "ele" => 1450 })
    assert Transit.drivable?(steep, {})
    refute Transit.drivable?(steep, { "ele" => 1913 }) # it stops in the valley
  end

  def test_a_line_written_by_hand_reaches_the_departure
    net = chamonix
    by_hand("2027-05-30").each { |data, kind, stale| net.add(data, kind: kind, stale: stale) }
    p = midi(net, TUNNEL)
    assert_equal ["bus", "Chamonix", 0, nil, nil], [p["mode"], p["station"], p["walk"]["m"], p["road"], p["stale"]]
    assert_equal ["Téléphérique", "cable", 20, "Aiguille du Midi"], p["legs"][0].values_at("line", "kind", "min", "to")
    assert by_hand("2026-05-30")[0][2], "last winter's season is to confirm"
  end

  def test_skitour_parking_ids_reads_only_the_parking_line
    html = '<p><strong>Parking :</strong> <a href="/departs/676">Castérino</a> (1543 m)<br/>De Nice…</p>' \
           '<p><strong>Accès au refuge :</strong> <a href="/departs/12">autre</a></p>'
    assert_equal ["676"], Transit.skitour_parking_ids(html)
    assert_empty Transit.skitour_parking_ids("<p><strong>Type :</strong> Refuge gardé</p>")
  end

  def shapes_feed(dir)
    { "trips.txt" => "route_id,service_id,trip_id,shape_id\nL,W,long,s1\nL,W,back,s2\nN,W,none,\n",
      "stop_times.txt" => "trip_id,stop_id,stop_sequence\nlong,A,1\nlong,B,2\nlong,C,3\nback,C,1\nback,B,2\nback,A,3\nnone,A,1\nnone,B,2\n",
      "shapes.txt" => "shape_id,shape_pt_lat,shape_pt_lon,shape_pt_sequence\n" \
                      "s1,45.0,6.03,4\ns1,45.0,6.00,1\ns1,45.0,6.01,2\ns1,45.0,6.02,3\ns2,45.1,6.03,1\ns2,45.1,6.00,2\n" }
      .each { |name, text| File.write(File.join(dir, name), text) }
  end

  def test_ride_shapes_cut_at_the_stops_in_the_right_direction
    at = { "A" => [45.0, 6.0], "B" => [45.0, 6.02], "C" => [45.0, 6.03] }
    Dir.mktmpdir do |dir|
      shapes_feed(dir)
      there, without = ["L", ["A"], ["B"]], ["N", ["A"], ["B"]]
      found = Transit.ride_shapes(dir, [there, without], at: at.method(:fetch))
      assert_equal [[6.0, 45.0], [6.01, 45.0], [6.02, 45.0]], found[there]
      refute found.key?(without)
    end
  end
end
