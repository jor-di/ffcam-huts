# A hut's own booking site with a public /api/dispo endpoint (Refuge du Nant du Beurre). Loaded by couchette.rb.

module Couchette
  # Portal "DISPO": huts of catalog/manual/manual_huts.json with a "dispo" URL, the endpoint their own booking
  # page calls (refugedunantdubeurre.fr, December 2026):
  #   GET <dispo>?from=YYYY-MM-DD&to=YYYY-MM-DD      (`to` excluded: the night of `to` is not returned)
  #   {"ok": true, "capaciteParDefaut": 36, "jours": [{"nuit": "2026-12-13", "quota": 36, "prises": 2,
  #    "restantes": 34, "ferme": false, "motif": null, "listeAttente": 0}, ...]}
  # "ferme": closed (outside the keeper's season); a full open night offers a waiting list on the site.
  # From `date` to the end of the next month, like the other sources (the history covers that span).
  def fetch_dispo_availability(url, date)
    to = Date.new(date.year, date.month, 1).next_month(2)
    data = JSON.parse(get_url("#{url}?from=#{date.iso8601}&to=#{to.iso8601}"))
    raise "dispo API: #{data['message'] || 'ok is false'}" unless data["ok"]
    out = { "free" => {}, "capacity" => {}, "opening" => {}, "booking" => {} }
    data.fetch("jours", []).each do |j|
      day = j["nuit"]
      out["free"][day], out["capacity"][day] = j["restantes"], j["quota"]
      out["opening"][day] = Py.truthy?(j["ferme"]) ? "CLOSE" : "OPEN"
      next if Py.truthy?(j["ferme"])
      out["booking"][day] = Py.truthy?(j["restantes"]) ? "online" : "waitlist"
    end
    out
  end
end
