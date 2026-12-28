require_relative "test_helper"
require File.join(LIB, "map_data")
require "set"
require "tmpdir"

# lib/map_data.rb: FFCAM winter rooms folded into their guarded hut.
class TestMapData < Minitest::Test
  def hut(id, name, type, nights)
    [id, { "id" => id, "name" => name, "type" => type, "nights" => nights }]
  end

  def test_km_from_chambery
    assert_equal 0.0, MapData.km_from_chambery(*MapData::CHAMBERY)
    assert_in_delta 45, MapData.km_from_chambery(45.1885, 5.7245), 1.5 # Grenoble
  end

  def test_merge_winter_rooms
    huts = [
      hut("G", "Refuge Albert 1er  (FFCAM)", "refuge", { "d1" => { "opening" => "CLOSE" } }),
      hut("W", "Refuge Albert 1er Non Gardé (FFCAM)", "refuge_non_garde", { "d1" => { "opening" => "OPEN", "free" => 20 } }),
      hut("L", "Refuge du Goûter Non Gardé (FFCAM)", "refuge_non_garde", { "d1" => { "opening" => "OPEN", "free" => 3 } }),
    ].to_h
    MapData.merge_winter_rooms(huts)
    assert_equal %w[G L], huts.keys # alone, a winter room stays a hut
    assert_equal "W", huts["G"]["winterId"]
    refute huts["G"].key?("winterBooking") # no booking link on the winter room here
    assert_equal({ "opening" => "CLOSE", "winter" => { "opening" => "OPEN", "free" => 20 } }, huts["G"]["nights"]["d1"])
  end

  def test_attach_transit
    huts = [hut("G", "A", "refuge", {}), hut("L", "B", "refuge", {}), hut("N", "C", "refuge", {})].to_h
    huts["L"]["winterId"] = "LW"
    Dir.mktmpdir do |dir|
      file = File.join(dir, "hut_transit.json")
      MapData.attach_transit(huts, file) # no file: nothing added
      refute huts["G"].key?("transit")
      File.write(file, JSON.generate({ "huts" => { "G" => { "mode" => "bus" }, "LW" => { "mode" => "road" } } }))
      MapData.attach_transit(huts, file)
      assert_equal "bus", huts["G"]["transit"]["mode"]
      assert_equal "road", huts["L"]["transit"]["mode"], "the winter room's entry when the guarded hut has none"
      refute huts["N"].key?("transit")
    end
  end

  def test_drop_centrale_capacity
    huts = [
      hut("W", "Refuge de la Pra Non Gardé", "refuge_non_garde", { "d1" => { "opening" => "OPEN", "free" => 8, "capacity" => 8 } }),
      hut("G", "Refuge de la Pra  (FFCAM)", "refuge", { "d1" => { "opening" => "OPEN", "free" => 8, "capacity" => 23 } }),
      hut("C", "Refuge de la Coire", "refuge_non_garde", { "d1" => { "opening" => "OPEN", "free" => 8, "capacity" => 12 } }),
    ].to_h
    huts["W"]["portal"] = huts["G"]["portal"] = "FFCAM"
    huts["C"]["portal"] = "WPBS"
    MapData.drop_centrale_capacity(huts)
    assert_nil huts["W"]["nights"]["d1"]["capacity"] # centrale: the total follows the free beds, meaningless
    assert_nil huts["G"]["nights"]["d1"]["capacity"] # guarded ones too
    assert_equal 12, huts["C"]["nights"]["d1"]["capacity"] # other systems keep theirs
  end

  def test_links
    ffcam = "https://refugeduglacierblanc.ffcam.fr/"
    assert_equal [ffcam, ffcam + "reservation.html"], MapData.links({ "portal" => "FFCAM", "site" => ffcam }, ffcam)
    pro = { "portal" => "REFUGEPRO", "site" => "https://refuge-pro.com/embed/calendrier/x", "website" => "https://x.fr/" }
    assert_equal ["https://x.fr/", pro["site"]], MapData.links(pro, pro["site"])
    assert_equal [nil, pro["site"]], MapData.links(pro.except("website"), pro["site"]) # never refuge-pro.com as site
    winter = { "id" => "W", "portal" => "FFCAM", "type" => "refuge_non_garde" }
    assert_equal [ffcam, ffcam + "reservation-hg.html"], MapData.links(winter, ffcam)
    assert_equal [nil, "https://centrale.ffcam.fr/index.php?structure=V&mode=FORM&_lang=FR&init=1&apporigin=VANOISE"],
                 MapData.links({ "id" => "V", "portal" => "VANOISE" }, nil)
    assert_equal [nil, "https://p/"], MapData.links({ "id" => "V", "portal" => "VANOISE" }, nil, { "V" => { "booking" => "https://p/" } })
    assert_equal ["https://selle.fr/", nil], MapData.links({ "portal" => "MANUAL", "website" => "https://selle.fr/" }, "https://selle.fr/contact/")
  end

  def test_night_history
    Dir.mktmpdir do |dir|
      head = "fetched_at,hut_id,date,opening,free_beds,capacity\n"
      File.write(File.join(dir, "availability_2026-10.csv"), head + "2026-10-30T07:00:00,A,2026-12-05,OPEN,9,9\n") # before the window's month: still read
      File.write(File.join(dir, "availability_2026-11.csv"), head + <<~CSV)
        2026-11-21T20:24:10,A,2026-12-05,OPEN,8,8
        2026-11-21T20:24:10,B,2026-12-05,OPEN,5,5
        2026-11-21T20:24:10,A,2026-12-06,OPEN,3,3
      CSV
      File.write(File.join(dir, "availability_2026-12.csv"), head + <<~CSV)
        2026-12-01T16:09:36,A,2026-12-05,OPEN,0,0
        2026-12-01T17:09:31,A,2026-12-05,OPEN,2,2
        2026-12-01T18:09:00,A,2026-12-05,OPEN,2,3
        2026-12-02T09:00:00,A,2026-12-05,CLOSE,0,0
        2026-12-02T10:00:00,A,2026-12-05,OPEN,,
        2026-12-03T10:00:00,A,2026-12-05,OPEN,1,1
      CSV
      keys = Set[%w[A 2026-12-05], %w[B 2026-12-05]]
      got = MapData.night_history(dir, keys, "2026-12-02T16:09:55", 14)
      start = Time.utc(2026, 11, 18, 16, 9).to_i / 60 # fetched_at - 14 days, to the minute
      min = ->(t) { Time.utc(*t).to_i / 60 - start }
      assert_equal({ "A" => { "2026-12-05" => [[0, 9], [min.([2026, 11, 21, 20, 24]), 8], [min.([2026, 12, 1, 16, 9]), 0], [min.([2026, 12, 1, 17, 9]), 2],
                                                [min.([2026, 12, 2, 9, 0]), -1], [min.([2026, 12, 2, 10, 0]), nil]] },
                     "B" => { "2026-12-05" => [[min.([2026, 11, 21, 20, 24]), 5]] } }, got) # same beds: no point; after fetched_at: ignored
      # a row before the window gives the state at its start (minute 0)
      later = MapData.night_history(dir, Set[%w[A 2026-12-05]], "2026-12-05T21:00:00", 14)["A"]["2026-12-05"]
      assert_equal [0, 8], later.first
      assert_equal [(Time.utc(2026, 12, 3, 10).to_i - Time.utc(2026, 11, 21, 21).to_i) / 60, 1], later.last
      assert_equal({}, MapData.night_history(dir, Set[], "2026-12-02T16:09:55"))
      # a window starting in December: B's last change, in November, is still its state at minute 0
      assert_equal({ "B" => { "2026-12-05" => [[0, 5]] } }, MapData.night_history(dir, Set[%w[B 2026-12-05]], "2026-12-16T10:00:00", 14))
      # peaks: every file (October's 9 too), closed / unknown rows left out, nothing after fetched_at
      File.write(File.join(dir, "availability_2026-12.csv"), "2026-12-03T10:00:00,B,2026-12-05,OPEN,12,12\n", mode: "a")
      assert_equal({ "A" => { "2026-12-05" => 9, "2026-12-06" => 3 }, "B" => { "2026-12-05" => 5 } },
                   MapData.night_peaks(dir, keys | Set[%w[A 2026-12-06]], "2026-12-02T16:09:55"))
      assert_equal 12, MapData.night_peaks(dir, keys, "2026-12-05T00:00:00")["B"]["2026-12-05"]
      assert_equal({}, MapData.night_peaks(dir, Set[], "2026-12-02T16:09:55"))
    end
  end
end
