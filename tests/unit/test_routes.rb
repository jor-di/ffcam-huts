require_relative "test_helper"
load File.join(BIN, "refresh-transit")

# bin/refresh-transit, #routes: the lines drawn by the « mode épopée », for a hut's own way and its other departures.
class TestRoutes < Minitest::Test
  # Stands for Transit::IgnCache: a line is named after its ends, and `down` makes a place unreachable.
  Ign = Struct.new(:down) do
    def line(a, b, profile, optimization)
      raise "IGN down" if down && b == down
      "#{profile} #{optimization} #{a.join(',')} #{b.join(',')}"
    end
  end

  GARE = [45.0, 6.0].freeze
  A = [45.1, 6.1].freeze
  B = [45.2, 6.2].freeze

  def way(name, dep) = { "mode" => "road", "dep" => { "name" => name }, "road" => {}, "at" => { "station" => GARE, "dep" => dep } }

  def draw(plans, previous: {}, departures: {}, down: nil)
    capture_io { @out = routes(plans, {}, nil, Ign.new(down), previous, departures) }
    @out
  end

  def departure(name, pos) = { "name" => name, "lat" => pos[0], "lon" => pos[1] }

  def test_each_departure_has_its_lines
    out = draw({ "h" => way("A", A).merge("others" => [way("B", B)]) })
    hut, other = out["huts"]["h"], out["huts"]["h"]["others"]["B"]
    assert_equal [6.1, 45.1], hut["dep"]
    assert_equal [6.2, 45.2], other["dep"]
    assert_equal "car fastest 45.0,6.0 45.1,6.1", out["lines"][hut["road"]]
    assert_equal "car fastest 45.0,6.0 45.2,6.2", out["lines"][other["road"]]
    assert_equal "car shortest 45.0,6.0 45.2,6.2", out["lines"][other["bike"]]
  end

  def test_a_departure_without_a_way_keeps_its_place
    known = { "h" => { "departures" => [departure("A", A), departure("B", B), departure("Nulle part", [0.0, 0.0])] } }
    out = draw({ "h" => way("A", A).merge("others" => [{ "dep" => { "name" => "B" } }, { "dep" => { "name" => "Nulle part" } }]) }, departures: known)
    assert_equal({ "B" => { "dep" => [6.2, 45.2] } }, out["huts"]["h"]["others"])
  end

  def test_a_failing_departure_does_not_lose_the_others
    out = draw({ "h" => way("A", A).merge("others" => [way("B", B)]) }, down: B)
    assert_equal({ "dep" => [6.2, 45.2] }, out["huts"]["h"]["others"]["B"])
    assert out["huts"]["h"]["road"]
  end

  def test_kept_huts_keep_the_lines_of_their_other_departures
    previous = { "lines" => %w[x y z], "huts" => { "old" => { "dep" => [6.1, 45.1], "legs" => [2, nil], "others" => { "B" => { "dep" => [6.2, 45.2], "legs" => [], "road" => 1 } } } } }
    out = draw({ "h" => way("A", A) }, previous: previous)
    old = out["huts"]["old"]
    assert_equal ["z", nil], old["legs"].map { |i| i && out["lines"][i] }
    assert_equal "y", out["lines"][old["others"]["B"]["road"]]
    refute out["huts"]["h"].key?("others")
  end
end
