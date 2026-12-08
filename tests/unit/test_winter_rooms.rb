require_relative "test_helper"
require File.join(LIB, "github_issues")
load File.join(BIN, "check-winter-rooms")

# Winter rooms of the FFCAM refuges: what a site says, compared with catalog/manual/free_access_huts.json. Offline.
class TestWinterRooms < Minitest::Test
  PAGE = <<~HTML.b # the sites are read as binary
    <html><script>var x = "fermé";</script><div>Période de gardiennage</div><p>Hiver : du 13 f&eacute;vrier au 20 avril 2027</p>
    <div>Période hors gardiennage</div> meteoblue <h1>REFUGE (FFCAM)</h1><p>Le refuge d’hiver reste ouvert. La route est fermée l'hiver !</p>
    <p>Hors gardiennage</p><p>Nombre de couchages : 24</p><h2>À la Une des refuges</h2><p>Le refuge X est fermé pour travaux.</p></html>
  HTML

  def test_read
    seen = WinterRooms.read(PAGE)
    assert_equal "Hiver : du 13 février au 20 avril 2027", seen["season"]
    assert_equal 24, seen["beds"]
    assert_equal ["La route est fermée l'hiver !"], seen["alerts"] # not the script, nor the FFCAM news shared by every site
    assert_nil WinterRooms.read("<p>Rien</p>")["beds"]
  end

  def test_scope
    huts = [{ "id" => "A", "name" => "Refuge A", "portal" => "FFCAM", "type" => "refuge", "site" => "https://a.ffcam.fr/" },
            { "id" => "B", "name" => "Refuge B", "portal" => "FFCAM", "type" => "refuge", "site" => "https://b.ffcam.fr/" },
            { "id" => "Bh", "name" => "Refuge B Non Gardé", "portal" => "FFCAM", "type" => "refuge_non_garde", "site" => "https://b.ffcam.fr/" },
            { "id" => "C", "name" => "Refuge C", "portal" => "VANOISE", "type" => "refuge", "site" => "https://c.com/" }]
    assert_equal %w[A], WinterRooms.scope(huts).map { |h| h["id"] }
  end

  def test_compare
    hut = { "id" => "A", "name" => "Refuge A  (FFCAM)", "site" => "https://a.ffcam.fr/" }
    file = { "huts" => { "A" => { "season" => "Été", "beds" => 24, "alerts" => ["x fermé."] } }, "excluded" => {} }
    same = WinterRooms.compare(hut, { "season" => "Été", "beds" => 24, "alerts" => ["x fermé."] }, file)
    assert_equal ["ok", "free", "Refuge A"], same.values_at("state", "status", "name")
    diff = WinterRooms.compare(hut, { "season" => "Hiver", "beds" => nil, "alerts" => ["travaux."] }, file)
    assert_equal "warn", diff["state"]
    %w[période couchages nouveau disparu].each { |w| assert_includes diff["msg"], w }
    assert_equal "new", WinterRooms.compare(hut, { "season" => "Été", "beds" => 1, "alerts" => [] }, { "huts" => {} })["status"]
    assert_equal "err", WinterRooms.compare(hut, { "error" => "TimeoutError" }, file)["state"]
  end

  def test_accept
    file = { "huts" => {}, "excluded" => { "A" => { "reason" => "travaux", "beds" => 3 } } }
    WinterRooms.accept(file, %w[A], { "A" => { "season" => "Été", "beds" => nil, "alerts" => [] } })
    assert_equal({ "reason" => "travaux", "season" => "Été", "alerts" => [] }, file["excluded"]["A"].except("checked"))
    assert_raises(ArgumentError) { WinterRooms.accept(file, %w[Z], {}) }
  end

  def test_issue_body
    body = WinterRooms.issue_body([{ "name" => "Refuge A", "status" => "free", "msg" => "a | b" }])
    assert_includes body, "| Refuge A | accès libre | a / b |"
  end
end
