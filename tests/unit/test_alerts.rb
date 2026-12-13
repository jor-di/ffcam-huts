require_relative "test_helper"
require File.join(LIB, "github_issues")
# the scripts define their helpers as top-level methods; `main` only runs when executed
load File.join(BIN, "check-fetch-alerts")
load File.join(BIN, "check-links")
load File.join(BIN, "check-catalog")

# Mail alerts (GitHub issues): huts failing N runs in a row, link check verdicts, catalog drift. Offline.
class TestAlerts < Minitest::Test
  def run_with(*ids)
    { "problems" => ids.map { |id| { "id" => id, "state" => "err", "msg" => "TimeoutError" } } }
  end

  def test_failing_needs_every_run
    log = { "runs" => [run_with("A", "B")] + [run_with("A")] * 9 + [run_with] }
    assert_equal %w[A], FetchAlerts.failing(log).map { |p| p["id"] } # B: only in the latest run
    assert_equal [], FetchAlerts.failing({ "runs" => [run_with("A")] * 9 }) # fewer than 10 runs
    assert_equal [], FetchAlerts.failing(nil)
  end

  def test_fetch_alert_body
    log = { "last_success" => { "A" => "2026-11-20T09:00:00" } }
    body = FetchAlerts.body([{ "id" => "A", "state" => "err", "msg" => "a | b" }], log, { "A" => { "name" => "Refuge A", "portal" => "FFCAM" } })
    assert_includes body, "1 refuge en échec sur les 10 derniers relevés."
    assert_includes body, "| Refuge A | FFCAM | err | 2026-11-20T09:00:00 | a / b |"
  end

  def test_link_verdicts
    t = ->(kind, url, id = "BK_STRUCTURE:112") { { "id" => id, "kind" => kind, "url" => url } }
    assert_equal "ok", LinkCheck.verdict(t.("booking", "https://x.ffcam.fr/reservation.html"), "https://x.ffcam.fr/reservation.html", "structure:'112'")[0]
    assert_equal "warn", LinkCheck.verdict(t.("booking", "https://x.ffcam.fr/reservation.html"), "https://x.ffcam.fr/reservation.html", "travaux")[0]
    assert_equal "err", LinkCheck.verdict(t.("site", "https://inconnu.ffcam.fr/"), "https://www.ffcam.fr/", "")[0]
    assert_equal "ok", LinkCheck.verdict(t.("site", "https://refugelaval.com/"), "https://www.refugelaval.com/", "")[0]
  end

  def test_link_failures
    assert_equal "warn", LinkCheck.failure("HTTPError: HTTP Error 403: Forbidden")[0] # refuses robots
    assert_equal "warn", LinkCheck.failure("HTTPError: HTTP Error 429: Too Many Requests")[0]
    assert_equal "err", LinkCheck.failure("HTTPError: HTTP Error 404: Not Found")[0]
    assert_equal "err", LinkCheck.failure("URLError: <urlopen error [Errno -2] Name or service not known>")[0]
    # a site checked by hand (catalog/manual/link_exceptions.json): a remark until the exception runs out
    excs = { "refuges.fr" => { "checked" => "2026-12-01", "until" => "2027-03-01" } }
    e403 = "HTTPError: HTTP Error 403: Forbidden"
    assert_equal ["info", "le site refuse les robots (HTTP Error 403), lien vérifié à la main le 01/12/2026 (exception jusqu'au 01/03/2027)"],
                 LinkCheck.failure(e403, "https://www.refuges.fr/a/b", excs, "2027-03-01")
    assert_equal "warn", LinkCheck.failure(e403, "https://refuges.fr/", excs, "2027-03-02")[0] # expired
    assert_includes LinkCheck.failure(e403, "https://refuges.fr/", excs, "2027-03-02")[1], "exception expirée le 01/03/2027"
    assert_equal "warn", LinkCheck.failure(e403, "https://autre.fr/", excs, "2027-01-01")[0]
    assert_equal "err", LinkCheck.failure("HTTPError: HTTP Error 404: Not Found", "https://refuges.fr/", excs, "2027-01-01")[0] # only refusals are excused
  end

  def test_link_treated
    # a known « à vérifier » handled by hand (urls of catalog/manual/link_exceptions.json): a remark until `until`
    url = "https://x.ffcam.fr/reservation.html"
    done = { url => { "checked" => "2026-12-02", "until" => "2027-06-30", "note" => "fermé pour travaux" } }
    warn = ["warn", "la page ne montre pas ce refuge (pas de widget de réservation)"]
    assert_equal ["info", "traité le 02/12/2026 : fermé pour travaux (jusqu'au 30/06/2027)"], LinkCheck.apply_treated(*warn, url, done, "2027-06-30")
    expired = LinkCheck.apply_treated(*warn, url, done, "2027-07-01")
    assert_equal "warn", expired[0]
    assert_includes expired[1], "traité jusqu'au 30/06/2027 (fermé pour travaux), à revérifier"
    assert_equal warn, LinkCheck.apply_treated(*warn, "https://y.ffcam.fr/reservation.html", done, "2027-01-01") # exact URL only
    assert_equal ["err", "HTTP Error 404"], LinkCheck.apply_treated("err", "HTTP Error 404", url, done, "2027-01-01") # errors never excused
    assert_equal ["ok", ""], LinkCheck.apply_treated("ok", "", url, done, "2027-01-01")
    # the real file: valid entries
    LinkCheck.treated.each_value { |t| assert t["checked"] <= t["until"] && !t["note"].to_s.empty? }
  end

  def test_season_sentences
    html = <<~HTML
      <html><head><style>p{}</style><script>var mars = "ouvert";</script></head><body>
      <nav><a href="/">Accueil</a> <span>fermer</span></nav>
      <h2>Dates d'ouverture</h2>
      <p>Le refuge est gard&eacute; du 21 mars &agrave; d&eacute;but mai. Pensez &agrave; r&eacute;server&nbsp;! Les chiens sont accept&eacute;s.</p>
      <div>R&eacute;ouverture juin 2027</div><div>R&eacute;ouverture juin 2027</div>
      <p>L&rsquo;ancien refuge reste ouvert hors gardiennage.</p><p>Photos de l'été dernier</p>
      </body></html>
    HTML
    assert_equal ["Dates d'ouverture", "Le refuge est gardé du 21 mars à début mai.", "Réouverture juin 2027",
                  "L'ancien refuge reste ouvert hors gardiennage."], SeasonWatch.sentences(html)
    # a JSON answer (refuges.info API): every string, one line per line
    json = { "properties" => { "nom" => "Habert", "remarque" => { "valeur" => "Ouvert du 15 janvier au 15 octobre" },
                               "description" => { "valeur" => "Capacité d'accueil: 38\nOuvert du 15 janvier au 15 octobre" } } }.to_json
    assert_equal ["Ouvert du 15 janvier au 15 octobre"], SeasonWatch.sentences(json)
    assert_equal ["Fermé en mai, au revoir"], SeasonWatch.sentences("{pas du json} <p>Fermé en mai, au revoir</p>")
  end

  def test_season_compare_accept_issue
    hut = { "id" => "MANUAL-x", "name" => "Refuge X", "guarded" => [%w[01-15 10-15]], "watch" => %w[https://ri/x https://x.fr/] }
    seen = { "https://ri/x" => ["Ouvert du 15 janvier au 15 octobre"], "https://x.fr/" => ["Gardé l'été"] }
    file = SeasonWatch.accept({ "_comment" => "c", "huts" => {} }, [hut], [], seen, "2026-12-13")
    assert_equal({ "name" => "Refuge X", "checked" => "2026-12-13", "pages" => seen }, file["huts"]["MANUAL-x"])
    assert_equal "c", file["_comment"]
    assert_equal "ok", SeasonWatch.compare(hut, seen, file)["state"]
    # the dates change on one site: the sentences that appear and disappear
    changed = seen.merge("https://ri/x" => ["Ouvert du 1er février au 15 octobre"])
    row = SeasonWatch.compare(hut, changed, file)
    assert_equal "warn", row["state"]
    page = row["pages"][0]
    assert_equal [["Ouvert du 1er février au 15 octobre"], ["Ouvert du 15 janvier au 15 octobre"]], [page["new"], page["gone"]]
    assert_equal "ok", row["pages"][1]["state"]
    body = SeasonWatch.issue_body([row])
    assert_includes body, "| Refuge X | 15/01 → 15/10 | https://ri/x | **nouveau** : « Ouvert du 1er février au 15 octobre »<br>**disparu** : « Ouvert du 15 janvier au 15 octobre » |"
    refute_includes body, "https://x.fr/"
    # a page that does not answer: err, with the same issue key whatever the message
    down = ->(msg) { SeasonWatch.compare(hut, seen.merge("https://x.fr/" => { "error" => msg }), file) }
    assert_equal "err", down.("TimeoutError: x")["state"]
    assert_includes SeasonWatch.issue_body([down.("TimeoutError: x")]), "page injoignable : TimeoutError: x"
    assert_equal SeasonWatch.issue_key([down.("TimeoutError: x")]), SeasonWatch.issue_key([down.("ConnectionReset: y")])
    refute_equal SeasonWatch.issue_key([row]), SeasonWatch.issue_key([down.("TimeoutError: x")])
    # a page added to "watch" after the last check, a hut never checked
    assert_equal "page jamais vérifiée", SeasonWatch.compare(hut.merge("watch" => hut["watch"] + ["https://new/"]), seen.merge("https://new/" => []), file)["pages"][2]["msg"]
    assert_equal %w[warn warn], SeasonWatch.compare(hut, seen, { "huts" => {} })["pages"].map { |p| p["state"] }
    assert_includes SeasonWatch.issue_body([SeasonWatch.compare(hut.merge("guarded" => nil), changed, file)]), "aucune (« sur demande » toute l'année)"
    # accept: refused when a page did not answer (nothing written), or for a hut without "watch"
    assert_raises(ArgumentError) { SeasonWatch.accept({ "huts" => {} }, [hut], [], seen.merge("https://x.fr/" => { "error" => "e" })) }
    assert_raises(ArgumentError) { SeasonWatch.accept({ "huts" => {} }, [hut], ["MANUAL-y"], seen) }
  end

  def test_season_watch_files
    # every watched hut has seasons and a reference for each of its pages; "watch" stays out of the catalog
    huts = SeasonWatch.huts
    refute_empty huts
    ref = SeasonWatch.load["huts"]
    huts.each do |h|
      assert h["guarded"], "#{h['id']}: watch without guarded"
      assert_equal h["watch"].sort, ref.fetch(h["id"])["pages"].keys.sort, "#{h['id']}: run bin/check-links --accept-seasons #{h['id']}"
    end
    assert(Couchette.manual_huts.none? { |h| h.key?("watch") })
  end

  def test_link_targets
    hut = { "id" => "RP-x", "name" => "Refuge X", "portal" => "REFUGEPRO", "site" => "https://refuge-pro.com/embed/calendrier/x", "website" => "https://x.fr/" }
    assert_equal [%w[site https://x.fr/], %w[booking https://refuge-pro.com/embed/calendrier/x]],
                 LinkCheck.targets([hut], {}, {}).map { |r| [r["kind"], r["url"]] }
  end

  def test_page_targets
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "a-propos.html"), <<~HTML)
        <link href="https://fonts.googleapis.com/css2?family=Inter" rel="stylesheet">
        <a href="https://www.ffcam.fr/periode-hors-gardiennage.html" target="_blank">mode d'emploi</a>
        <a class="gh" href="https://github.com/jor-di/ffcam-huts">code</a> <a href="../releves/">relevés</a>
        <a href="https://www.ffcam.fr/periode-hors-gardiennage.html">encore</a> <a href="${esc(h.site)}">x</a>
      HTML
      got = LinkCheck.page_targets(dir)
      assert_equal %w[https://www.ffcam.fr/periode-hors-gardiennage.html https://github.com/jor-di/ffcam-huts], got.map { |t| t["url"] }
      assert_equal ["Page « À propos »", "page"], got.first.values_at("name", "kind")
      assert_equal "ok", LinkCheck.verdict(got.first, "https://www.ffcam.fr/periode-hors-gardiennage.html", "")[0]
    end
    assert_includes LinkCheck.page_targets.map { |t| t["url"] }, "https://www.ffcam.fr/periode-hors-gardiennage.html" # the real templates
  end

  def test_catalog_drift
    hut = ->(id, portal, name = "Refuge #{id}") { { "id" => id, "portal" => portal, "name" => name } }
    catalog = [hut.("A", "FFCAM"), hut.("B", "VANOISE"), hut.("M", "OPENSYSTEM"), hut.("W", "WPBS"), hut.("C", "FFCAM")]
    listed = [hut.("A", "FFCAM"), hut.("N", "FFCAM", "Chalet N Non Gardé (FFCAM)"), hut.("X", "FFCAM")]
    drift = CatalogCheck.drift(listed, catalog, %w[M W], %w[X])
    assert_equal %w[N], drift["new"].map { |h| h["id"] } # X: archived
    assert_equal %w[B C], drift["gone"].map { |h| h["id"] } # M, W: listed by hand
    body = CatalogCheck.body(drift, { "B" => { "name" => "Refuge B" } })
    assert_includes body, "| Chalet N Non Gardé | `N` | FFCAM |"
    assert_includes body, "| Refuge B | `B` | VANOISE | connu fermé pour la saison (seasonal_closures.json) |"
    assert_includes body, "| Refuge C | `C` | FFCAM |  |"
    assert_equal({ "new" => [], "gone" => [] }, CatalogCheck.drift(listed.first(1), catalog.first(1), [], []))
  end

  def test_issue_sync_without_token_only_prints
    env = %w[GITHUB_TOKEN GITHUB_REPOSITORY].to_h { |k| [k, ENV.delete(k)] }
    out = capture_io { assert_equal :local, GitHubIssues.sync(label: "x", title: "X", body: "problème") }
    assert_includes out[1], "problème"
  ensure
    env.each { |k, v| v ? ENV[k] = v : ENV.delete(k) }
  end
end
