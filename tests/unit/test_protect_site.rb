require_relative "test_helper"
require "open3"
require "rbconfig"
load File.join(BIN, "protect-site")

# bin/protect-site: pages encrypted for public and admin passwords (low PBKDF2 cost here).
class TestProtectSite < Minitest::Test
  ITER = 1_000
  PASSWORDS = { "admin" => ["p:ss"], "public" => ["été 2027", "club"] }.freeze
  PAGE = "<!doctype html><html><head><title>Carte</title></head><body>Refuges « été » </script></body></html>"

  def setup
    @dir = Dir.mktmpdir("ffcam-unit")
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def payload_of(path) = JSON.parse(File.read(File.join(@dir, path))[/const PAYLOAD = (.*);\n/, 1])

  def test_parse_passwords
    text = "# accès\nPublic:été 2027\n\nadmin:p:ss\npublic:club\nadmin:chef\n"
    assert_equal({ "admin" => ["p:ss", "chef"], "public" => ["été 2027", "club"] }, SiteLock.parse_passwords(text))
    assert_equal({}, SiteLock.parse_passwords(nil))
    assert_raises(ArgumentError) { SiteLock.parse_passwords("sans-deux-points") }
    assert_raises(ArgumentError) { SiteLock.parse_passwords("marie:secret\nadmin:x") } # not a role
    assert_raises(ArgumentError) { SiteLock.parse_passwords("public:\nadmin:x") }
    assert_raises(ArgumentError) { SiteLock.parse_passwords("public:x") }              # admin missing
    assert_raises(ArgumentError) { SiteLock.parse_passwords("public:x\nadmin:x") }     # same password
    assert_raises(ArgumentError) { SiteLock.parse_passwords("public:x\npublic:x\nadmin:y") }
  end

  def test_round_trip
    levels = SiteLock.wrap_keys(PASSWORDS, ITER)
    pub = JSON.parse(JSON.generate(SiteLock.payload(*levels["public"], PAGE, ITER)))
    adm = JSON.parse(JSON.generate(SiteLock.payload(*levels["admin"], PAGE, ITER)))
    assert_equal ["public", PAGE], SiteLock.unlock(pub, "été 2027")
    assert_equal ["public", PAGE], SiteLock.unlock(pub, "club")
    assert_nil SiteLock.unlock(adm, "club")
    assert_equal ["admin", PAGE], SiteLock.unlock(pub, "p:ss")
    assert_equal ["admin", PAGE], SiteLock.unlock(adm, "p:ss")
    assert_nil SiteLock.unlock(adm, "été 2027") # admin page: not with the public password
    assert_nil SiteLock.unlock(pub, "Été 2027")
    assert_equal %w[admin public public], pub["keys"].map { |k| k["role"] }
    assert_equal %w[admin], adm["keys"].map { |k| k["role"] }
  end

  def test_protect_site
    %w[a-propos releves].each { |d| FileUtils.mkdir_p(File.join(@dir, d)) }
    with_icon = PAGE.sub("<head>", %(<head><link rel="icon" type="image/svg+xml" href="data:x">))
    File.write(File.join(@dir, "index.html"), with_icon)
    File.write(File.join(@dir, "a-propos", "index.html"), PAGE)
    File.write(File.join(@dir, "releves", "index.html"), PAGE)
    assert_equal 3, SiteLock.protect(@dir, PASSWORDS, ITER).size
    map = File.read(File.join(@dir, "index.html"))
    refute_includes map, "Refuges"
    assert_includes map, %(href="data:x")
    assert_includes map, %(name="robots" content="noindex)
    assert_includes map, %(property="og:image")
    assert_equal ["public", with_icon], SiteLock.unlock(payload_of("index.html"), "été 2027")
    assert_equal ["public", PAGE], SiteLock.unlock(payload_of("a-propos/index.html"), "été 2027")
    assert_nil SiteLock.unlock(payload_of("releves/index.html"), "été 2027")
    assert_equal ["admin", PAGE], SiteLock.unlock(payload_of("releves/index.html"), "p:ss")
    refute_includes File.read(File.join(@dir, "index.html")), "p:ss"
  end

  def test_refuses_without_passwords
    File.write(File.join(@dir, "index.html"), PAGE)
    script = File.join(BIN, "protect-site")
    _, err, status = Open3.capture3({ "SITE_PASSWORDS" => nil }, RbConfig.ruby, script, @dir)
    refute status.success?
    assert_includes err, "SITE_PASSWORDS is empty"
    assert_equal PAGE, File.read(File.join(@dir, "index.html"))
    _, _, status = Open3.capture3({ "SITE_PASSWORDS" => nil }, RbConfig.ruby, script, @dir, "--allow-public")
    assert status.success?
  end
end
