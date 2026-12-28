require_relative "test_helper"
require File.join(LIB, "rail")

# lib/rail.rb: the railway lines a train runs on, from the network's shapes and the pairs of stations.
class TestRail < Minitest::Test
  MAIN = [[6.0, 45.0], [6.1, 45.0], [6.2, 45.0]].freeze   # west to east
  BRANCH = [[6.1, 45.001], [6.1, 45.05], [6.1, 45.1]].freeze # north from its middle, starting 110 m off
  A, B, C = [45.0, 6.0], [45.0, 6.2], [45.1, 6.1] # [lat, lon]

  def km(lines) = lines.sum { |l| l.each_cons(2).sum { |a, b| Rail.metres(a, b) } } / 1000

  def test_only_the_stretches_with_trains
    assert_in_delta 15.7, km(Rail.used([MAIN, BRANCH], [[A, B]])), 0.3 # the main line, not the branch
    way = Rail.used([MAIN, BRANCH], [[A, C]]) # half the main line, then the branch through the junction
    assert_equal 2, way.size
    assert_in_delta 7.9 + 11.0, km(way), 0.4
  end

  def test_a_stretch_shared_by_two_trains_is_kept_once
    assert_in_delta 15.7 + 11.0, km(Rail.used([MAIN, BRANCH], [[A, B], [A, C], [B, C]])), 0.5
  end

  def test_no_way_no_line
    assert_empty Rail.used([MAIN], [[A, C]])                    # station off the network
    assert_empty Rail.used([MAIN, [[6.1, 45.05], [6.1, 45.1]]], [[A, C]]) # tracks that do not meet
  end

  def test_around_the_huts
    line = Rail.dense([[6.0, 45.0], [9.0, 45.0]])
    near = Rail.around(line, [[45.0, 6.0]])
    assert_equal 1, near.size
    assert_in_delta 80, km(near), 3
    assert_empty Rail.around(line, [[48.0, 6.0]])
  end
end
