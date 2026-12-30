# Dernière couchette — handover

_État au 25/11/2026._

Dernière couchette est une carte des places libres dans les refuges de montagne pour le week-end en cours, en ligne sur [dernierecouchette.fr](https://dernierecouchette.fr/) et mise à jour automatiquement par GitHub Actions.

- **Couverture** : 173 refuges (+ 2 archivés), venant de 5 systèmes de réservation (centrale FFCAM, Open System, Refuge Pro, WP Booking System, API `/api/dispo` du site du Nant du Beurre) ou ajoutés à la main ; détail par refuge en [annexe](#annexe--source-de-chaque-refuge).
- **Code** : Ruby, bibliothèque standard seulement (aucune gem), scripts dans `bin/`, modules dans `lib/` + une page HTML Leaflet. Version : `.ruby-version` (4.0.10, utilisée par GitHub Actions) ; le code tourne aussi sur Ruby 3.1 à 3.3 (vérifié avec les tests).
- **Fréquence** (heure de Paris, lancé par cron-job.org) : de décembre à avril, toutes les heures à la minute 7 sauf de 1 h à 5 h ; de mai à novembre, une fois par jour à 7h07.
- **Historique** : chaque changement de places est conservé sur la branche `data`, pour de futures analyses (pas encore affiché).

## Sommaire

- [Architecture](#architecture)
- [Sources de données](#sources-de-données)
- [Récupérer les disponibilités : les requêtes](#récupérer-les-disponibilités--les-requêtes)
- [La carte](#la-carte)
- [Y aller sans voiture](#y-aller-sans-voiture)
- [Historique des disponibilités](#historique-des-disponibilités)
- [Mise en ligne](#mise-en-ligne)
- [Maintenance](#maintenance)
- [Accès (mot de passe public ou admin)](#accès-mot-de-passe-public-ou-admin)
- [Opérations courantes](#opérations-courantes)
- [Tests](#tests)
- [En suspens](#en-suspens)
- [Pièges connus et décisions](#pièges-connus-et-décisions)
- [Annexe : source de chaque refuge](#annexe--source-de-chaque-refuge)

## Architecture

Deux rythmes : trois scripts « de référence » lancés à la main de temps en temps, et deux scripts lancés automatiquement à chaque relevé.

```mermaid
flowchart LR
  subgraph local["De temps en temps, en local (résultats commités sur main)"]
    huts["bin/refresh-huts<br/>centrale FFCAM (4 portails) + Open System + catalog/manual/manual_huts.json<br/>→ catalog/huts.json"]
    coords["bin/refresh-coordinates<br/>OpenStreetMap + corrections<br/>→ catalog/hut_coordinates.json"]
    links["bin/refresh-links<br/>Camptocamp + Skitour<br/>→ catalog/hut_links.json"]
    huts --> coords --> links
  end
  subgraph auto["Automatique, GitHub Actions (après tests/unit.sh et tests/check.sh)"]
    avail["bin/fetch-availability --history<br/>1 requête par refuge<br/>→ latest.csv + history/"]
    build["bin/build-site<br/>templates/map.html + données<br/>(« Non Gardé » FFCAM fusionnés : lib/map_data.rb)<br/>→ site/index.html + site/releves/ + site/a-propos/"]
    protect["bin/protect-site site<br/>templates/login.html + secret SITE_PASSWORDS<br/>→ pages chiffrées"]
    avail -- CSV --> build --> protect
  end
  huts -- liste des refuges --> avail
  coords -- GPS --> build
  links -- liens --> build
  avail -- commit si changement --> data[("branche data<br/>historique")]
  protect -- déploiement --> pages(["GitHub Pages<br/>dernierecouchette.fr"])
```

Les scripts sont dans `bin/` et s'y lancent directement (`bin/<script>`, ligne `#!/usr/bin/env ruby`) ; le code qu'ils partagent est dans `lib/`. Ils lisent et écrivent leurs fichiers de données (`catalog/huts.json`, `history/`, `map.html`…) dans le dossier parent de `bin/` et `lib/`, la racine du dépôt, quel que soit le dossier courant ; seul le CSV par défaut de `bin/fetch-availability` (`availability_<date>.csv`) va dans le dossier courant : les lancer depuis la racine. Modules partagés : `lib/couchette.rb` (module `Couchette` : chemins, environnement, ligne de commande ; charge les autres), `lib/http.rb` (toutes les requêtes : politesse, essais, enregistrement / rejeu), `lib/clock.rb` (heure de Paris, `COUCHETTE_NOW`), `lib/sources.rb` (liste des refuges et aiguillage vers la source de chacun), `lib/sources/` (un fichier par système : `ffcam_centrale.rb`, `open_system.rb`, `refuge_pro.rb`, `wpbs.rb`), `lib/weekends.rb` (nuits du week-end affiché), `lib/history.rb` (historique), `lib/fetch_log.rb` (journal des relevés), `lib/map_data.rb` (parties non gardées FFCAM, pour la carte), `lib/py.rb` (formats d'écriture des fichiers, voir [décisions](#pièges-connus-et-décisions)), `lib/difflib.rb` (similarité des noms).

Rangement : `bin/` (scripts), `lib/` (code partagé), `catalog/` (listes de refuges produites par les `bin/refresh-*`), `catalog/manual/` (fichiers tenus à la main), `templates/` (pages HTML remplies par `bin/build-site` et `bin/protect-site`), `tests/`, `deploy/`. Les fichiers de données (`catalog/`, `catalog/manual/`, `history/`) et la façon de les tenir à jour : voir [Maintenance](#maintenance).

| Fichier | Contenu | Produit par | Versionné |
| --- | --- | --- | --- |
| `templates/map.html` | la carte (HTML, CSS, JS Leaflet) | à la main | oui (main) |
| `templates/releves.html` | page de suivi des relevés | à la main | oui (main) |
| `templates/a-propos.html` | page « À propos » pour le grand public (démarche, lecture de la carte, sources avec le nombre de refuges calculé à chaque build, lien GitHub) | à la main | oui (main) |
| `templates/login.html` | écran de connexion (mot de passe seul) qui enveloppe chaque page du site (voir [Accès](#accès-mot-de-passe-public-ou-admin)) | à la main | oui (main) |
| `secrets.env` | clé Skitour (et IGN éventuelle) | à la main | **jamais** |
| `.ruby-version` | version de Ruby (GitHub Actions, mise / rbenv en local) | à la main | oui (main) |
| `tests/` | tests unitaires et rejeu hors ligne (voir [Tests](#tests)) | à la main | oui (main) |
| `availability_*.csv`, `map.html`, `releves/`, `a-propos/`, `data/`, `site/` | sorties générées | scripts | non (`.gitignore`) |
| `deploy/` | plan B VPS OVH + nginx + certbot | — | oui, jamais utilisé |

## Sources de données

Les places viennent de quatre systèmes de réservation, lus là où les refuges les publient eux-mêmes, sans clé ; le reste (GPS, liens, fonds de carte) vient de services ouverts.

| Source | Ce qu'on en tire | Accès | Particularités |
| --- | --- | --- | --- |
| [Centrale FFCAM](https://centrale.ffcam.fr/index.php) | liste des refuges + places par nuit | sans clé | voir [les requêtes](#1-centrale-ffcam-portails-ffcam-vanoise-neouvielle-boreon) |
| Portails de la centrale (`apporigin`) | refuges hors liste FFCAM | sans clé | FFCAM (115), VANOISE (+9), NEOUVIELLE (+3), BOREON (+1). Disponibles non utilisés : ENTREPYRPYRENEES (52, Espagne/Andorre), ITFFCAM (tout + Maroc). |
| Open System (Alliance Réseaux) | 12 refuges du Parc de la Vanoise (Leisse, Fond des Fours…) + 20 refuges ajoutés à la main (Goléon, Chancel, Glière, Requin, Queyras, Haut-Giffre, Pyrénées… voir [annexe](#open-system-parc-de-la-vanoise-et-ajoutés-à-la-main)) | sans clé | voir [les requêtes](#2-open-system-12-refuges-du-parc-de-la-vanoise-portal--opensystem). **Pas de capacité.** |
| [Refuge Pro](https://refuge-pro.com) | 11 refuges privés (Clarée, Vallée Étroite, Galibier, Maurienne…) : places, capacité, liste d'attente | sans clé | Calendrier « embed » que chaque refuge intègre à son site ; voir [les requêtes](#3-refuge-pro-11-refuges-portal--refugepro). ~1 an de nuits. |
| WP Booking System | Refuge de la Coire : places par nuit | sans clé | Extension WordPress dont le calendrier est dans la page du site du refuge ; voir [les requêtes](#4-wp-booking-system-refuge-de-la-coire-portal--wpbs). Deux mois (le mois en cours et le suivant). **Pas de capacité.** |
| Site du Nant du Beurre (`/api/dispo`) | Refuge du Nant du Beurre : places, capacité, fermeture, liste d'attente | sans clé | Réservation faite sur mesure sur le site du refuge (décembre 2026), dont la page appelle une API JSON publique ; voir [les requêtes](#5-api-apidispo-dun-site-de-refuge-nant-du-beurre-portal--dispo). |
| OpenStreetMap (Overpass) | GPS, altitude, site web | sans clé | Souvent surchargé : le script essaie 3 serveurs et réessaie (jusqu'à plusieurs minutes). Appariement par site `*.ffcam.fr`, puis par nom, puis corrections manuelles. |
| Nominatim (OSM) | recherche ponctuelle d'un refuge introuvable | sans clé | Utilisé à la main pour remplir `catalog/manual/coordinates_overrides.json`. |
| [Camptocamp](https://www.camptocamp.org) | lien fiche refuge | API publique | Recherche dans un rayon de 1,5 km, acceptée si < 400 m ou nom proche. 168/174 trouvés. |
| [Skitour](https://skitour.fr/api/) | lien fiche refuge | clé perso (gratuite, 1000 req/j) | `GET /api/refuges` avec en-tête `cle`. 140/174 trouvés. Les conditions demandent un lien vers skitour.fr. |
| IGN Géoplateforme | fonds Plan IGN et photo aérienne, traces ski de rando | sans clé | Détail par couche : [fonds et calques](#fonds-et-calques-de-la-carte). SCAN 25 = clé privée : code prêt, jamais testé. |
| Esri, OpenTopoMap, OSM France | fonds de carte | sans clé | `tile.openstreetmap.org` refuse les pages sans `Referer` (fichier local) : on utilise OSM France. CARTO exige désormais une clé : abandonné. |

### Fonds et calques de la carte

Tous en tuiles 256 px, chargées par le navigateur du visiteur (rien ne passe par le serveur ; seule la photo d'hiver est faite par nous). L'attribution de chacun s'affiche en bas à droite quand il est actif. Relevé le 13/12/2026.

| Couche | Fournisseur et données | Netteté | Couverture | Accès | Remarques |
| --- | --- | --- | --- | --- | --- |
| Topo clair (défaut) | Esri World Topo Map (Esri, HERE, Garmin, OpenStreetMap) | zoom 19 | monde | sans clé | |
| Satellite (plus dans la liste depuis le 30/12/2026 ; affiché sous les deux photos, là où elles s'arrêtent) | Esri World Imagery : mosaïque surtout Maxar (satellite), Earthstar Geographics aux petites échelles, photos aériennes nationales par endroits | ~30–50 cm/pixel dans les Alpes, zoom 18 | monde | sans clé | Dates de prise de vue variables selon la zone, souvent plusieurs années ; attribution Esri obligatoire. |
| Photo aérienne IGN | IGN Géoplateforme, `ORTHOIMAGERY.ORTHOPHOTOS` (BD ORTHO, avion) | ~20 cm/pixel, zoom 19 | France seulement | sans clé | Bien plus nette que le satellite Esri en montagne ; mise à jour par département tous les 3 ans environ. En Suisse et en Italie, on voit le satellite Esri dessous. |
| Photo d'hiver | Copernicus, Sentinel-2B (niveau L1C), prise le 19/03/2026 | 10 m/pixel, zooms 7 à 14 | Alpes françaises et alentours | nos propres tuiles | Voir [Photo d'hiver](#photo-dhiver). N'est dans la liste que si `bin/build-site` connaît l'adresse des tuiles (`--winter-tiles`). |
| Plan IGN | IGN Géoplateforme, `GEOGRAPHICALGRIDSYSTEMS.PLANIGNV2` | zoom 19 | France (monde aux petites échelles) | sans clé | |
| Relief | OpenTopoMap (OpenStreetMap + relief SRTM), CC-BY-SA | zoom 17 | monde | sans clé | |
| OpenStreetMap France | tuiles d'OSM France | zoom 20 | monde | sans clé | Remplace `tile.openstreetmap.org`, qui refuse les pages sans `Referer`. |
| IGN SCAN 25 | IGN Géoplateforme, `GEOGRAPHICALGRIDSYSTEMS.MAPS.SCAN25TOUR` (cartes papier 1:25 000) | zoom 16 | France | clé IGN privée (`--ign-key`) | Code prêt, jamais testé ; la clé finit dans la page. |
| Calque « Traces ski de rando » | IGN Géoplateforme, `TRACES.RANDO.HIVERNALE` | zooms 6 à 16 | France | sans clé | Servies en bleu (constaté le 13/12/2026 ; elles l'étaient en rouge, d'où un filtre CSS qui les recolorait, retiré ce jour-là). |
| Calque « Pentes > 30° » | IGN Géoplateforme, `GEOGRAPHICALGRIDSYSTEMS.SLOPES.MOUNTAIN` (carte des pentes, d'après le MNT LiDAR HD 5 m lissé à 2 m) | zooms 0 à 16 | France (gros pavés au-delà) | sans clé | 4 classes : 30–35°, 35–40°, 40–45°, 45° et plus (jaune, orange, rouge, rose). Opacité réglable, retenue dans le navigateur (`dc-slope-op`). |
| Relief de la vue 3D | Terrain Tiles (Mapzen, données ouvertes AWS, format Terrarium : SRTM et autres sources fusionnées) | ~30 m dans les Alpes, zoom 14 au plus | monde | sans clé | Seulement en 3D (MapLibre GL 5.24.1 depuis cdnjs, chargé au premier clic sur « 3D »). Le relief IGN existe (`ELEVATION.ELEVATIONGRIDCOVERAGE.HIGHRES`, plus fin) mais en BIL 32 bits, que MapLibre ne lit pas tel quel. |

### Photo d'hiver

Aucune photo d'hiver nette et gratuite n'existe (l'IGN et Esri choisissent des images sans neige) : `bin/build-winter-photo` fabrique la nôtre avec Sentinel-2, un seul passage par beau temps, le **19/03/2026** (Sentinel-2B, L1C, lu sans clé dans l'archive publique de Google). C'est un décor : elle ne suit pas l'enneigement du moment.

- **Source** : « Contient des données Copernicus Sentinel modifiées (2026) ». La carte n'affiche que « Copernicus », par choix (29/12/2026) ; la date est dans l'info-bulle du fond, dans la liste.
- **L1C, pas L2A** : la L2A corrige l'éclairage des pentes, ce qui délave les ombres et borde les crêtes de reflets (neige « en plastique »).
- **Limites** : flou de près ; nuages sur le versant italien du Mercantour. Autour, et de très loin, la photo Esri est affichée dessous.
- **Se repérer** : par-dessus, les routes et les noms de la carte vectorielle IGN du mode épopée (`groundMarks`, `epoVector`), en 3D ; à plat, les noms seuls, à partir du zoom 13 (tuiles IGN `GEOGRAPHICALNAMES.NAMES`), ses routes en tuiles étant trop lourdes à l'œil. « © IGN » s'ajoute alors à « Copernicus ».
- **Mode épopée** : sa neige est posée sur le fond « Épopée », le fond par défaut du mode (choix du 30/12/2026). `epoSnowSource` recolore chaque tuile dans le navigateur (protocole `epo-snow:`) : seule la neige est gardée, reconnue à sa couleur (claire au soleil, bleutée à l'ombre), redessinée du bleu nuit au bleu glacé (`EPO_SNOW_RAMP`) ; plus blanche, elle effaçait les arcs et les traces cyan. Elle s'atténue de près et s'efface au bord de la photo. Limite : certaines faces très à l'ombre passent pour sans neige. Sans les tuiles, le fond est le même, sans neige. La photo entière reste dans la liste ; choisie dans le mode, elle est moins assombrie que les autres fonds (`epoPaint`, `epoTint`) et les traces de ski y sont bleu nuit (`epoSkiShow`). Un fond choisi dans la liste est gardé jusqu'au rechargement de la page.
- **Refaire les tuiles** : `bin/build-winter-photo` (avec `uv` ; 5 Go téléchargés, 4 Go de mosaïque dans `cache/winter-mosaic.dat`, à supprimer ensuite). Résultat dans `cache/hiver/`, 28 728 fichiers, 172 Mo. Autre date : `DAY` et `SATELLITE` dans le script, `WINTER_DAY` dans `templates/map.html`.
- **Publier** : les tuiles sont dans un dépôt à part, public, [`jor-di/winter-alps-tiles`](https://github.com/jor-di/winter-alps-tiles), servi par son GitHub Pages (branche `main`) : dans ce site, elles alourdiraient chaque relevé. Un dossier par date (`2026-03-19/`) ; `update.yml` donne son adresse à l'étape « Build the map » (`WINTER_TILES`), sans elle le fond n'est pas proposé. Nouvelle photo : copier `cache/hiver/` dans un nouveau dossier du dépôt, pousser, puis changer l'adresse. Limites de GitHub Pages : 1 Go par site, 100 Go de trafic par mois.
- **Essayer en local** : `bin/build-site --winter-tiles hiver/ -o <dossier>/index.html`, un lien `<dossier>/hiver` vers `cache/hiver`, puis un petit serveur web (`python3 -m http.server`).

## Récupérer les disponibilités : les requêtes

Cinq systèmes, un appel par refuge et par relevé (par page pour WP Booking System), choisi selon le champ `portal` du refuge dans `catalog/huts.json` (code : `Couchette.fetch_availability` dans `lib/sources.rb`, un fichier par système dans `lib/sources/`). Aucun ne demande de clé ni de cookie. Les requêtes passent toutes par `Couchette.polite` : 2 simultanées au plus et 0,3 s entre deux départs par site.

### 1. Centrale FFCAM (portails FFCAM, VANOISE, NEOUVIELLE, BOREON)

**Liste des refuges d'un portail** — GET, une fois par portail :

```
GET https://centrale.ffcam.fr/index.php?mode=FORM&_lang=FR&init=1&apporigin=FFCAM
```

La page HTML contient une ligne `structuresList = {"BK_STRUCTURE:85": {...}, ...};` (extraite par regex puis JSON) : `name`, `shortName`, `structureType`, `email` obfusqué, `maxPax`, `maxDays`, `bookingDelay`, `productsCategories`. Remplacer `apporigin` pour un autre portail ; un refuge présent dans plusieurs portails est gardé avec le premier de la liste.

**Places d'un refuge** — POST, formulaire :

```
POST https://centrale.ffcam.fr/index.php?
action=availability
apporigin=FFCAM            # un portail qui liste ce refuge
structure=BK_STRUCTURE:22
productCategory=nomatter   # tous types d'hébergement confondus
pax=1
date=2026-11-21            # aujourd'hui par défaut
```

La réponse est la page HTML du calendrier ; on en extrait trois objets JS (une ligne chacun) :

```
BK.availability      = {"2026-11-21": 24, ...}         # places libres
BK.totalAvailability = {"2026-11-21": 24, ...}         # « capacité » : suit les places libres, pas la taille du refuge
BK.openingCalendar   = {"2026-11-21": "OPEN", ...}     # OPEN | CLOSE | UNGUARDED | UNKNOW
```

- Couverture : le mois de `date` et le mois suivant, en entier. Pour un refuge pas encore réservable, le serveur décale souvent ces deux mois vers ses premières dates réservables.
- Demander avec un `apporigin` qui ne liste pas le refuge renvoie des données vides ou incohérentes : d'où le champ `portal`.
- Réservable = `opening == OPEN` et places > 0.

### 2. Open System (12 refuges du Parc de la Vanoise, `portal = OPENSYSTEM`)

**Découverte des refuges** (dans `bin/refresh-huts`, via `Couchette.fetch_opensystem_huts`) : la page d'accueil de [refuge-leisse.vanoise.com](https://refuge-leisse.vanoise.com/) liste les autres refuges du Parc (`https://refuge-xxx.vanoise.com`). Sur chaque site, le widget de réservation porte l'id produit :

```
AllianceReseaux.Widget.Instance("Produit", { idPanier: "AGwCAAA", idIntegration: "1110", ui: "OPRF-92948" })
```

Pas d'`OPRF` sur la page = refuge qui réserve via la centrale FFCAM (Arpont, Orgère, Valette) : ignoré ici. L'id stocké dans `catalog/huts.json` est `OPRF-92948`.

**Places d'un refuge** — GET, réponse JSONP (le paramètre `callback` est facultatif) :

```
GET https://etape-rest.for-system.com/index.aspx/index.aspx?ref=json-planning-refuge&q=92948,2027-03-07

([{"id":92948,"datemini":"2026-11-24",
   "planning":[{"s":0,"f":1,"d":15}, ..., {"s":25,"f":0,"d":0}, ..., {"s":32,"f":0,"d":-14}]}])
```

- `planning` = 30 jours, **de q−15 à q+14** (q = la date demandée), du plus ancien au plus récent.
- Le jour d'une entrée = **q − d** (`d` = jours *avant* q : 15 pour le premier, 0 pour q, −14 pour le dernier).
- `s` = places libres ; `f` = 1 si fermé ; `datemini` = première date réservable. **Aucune capacité** : la carte affiche « N places » sans total.
- Le script demande q = aujourd'hui + 15, pour couvrir d'aujourd'hui à J+29 (les deux week-ends affichés y sont toujours).
- Vérifié sur la Leisse : fermé le 19/02/2027, ouvert le 20/02 avec 25 places, comme annoncé sur son site.

### Format commun en sortie

Les méthodes de chaque système renvoient le même hash, ce qui permet au reste (CSV, historique, carte) de ne pas distinguer les systèmes :

```
{"free": {"2026-11-21": 24, ...}, "capacity": {"2026-11-21": 24 ou None, ...}, "opening": {"2026-11-21": "OPEN", ...}}
```

Pour ajouter un nouveau système : un fichier dans `lib/sources/` (chargé par `lib/couchette.rb`) avec une méthode de `Couchette` qui renvoie ce hash, un `portal` dédié dans `catalog/huts.json`, et une branche dans `Couchette.fetch_availability` (`lib/sources.rb`).

### Mode de réservation d'une nuit (`booking`)

La centrale FFCAM dit aussi, nuit par nuit, **comment** réserver, via les classes CSS des cases du calendrier renvoyé (`<div class="day …"><a data-date="2026-12-12" …>`, lu par `Couchette.booking_modes`) :

| Classe de la case | `booking` | Signification |
| --- | --- | --- |
| `day dispo` | `online` | réservable en ligne |
| `day complet waitinglistday` | `waitlist` | complet, inscription en liste d'attente possible |
| `day completWeb completWebInfo` | `phone` | plus vendu en ligne (souvent ce soir, après le délai de réservation) : « Réserver par téléphone / mail » |

Refuge Pro fournit l'équivalent, WP Booking System en partie (voir plus bas). Les refuges `MANUAL` ne sont pas interrogés : toutes leurs nuits valent `request`. Open System ne fournit pas cette information.

| Source | `online` | `waitlist` | `phone` | `request` |
| --- | --- | --- | --- | --- |
| Centrale FFCAM | `day dispo` | `waitinglistday` | `completWeb` | — |
| Refuge Pro | places > 0 | complet + `waitlistEnabled` | délai dépassé, saison pas encore ouverte | — |
| WP Booking System | réservable, « N pl. » affiché | — | — | réservable sans nombre de places affiché |
| `/api/dispo` (DISPO) | `restantes` > 0 | complet (le site propose la liste d'attente) | — | — |
| Open System | — (rien) | — | — | — |
| `MANUAL` | — | — | — | toutes les nuits |

### 3. Refuge Pro (11 refuges, `portal = REFUGEPRO`)

Refuge Pro est le logiciel de réservation que ces refuges utilisent ; il fournit un calendrier à intégrer dans le site du refuge. On lit cette page « embed » (pas la vitrine tierce refuge.camp, ni son API) :

```
GET https://refuge-pro.com/embed/calendrier/refuge-de-terre-rouge
```

C'est une page Next.js : ses données sont dans des blocs `self.__next_f.push([1,"…"])`. Une fois concaténés et décodés, on y trouve un objet JSON `"availability": {…}` (lu avec `Py.raw_decode`, qui lit un objet JSON à partir d'une position et ignore la suite) :

```
{"defaultCapacity":35, "bookingCutoffDays":1, "waitlistEnabled":true,
 "nextSeasonOpening":{"premiereNuit":"2027-06-12","ouvreLe":"2027-01-15"},
 "openingRanges":[{"from":"2027-01-09","to":"2027-04-10"}, …],
 "data":[{"date":"2027-01-23","capacity":35,"booked":35,"free":0,"status":"open","isFull":true}, …]}
```

- `data` couvre **environ un an** (346 nuits), avec capacité, réservé et libre par nuit. Un jour ouvert avec `"unguarded": true` (réservable sans gardien : Ricou jusqu'au 25/12/2026, par exemple) donne `UNGUARDED` au lieu de `OPEN`, places et mode de réservation gardés : « Non gardé » sur la carte, réservable dans le CSV.
- `booking` : complet + `waitlistEnabled` → `waitlist` ; nuit avant aujourd'hui + `bookingCutoffDays`, ou au-delà de `premiereNuit` tant que `ouvreLe` n'est pas passé → `phone` (places mises à 0) ; sinon `online`.
- Le slug est l'adresse du calendrier ; il est noté dans `catalog/manual/manual_huts.json` (champ `refugepro`). Il n'y a pas de liste publique des refuges Refuge Pro : les 11 slugs ont été trouvés en essayant le nom du refuge (`chardonnet`, `refuge-du-clot-des-vaches`…) ; une page inexistante répond 404.
- La page donne aussi le téléphone du refuge (`telephoneRefuge`) mais **pas sa position** : position et altitude viennent d'OpenStreetMap (Nominatim), notées dans `catalog/manual/manual_huts.json`.
- Sur la carte : ce calendrier = bouton « Résa » (icône calendrier) ; le site propre du refuge (champ `website`, quand il existe) = bouton « Site du refuge ».
- **Pas de vitrine tierce** : ces refuges sont aussi vendus sur refuge.camp (même éditeur), qu'on n'utilise pas ; on lit le calendrier du refuge.

### 4. WP Booking System (Refuge de la Coire, `portal = WPBS`)

[WP Booking System](https://www.wpbookingsystem.com/) (extension WordPress « wp-booking-system-premium ») affiche un calendrier dans une page du site du refuge. Le calendrier est rendu côté serveur, dans le HTML de la page :

```
GET https://www.refugedelacoire.fr/reservations-hiver/

<div class="wpbs-container ... wpbs-calendar-12 " data-id="12" data-months_to_show="2"
     data-current_year="2026" data-current_month="11" data-changeover_start="58" data-changeover_end="59" ...>
  <div class="wpbs-date wpbs-legend-item-66 wpbs-is-bookable " data-year="2026" data-month="11" data-day="28" ...>
     ... <span class="wpbs-inventory">1 pl.</span> ...
  ...
  <div class="wpbs-legend"><div class="wpbs-legend-item"><div class="wpbs-legend-item-icon wpbs-legend-item-icon-66" ...>
     <span class=wpbs-legend-item-name>Disponible (non-gardé)</span></div> ...
```

- Une case par jour : `wpbs-legend-item-<n>` = l'état du jour, `wpbs-is-bookable` = sélectionnable, `wpbs-inventory` = places restantes (« N pl. », ou `wpbs-full` « Complet » ; souvent absent sur les jours passés).
- Les noms des états sont lus dans la légende du calendrier (les numéros changent d'un site et d'un calendrier à l'autre) et classés par sens (`Couchette.wpbs_meaning`) : « Disponible… » = disponible, « Complet » = complet, « Non-disponible », « Voir refuge été », « Fermé » = fermé. Coire, calendrier 12 : 56 « Disponible (selon conditions) », 66 « Disponible (non-gardé) », 57 « Complet », 60 « Voir refuge été », 67 « Non-disponible » ; 58 et 59 (`data-changeover_start` / `_end`, absents de la légende) = début et fin d'une réservation sur plusieurs jours : la nuit du début est prise, celle de la fin est libre.
- Règles (`Couchette.parse_wpbs`), dans l'ordre, jours passés ignorés : inventaire « Complet » ou « 0 pl. » → `OPEN`, 0 place (complet) ; état fermé → `CLOSE` ; réservable avec « N pl. » → `OPEN`, N places, `online` ; état complet (dont début de réservation) → `OPEN`, 0 ; non réservable → `CLOSE` ; **réservable sans nombre de places affiché → `OPEN`, places inconnues (vide), `request`** (affiché « Sur demande » : on sait que la nuit est ouverte, pas combien il reste de places). « Disponible (non-gardé) » (`Couchette.wpbs_meaning` → `:unguarded`) donne `UNGUARDED` au lieu de `OPEN` sur un jour réservable : la carte l'affiche « Non gardé » avec ses places (`night()` : `UNGUARDED` + un mode de réservation), et le CSV le compte réservable. Un jour complet ou de changement de réservation (58 / 59) ne dit pas si le refuge est gardé : il prend l'état de son propre statut s'il le dit (« non-gardé » complet par l'inventaire), sinon du dernier jour avant lui dont le statut le dit (« selon conditions » = gardé, « non-gardé »), sinon du premier après ; non gardé, il devient `UNGUARDED` (complet : mode `online`, 0 place), affiché « Non gardé · Complet » (avant le 07/12/2026, ces nuits sortaient « gardé », ex. Coire le 12/12 alors que le refuge était passé en non gardé). À la Coire, la réservation est obligatoire toute l'année : l'encart FFCAM « lit non garanti » ne s'affiche que pour les refuges de la centrale.
- Pas de capacité (comme Open System) : la carte affiche « N places » sans total.
- Couverture : les mois présents dans la page seulement (Coire : le mois en cours et le suivant, assez pour les deux week-ends affichés). Les autres mois sont chargés par le site via `admin-ajax.php` : non utilisé.
- Page sans calendrier `wpbs-container`, ou calendrier sans aucune case datée → erreur (`err` sur `/releves/`, « RuntimeError: no WP Booking System calendar on <url> » / « no day in the WP Booking System calendar of <url> »).
- Configuration dans `catalog/manual/manual_huts.json`, champ `wpbs` : une liste de pages `[{"url": "…", "calendars": [14]}]` (`calendars` facultatif : sinon tous les calendriers de la page) ; un jour présent dans plusieurs calendriers ou pages est pris dans le premier. Une requête par page.
- **Été pas encore lu** : la page [réservations été](https://www.refugedelacoire.fr/reservations-ete/) a deux calendriers (14 et 15, à partir de juin 2027, autres numéros d'états : 70, 74, 76, 80). Il suffira d'ajouter la page à `wpbs` quand on saura comment combiner ses deux calendriers (aujourd'hui : le premier l'emporte, sans addition des places).
- Sur la carte : la page de réservation = bouton « Résa » (icône calendrier) ; le site du refuge (champ `website`) = « Site du refuge ».

### 5. API `/api/dispo` d'un site de refuge (Nant du Beurre, `portal = DISPO`)

Depuis décembre 2026, le Refuge du Nant du Beurre a sa propre réservation en ligne sur [refugedunantdubeurre.fr](https://refugedunantdubeurre.fr/#reservation), un outil fait sur mesure. Sa page appelle une API JSON publique, que l'on lit (`Couchette.fetch_dispo_availability`, `lib/sources/dispo.rb`) :

```
GET https://refugedunantdubeurre.fr/api/dispo?from=2026-12-07&to=2027-02-01      (`to` exclu)
{"ok": true, "capaciteParDefaut": 36, "jours": [{"nuit": "2026-12-13", "quota": 36, "prises": 2, "restantes": 34,
 "ferme": false, "motif": null, "listeAttente": 0}, ...]}
```

- Une requête par relevé, d'aujourd'hui à la fin du mois suivant. Places = `restantes`, capacité = `quota` (vraie capacité, gardée sur la carte).
- `ferme` → `CLOSE` (hors saison de gardiennage : plus besoin de `"guarded"`) ; ouvert avec des places → `online` ; complet → `waitlist` (le site propose de s'inscrire sur liste d'attente pour une nuit complète ; `listeAttente` = nombre d'inscrits, non utilisé).
- `"ok": false` → erreur (« RuntimeError: dispo API: <message> »).
- Configuration : champ `"dispo"` (URL de l'API) dans `catalog/manual/manual_huts.json` ; `site` = la page de réservation (bouton « Résa »), `website` = l'accueil. Id gardé `MANUAL-nant-du-beurre` (historique et liens inchangés).
- Le paramètre `lot=` (lots réservés à des agences) n'est pas utilisé. D'autres refuges pourraient avoir le même outil (`/api/dispo`, `/api/bo/…`) : il suffirait de leur donner un champ `dispo`.

### 6. Refuges sans réservation en ligne lisible (`portal = MANUAL`)

Selle, Habert d'Aiguebelle : ajoutés à la main dans `catalog/manual/manual_huts.json`, avec position (refuges.info), site, téléphone et email pris sur leur propre site. Pas de requête : leurs nuits valent `request` pendant leurs saisons de gardiennage (`"guarded"`), `CLOSE` en dehors.

**Saisons de gardiennage (`"guarded"`)** : liste de périodes `[["MM-DD", "MM-DD"], ...]`, bornes comprises, une période pouvant passer le nouvel an (`["12-12", "03-28"]`) ; testée par `Couchette.guarded_on?` (`lib/sources.rb`). Deux usages : un refuge sans réservation en ligne (`MANUAL`) est fermé hors saison au lieu d'être « sur demande » ; un refuge Open System dont le widget vend aussi les nuits non gardées (la Glière) a ces nuits relevées `UNGUARDED` (« Non gardé », lit non garanti). Les dates changent un peu chaque année : à revoir (voir [En suspens](#en-suspens)).

## La carte

Une seule page HTML (`templates/map.html` + les données injectées par `bin/build-site`), Leaflet 1.9.4, sans serveur, design « Crêtes » : billets de couchette en papier crème, vert sapin, thème clair uniquement.

**Panneau de gauche** (feuille glissante en bas sur téléphone)

- En-tête : logo (lits superposés + étoile), titre, date de mise à jour (lien vers /releves/), lien « à propos » (/a-propos/, page `templates/a-propos.html` écrite par `bin/build-site`), ligne de crêtes.
- Carrousel de nuits en billets : nuit choisie centrée, voisines à moitié visibles, samedi par défaut ; clic, flèches ← →, glissement au doigt.
- Chiffres clés « Sur la carte » (refuges réservables, places libres) : **limités au cadre de la carte**.
- Filtres : minimum de places (ne porte que sur les réservables ; un refuge sous le minimum n'est pas masqué mais traité comme un complet : ticket estompé, après les réservables dans la liste), « Afficher les complets » (interrupteur coché par défaut, agit aussi sur les nuits « sur demande » — liste d'attente, téléphone / mail — et sur les refuges sous le minimum ; n'apparaît que si, cette nuit, au moins un refuge est dans l'un de ces cas ; décoché, ils deviennent des points gris comme les fermés et passent en fin de liste ; bulle et fiche disent toujours ce qu'ils sont), types Gardé / Non gardé / Autre (selon la nuit choisie : « Non gardé » = la partie non gardée est affichée cette nuit, ou refuge non gardé seul ; les refuges fermés restent dans « Gardé » ; « Autre » = chalets, centres ; avec icônes ; clic sur un type quand tous sont actifs = ne garder que lui), altitude (jauge à deux poignées, par pas de 100 m, de l'altitude la plus basse à la plus haute arrondies à la centaine ; « toutes » quand elle est grande ouverte ; resserrée, elle masque les refuges sans altitude connue et le dit sous la jauge), recherche sans accents (un nom trouve le refuge même fermé ou hors du cadre).
- Liste des refuges **dans le cadre de la carte**, en petits billets ; clic = la carte vole au refuge.

**Carte**

- Marqueurs en talons de billet (places + pastille vert / orange / rouge, sablier violet pour la liste d'attente, ☎ pour téléphone / mail), fermés = point gris. Les refuges `MANUAL` (téléphone / mail seulement, jamais réservables en ligne) sont aussi un simple point gris sur la carte, mais restent « Sur demande » dans la liste et la fiche. Une nuit `UNGUARDED` de la centrale (refuge ouvert sans gardien) est libellée « Accès libre ».
- Fiche refuge : type, altitude, max par résa, une ligne par nuit, boutons « Site du refuge » et « Résa » (icône calendrier), puis Camptocamp, Skitour. Ni téléphone ni mail : le site n'est pas un annuaire, on renvoie vers le site du refuge (les contacts restent dans `catalog/` et le CSV, pas dans la carte). Les deux liens sont calculés par `MapData.links` (`lib/map_data.rb`) :
  - **Site du refuge** : le vrai site du refuge, champ `website` de `catalog/manual/manual_huts.json` (refuges Refuge Pro, Coire, Selle, Aiguebelle), sinon le site FFCAM (`<nom>.ffcam.fr`), Open System ou OSM. Jamais refuge-pro.com : sans `website`, pas de bouton. Les 11 refuges Refuge Pro ont un `website` (Marches et Chardonnet : leur page sur refugesclareethabor.com ; le Chardonnet a aussi un site en construction, refugechardonnet.wpcomstaging.com, à reprendre quand il aura une vraie adresse).
  - **Résa (icône calendrier)** (vérifié le 23/11/2026) : d'abord `catalog/manual/booking_links.json` (fait à la main : 19 refuges dont on ne peut pas deviner la page) ; sinon `<nom>.ffcam.fr/reservation.html` (widget de la centrale, refuge déjà choisi ; 80 sites sur 85 ; Platé, Étang Fourcat, Brèche de Roland, Lavey : page d'information ou fermeture pour travaux) ; pour une partie « Non Gardé », `reservation-hg.html` sur le site de son refuge gardé (widget `mode:'FORM_BOOK_HG'` avec l'id du **gardé**, que la centrale traduit en id de la partie non gardée ; alias `reservation-hors-gardiennage.html`) ; le calendrier Refuge Pro ou la page WP Booking System (`site` de `catalog/huts.json`) ; le site Open System (widget sur l'accueil) ; rien pour les refuges `MANUAL` ; en dernier recours le **lien direct de la centrale** `https://centrale.ffcam.fr/index.php?structure=<id>&mode=FORM&_lang=FR&init=1` (+ `&apporigin=VANOISE|NEOUVIELLE|BOREON` hors portail FFCAM ; marche pour tout id, page brute faite pour une iframe). Quand la nuit choisie montre la partie non gardée d'un refuge fusionné, le bouton mène à sa réservation (`winterBooking`).
  - `catalog/manual/booking_links.json` contient : Goûter et Tête Rousse non gardés (`montblanc.ffcam.fr/reservation-hg-vnmb.html`, page commune de la voie normale), Argentière et Leschaux non gardés (leur refuge gardé n'est pas dans la centrale ; `refugeleschaux`, pas `refugedeleschaux`), le site de l'Alpe de Villar d'Arène, le Sancy (pas de `reservation.html` : lien direct), et les fiches des portails Vanoise (refuges-vanoise.com), Néouvielle (visit-neouvielle.com) et Boréon (giteduboreon.com), qui portent le widget avec l'id du refuge (souvent sans le préfixe `BK_STRUCTURE:`).
- Fonds, dans l'ordre de la liste : Topo clair Esri (défaut), Plan IGN, OSM France, relief OpenTopoMap, photo aérienne IGN, photo d'hiver (si ses tuiles sont publiées), SCAN 25 si clé IGN, puis « Épopée » en mode épopée seulement ; calque « Traces ski de rando (IGN) ». Sources et netteté : [fonds et calques](#fonds-et-calques-de-la-carte).
- Échelle : en bas à droite à plat, en bas à gauche en 3D. Carte inclinée, elle n'est juste qu'au milieu de l'écran, là où MapLibre la mesure.
- Vue de départ : Alpes, du Léman aux Hautes-Alpes.

**Nuits affichées** : lundi–vendredi = vendredi, samedi, dimanche à venir ; samedi = ce soir + dimanche ; dès le dimanche = vendredi, samedi, dimanche du week-end suivant.

**Lien vers une fiche** : `#refuge=<id>` dans l'URL ouvre la fiche de ce refuge au chargement (liens de /releves/).

**Mode caché « Avant-dernière couchette »** : clic sur le logo (ou `#avant-derniere` dans l'URL) = week-end suivant, en-tête teinté crépuscule, étoile retournée. Pour le faire deviner : après 20 s sur la carte, une bulle « Psst… et le week-end d'après ? » sort du logo pendant 6 s (`showPsst`, sous le logo sur ordinateur, au-dessus sur téléphone ; un clic dessus bascule), au plus lors de 3 visites et plus jamais une fois le logo ou la bulle utilisés (clé `psst` du localStorage). Les données sont déjà dans la page (5 nuits par refuge le samedi).

**Téléphone** : tout le panneau défile d'un bloc avec un bandeau collant (titre + billets compacts), filtres dépliés par défaut, repliables avec le bouton « Filtres · n actifs », panneau jusqu'à 90 % de l'écran. Testé en simulation seulement, pas au doigt.

**Gardé / non gardé, une propriété de la nuit** : un seul marqueur par bâtiment (`templates/map.html`, `night()` ; données préparées par `lib/map_data.rb`). Pour chaque nuit :

1. le refuge gardé s'il est ouvert (réservable, sur demande ou complet) ;
2. sinon sa partie non gardée FFCAM si elle a des places : la centrale vend les « X Non Gardé » sous un id à part ; `MapData.merge_winter_rooms` les range dans leur refuge gardé (même nom après `Couchette.norm`) sous `nights[date].winter`. Sans refuge gardé dans la liste (Goûter, Tête Rousse, Argentière, Leschaux, Platé), la partie non gardée reste un refuge à part ;
3. sinon fermé. Beaucoup de refuges fermés gardent un accès libre (salle hors-sac, parfois nuitée à payer après coup, comme au Parc de la Vanoise) : ils restent affichés comme les autres fermés, par souci de cohérence.

Les nuits du cas 2 sont marquées « Non gardé » (icône à étoile, sous-titre « non gardé ») ; la fiche ajoute alors l'encart « Non gardé : réservation conseillée, lit non garanti. », d'après le [mode d'emploi hors gardiennage](https://www.ffcam.fr/periode-hors-gardiennage.html) de la FFCAM (repris dans un encart de la page « À propos »).

Où se fait la réconciliation : **uniquement à la construction de la carte**. `catalog/huts.json`, les relevés (`bin/fetch-availability`), le CSV et l'historique (branche `data`) gardent les deux ids FFCAM comme deux refuges distincts ; `bin/build-site` appelle `MapData.merge_winter_rooms` sur les données du CSV, qui retire l'entrée « Non Gardé » de la liste et range ses nuits dans le refuge gardé (`winter` par nuit, `winterId` sur le refuge) ; la page choisit ensuite nuit par nuit (`night()`). Le rapprochement se fait par le nom (`Couchette.norm` enlève « Non Gardé », « Refuge », les articles…) : si la FFCAM renomme l'un des deux, la paire n'est plus reconnue et les deux réapparaissent comme deux marqueurs (rien ne casse, mais vérifier après un `bin/refresh-huts`).

**Refuges sans capacité connue** (Open System, WP Booking System, et Centrale FFCAM) : affichés « 25 places » au lieu de « 25 / 32 », sans barre de remplissage dans la fiche. Pour la Centrale, `totalAvailability` n'est pas la taille du refuge : il vaut les places libres pour 3 309 nuits ouvertes sur 4 280 (02/12/2026 ; Trois-Fours 35/35, puis 6/6, puis 37/37), ailleurs les places libres plus quelques lits retenus. `MapData.drop_centrale_capacity` l'enlève donc de la carte pour tous les refuges de la Centrale (le CSV et l'historique le gardent). Refuge Pro donne une vraie capacité (Laval : 38 chaque nuit) et la garde.

**Catégorie « Sur demande »** (violet, affichée par défaut avec les réservables) : nuits FFCAM en liste d'attente (marqueur sablier) ou à réserver par téléphone / mail (`☎`), refuges `MANUAL` de `catalog/manual/manual_huts.json` (`☎`), et nuits WP Booking System réservables sans nombre de places affiché. La fiche donne le téléphone et l'email quand on les connaît. Les chiffres clés comptent « réservables / places » ; tous les refuges sont affichés, complets et fermés compris : les fermés, inutiles pour réserver, en petits points gris sous les autres marqueurs et en fin de liste, après les complets.

## Y aller sans voiture

**Seulement en mode épopée** (classe `epo-on` sur `<html>`) : hors de ce mode, ni billet, ni picto dans la liste.

Pour chaque refuge, comment rejoindre en hiver son départ de ski de rando en train, car ou navette. La carte le montre à deux endroits :

- **dans la liste**, un petit car bleu discret après « type · altitude », séparé par un « · », (« Accessible en transports en commun ») quand le train et le car, ou le train seul, mènent au départ ; rien quand seule la route continue après la gare ;
- **dans le billet** du [mode épopée](#mode-épopée), en bas de la carte. La fiche d'un refuge n'en dit rien : un bandeau dépliable, puis un bouton, y répétaient le billet affiché juste dessous (retirés le 29/12/2026 ; dernière version : commit `f16e2ff`). Le billet donne :
  - trois moyens avec un seul chiffre chacun : car (durée du car plus la marche finale, estimée dans la page par `tcWalkMin` avec la formule des randonneurs DIN 33466 (le plus long des deux temps, distance et dénivelé, plus la moitié de l'autre) à un rythme de skieur de randonnée plutôt que de marcheur : 5 km/h à plat, 450 m/h en montée, 1000 m/h en descente, arrondi à 5 min ; sans l'attente aux correspondances), stop (minutes ; les km et le prix estimé d'un taxi dessous) et vélo (D+ ; les km et les pentes moyenne et max dessous, calculées sur les montées du profil ; la pente max porte sur un pas du profil, la distance divisée par 40, soit ~500 m pour 20 km). Un moyen absent est en pointillé ;
  - chaque départ du refuge, avec son propre trajet, calculé par `Transit.plan_all` comme s'il était le seul (`others` dans `hut_transit.json`, avec les durées de car). Les sources sont sur la page « À propos ».

  Le prix du taxi est une fourchette calculée dans la page (`tcTaxi`), pas un tarif relevé : course de jour, aller simple (tarif C, le taxi rentre à vide), prise en charge de 3 à 4,50 € et 2,30 à 2,60 € du km, arrondi à 5 €. Les bornes viennent de l'arrêté savoyard de 2024 (C = 2,30 €/km) et du plafond national 2026 (1,30 €/km au tarif A, donc 2,60 € au C). Chaque préfet fixe ses tarifs ; nuit, dimanche et routes enneigées coûtent plus.

  Le billet ne donne ni fréquence ni lien d'horaires : le site donne des idées de trajets, il ne vise pas la précision sur les transports. La fréquence induirait en erreur, puisqu'elle change entre le vendredi, le samedi et le dimanche. Les fiches d'horaires par ligne sont absentes des flux : seul Lignes d'Azur donne des PDF (`route_url`).

Pas de filtre « Départ accessible en transport en commun » pour l'instant : il a existé (garder les refuges dont un car, une navette ou un train passe cet hiver à moins de 5 km à pied d'un départ, hors mode `road`) et a été retiré à la mise en ligne, le temps que les données soient jugées assez sûres pour trier la carte (dernière version : commit `92104a9`).

La page « À propos » présente la fonctionnalité dans un encart « Y aller sans voiture » : horaires de transport.data.gouv.fr, pas forcément exhaustifs.

Formats affichés : `1,5 km, 240 D+` ; les milliers avec une espace insécable (`1 283 D+`) ; la marche sans D+ sous 20 m.

### Mode épopée

Le bouton « Épopée » de la barre d'outils passe la carte en 3D, l'assombrit et trace en couleurs fluo le chemin de la gare à chaque refuge affiché : car en jaune, route en rose quand il n'y a pas de car, marche en pointillé bleu. Du départ au refuge, c'est un **arc dans les airs**, exprès : nous n'avons aucun itinéraire à ski, et une ligne au sol passerait pour une trace à suivre. La marche de l'arrêt au départ suit les sentiers d'été, avec un avertissement en info-bulle sur l'étape « À pied » du billet.

À l'entrée, une **affiche** (`.epo-aff`) : « Mode épopée » en grand, un sous-titre et « Partir au hasard », qui ouvre un refuge **des Alpes** (`inAlps` : la zone de la photo d'hiver, sans le Jura), parmi ceux des filtres, ayant de la place ce soir-là. Elle s'efface dès qu'on touche la carte et ne revient qu'à la prochaine entrée dans le mode. Pas de légende : des **pictos** posés sur les lignes (`epoPics` : train, car, vélo, voiture, trace en lacets au départ de l'arc), placés par MapLibre, qui évite les chevauchements.

Un clic sur une **ligne** (car, route, vélo, marche ou arc ; pas les voies ferrées) ouvre son refuge (`epoAt`, `epoClick`). Les arcs sont hors de portée de MapLibre : `epoArcAt` les reprojette à l'écran, sans compter ce que le relief cache. Quand plusieurs refuges passent par là : d'abord ceux qui ont de la place ce soir-là, puis le plus proche du clic. À la souris (`epoHover`), la ligne s'éclaircit, la pastille du refuge grossit et une étiquette dit ce que le clic ouvrira ; la même étiquette sort sur les pastilles, refuges fermés compris. Au doigt, pas d'étiquette, mais une zone de clic plus large.

Sans car, un refuge s'ouvre sur le vélo (`epoFirst`). Sur ordinateur, les sources de la carte sont ouvertes à l'entrée et se replient dès qu'un refuge est choisi.

La **gare** d'un refuge choisi a son icône (un train, de la couleur des voies) à son emplacement et son nom juste dessous, ou au-dessus si le billet gêne (`epoDraw`, `epoPlaces`). Trois noms sont donc écrits sur la carte, dans le même style : la **gare**, le **départ** (à côté de son icône, la trace en lacets jusqu'au drapeau, la même que dans le billet ; absent quand le départ est à la gare) et le **refuge** (à côté de sa pastille). `epoPlaces` les met du premier côté libre, sinon là où ils cachent le moins. Les arrêts entre la gare et le départ n'ont qu'un rond : leurs noms sont dans le billet.

Le bouton « Dézoomer » de la carte à plat (`unzoom`, et son lien en bas de la liste) sert aussi en 3D et en mode épopée : il ramène à la vue d'arrivée sur les Alpes (`home3d`), en quittant le refuge choisi s'il y en a un. Il est dans la barre d'outils, sous « − », grisé à la vue de départ. En mode épopée, « 3D » met la carte à plat, le nord en haut, sans quitter le mode, puis la remet en relief (`epoFlat`) ; « Épopée » quitte le mode. Sur téléphone, « Épopée » laisse la place en simple 3D. L'échelle et le « i » des sources restent dans les coins du bas, de part et d'autre du billet (à partir de 1560 px de large, pour que le billet garde sa place ; en dessous, juste au-dessus de lui).

Un refuge choisi (carte ou liste) est montré seul, avec un **billet** en bas de la carte : le nom, les pastilles de sa fiche (car, stop, vélo) qui changent le tracé, et une colonne par étape avec son morceau de profil : le moyen de transport au-dessus de la courbe, le lieu d'où part l'étape en dessous, le départ à droite. La commune d'un arrêt, quand son nom ne la dit pas, est en petit sous ce nom, (`epoCommune`). Le billet et la lecture s'arrêtent **au départ** : la montée au refuge n'est que sur la carte (l'arc). Un petit curseur sur le profil lance la lecture ou la met en pause ; glissé (ou avec les flèches du clavier), il parcourt le trajet et l'altitude s'affiche au-dessus du point. Sur téléphone, la liste des refuges se retire tant que le billet est ouvert, et le billet se replie sur son nom d'un toucher sur la carte ou sur son en-tête (`epoFold`) ; un toucher sur l'en-tête le rouvre. Un clic sur l'icône d'un refuge (`epoPin`) ouvre directement sa fiche, le billet réduit à son en-tête dessous (l'icône à côté du nom, « Voir le trajet », le rouvre à la place de la fiche) ; un clic sur une ligne ou dans la liste ouvre le billet. « ← Tous les trajets » ou Échap revient à l'ensemble. Quitter le mode rend la carte comme elle était (à plat, ou en 3D si elle l'était déjà).

Un refuge qui a **plusieurs départs** (`epoDeps`) les liste tous dans le billet, sur une ligne « Départ » avec l'altitude de chacun (sur téléphone, au-dessus du choix car, stop ou vélo, le profil étant en bas du billet) ; la carte ne montre que celui qui est choisi, car tous à la fois la rendaient confuse. Toucher un bouton (`epoDep`) change le trajet, les étapes et le cadrage. Sur téléphone, le trajet remplit la place libre au-dessus du billet, sans s'approcher au-delà du zoom 13,5 (`epoFill`, calculé sur la vue inclinée et le relief) ; sur ordinateur, le cadrage reste plus large (`EPO_NEAR`). Un départ sans accès connu a son arc et la mention « Pas d'accès sans voiture connu pour ce départ. ». Le nom du départ est retiré des hameaux et villages de l'IGN pour ne pas être écrit deux fois (`epoTowns`). Un départ sans position (0, 0 chez Skitour) n'est pas montré.

- **Données** : `bin/build-site` écrit `routes.js` à côté de la carte, chargé seulement à l'ouverture du mode. Ce fichier n'est **pas chiffré** (`bin/protect-site` ne traite que les pages HTML) : il contient des tracés de cars et de routes, les identifiants des refuges et les noms de leurs départs, aucune disponibilité. Sans `catalog/hut_routes.json`, le bouton n'apparaît pas.
- **Dessin** (`epo…` dans `templates/map.html`) : les lignes au sol sont des calques MapLibre, posés sur le relief ; les arcs et le point mobile, un petit calque WebGL (`epoLayer`), parce que MapLibre ne sait pas tracer une ligne en l'air. Les altitudes du profil viennent des tuiles de relief, au zoom 11.
- **Routes** (couleur sable, `epo-road1` à `3`) : celles des tuiles vectorielles de l'IGN, sous les trajets et les noms. Aucune en vue d'ensemble, où elles doubleraient les voies ferrées ; les principales et régionales à l'échelle d'un refuge, les locales de près. Ni rues, ni pistes, ni tunnels. Les fermetures d'hiver n'y sont pas : le Galibier a l'air ouvert.
- **Traces de ski de rando** (`epo-ski`, bleu plus foncé que l'arc du trajet, qui reste le plus vif ; plus sombre et plus dense de près, sur la neige : `EPO_TRACE`, `epoSkiShow`) : affichées par défaut, mais seulement à partir du zoom 10 ou autour du refuge choisi ; en vue d'ensemble elles couvriraient les trajets. L'IGN les sert en images bleues ; le protocole `epo-ski:` recolore chaque tuile dans le navigateur. La case du menu des calques les coupe (`epo.ski`), sans toucher à celle d'en dehors du mode, où elles restent bleues et décochées.
- **Voies ferrées** (violet, sous les trajets) : `catalog/rail_lines.json`, écrit par `bin/refresh-transit` (`lib/rail.rb`). Les horaires des trains n'ont pas de tracé ; on prend donc celui des lignes exploitées du réseau national (SNCF Réseau, « Formes des lignes du RFN », sans clé, gardé un mois dans `cache/gtfs/rfn.json`) et on cherche, entre deux gares qu'un train relie cet hiver sans arrêt, le plus court chemin par les voies. Seules restent les voies où roule un train de voyageurs, à moins de 80 km d'un refuge. Manquent les réseaux hors RFN (Chemins de fer de Provence, Nice – Digne : gare de Plan-du-Var) et l'étranger (Oulx). Les tuiles de l'IGN n'ont pas pu servir : presque aucune voie sous le zoom 10, et rien ne dit où des trains roulent. Pas de distinction des tunnels.
- **Fond** (`epoGround`, `snowGround`) : relief ombré vert sombre, la neige de la [photo d'hiver](#photo-dhiver) et Plan IGN vectoriel (`data.geopf.fr/tms/1.0.0/PLAN.IGN`, sans clé) pour les courbes de niveau, l'eau et les noms. Les fonds en images ont leurs noms couchés sur les pentes ; ceux-ci restent droits quand on tourne et ne se chevauchent pas. Une douzaine de calques au lieu des 434 du style de l'IGN (`…/styles/PLAN.IGN/standard.json`, utile pour retrouver les classes `txt_typo` et `symbo`). La Suisse et l'Italie sont couvertes, avec moins de détail. Les fonds habituels, assombris, restent dans le menu des fonds.
- **Profil du billet** : `epoWays` (les étapes sans l'arc), `epoProfile`, `epoNames` (les points et l'altitude des lieux, arrondie à 10 m car lue sur le relief ; celle du départ vient de la base). À vélo, l'altitude vient du profil de la route (`road.bike.profile`, 40 points) et le remplissage est plus foncé quand la pente augmente : 3, 6, 9 et 12 % (`EPO_GRADE`). Ce sont des moyennes sur 300 à 600 m en général : un raidillon court ne ressort pas. Quand le curseur avance (lecture ou à la main), la pente du morceau où il est s'affiche au-dessus de lui (`.epo-pc`, même teinte).
- **Fluidité** (toute la vue 3D) : avec les 151 pastilles, MapLibre tombait à 10 images par seconde. Deux de ses fonctions internes sont remplacées : « cette pastille est-elle cachée par le relief ? » n'est demandé que pour 4 pastilles par image, à tour de rôle (`checkPins`), et la liste des tuiles de relief n'est calculée qu'une fois par mouvement au lieu d'une fois par pastille (`quickElevation`). Mesuré le 28/12/2026 sur une puce Intel : 52 images par seconde en 3D, 36 avec tous les trajets, 60 en lecture. **À revérifier si la version de MapLibre change** (`MAPLIBRE`).
- **Lecture** : `epo.at` (0 à 1) est la place du curseur ; `epoPlay` l'avance, `epoSeek` le pose, `epoStop` met en pause. Pendant la lecture, seule la pastille du refuge visé reste ; les autres reviennent à la fin ou à l'arrêt. L'altitude au-dessus du point est placée par `epoLayer`, seul à connaître la hauteur du point à l'écran.
- Avec « réduire les animations », la caméra ne suit pas le trajet.

### La chaîne, de bout en bout

| Étape | Script | Source | Écrit |
| --- | --- | --- | --- |
| 1. Départs de chaque refuge | `bin/refresh-departures` | Skitour, `/api/topos?r=<id refuge>` : le `depart` de chaque topo (nom, position, altitude), compté. Si l'API ne donne aucun topo, le « Parking » écrit sur la page Skitour du refuge (sans compte), situé grâce à `/api/departs` : treize refuges, dont la Valmasque (Castérino). Sinon les points d'accès (`waypoint_type: access`) liés à la page Camptocamp du refuge. Quand Skitour en a, ceux de Camptocamp sont gardés aussi (`fallback`) : `bin/refresh-transit` ne les prend que si aucun départ Skitour n'est accessible, et les départs Skitour restent dans « Autres départs » (« pas d'accès »). Le Pavé n'a sur Skitour que La Bérarde, fermée l'hiver ; Camptocamp donne Villar-d'Arêne, comme ses voisins. 12 refuges ont gagné un trajet ainsi | `catalog/hut_departures.json` |
| 2. Arrêts desservis cet hiver | `bin/refresh-transit` | horaires GTFS de transport.data.gouv.fr (`catalog/manual/transit_feeds.json`). Tous les fichiers GTFS d'un jeu sont lus : la Savoie publie à part ses « lignes touristiques », les cars S32, S66 et S82 vers les stations. un arrêt compte si un de ses services roule au moins un jour entre la date du relevé (au plus tôt le 15/12) et le 15/04 (`calendar.txt` + `calendar_dates.txt`). Une ligne de car trop rare est écartée : moins d'un week-end sur deux **et** moins d'un jour sur quatre (`MIN_WEEKENDS`, `MIN_DAYS`), sur la période que publie le flux. Le car ZOU 50 (aéroport de Marseille, 7 week-ends sur 15 et 17 % des jours) sort ainsi ; la N5 de La Grave, quotidienne pendant les vacances (6 week-ends, 34 % des jours), reste | en mémoire ; zips dans `cache/gtfs/` (ignoré par git) |
| 3. Arrêt le plus proche | idem | parmi les départs retenus, celui qui a l'arrêt desservi le plus proche à vol d'oiseau (≤ 5 km). Une gare située au plus 300 m plus loin que cet arrêt passe devant lui : c'est alors le mode `train`, sans car ni « sans attendre le car » | |
| 4. Lien avec une gare | idem | une ligne de l'arrêt passe à ≤ 600 m d'une gare desservie (gare routière à côté de la gare SNCF ; funiculaire de Bourg-Saint-Maurice, à 500 m : à 300 m, le Mont Pourri partait de Landry), directement ou avec **une** correspondance entre deux lignes de car ou navette dont des arrêts sont à ≤ 250 m (Prariond : S82 jusqu'à Val d'Isère, puis la navette Train rouge). Une même course doit relier les deux arrêts, dans un sens ou dans l'autre : à Bourg-Saint-Maurice, la navette 2 dessert la vallée (une fois par jour, à 7 h, jusqu'à Arc 1600) et Arc 2000, mais aucune course ne fait tout le trajet. Avec correspondance, on garde la paire de lignes qui roule le plus souvent : le funiculaire (`funiculaire-des-arcs`), puis la navette 2 | `legs`, `station` |
| 4 a. Arrêt de l'aller | idem | si l'arrêt trouvé n'est desservi qu'au retour, on prend celui où la ligne dépose vraiment à l'aller, le plus proche du départ, à 1,5 km au plus (`Network#set_down`, `TWIN_M`). Au Lauzet, les deux arrêts de la 55 sont à 500 m l'un de l'autre ; aux Contamines, Le Barattet n'est desservi qu'au retour. « (Direction …) » est retiré des noms (`Transit.tidy`) | `stop`, `legs[].to`, `walk` |
| 4 bis. Durée du car | idem | une deuxième lecture de `stop_times.txt`, pour les seules lignes retenues : durée médiane, cet hiver, entre l'arrêt de la gare et l'arrêt d'arrivée (tous les quais à moins de 250 m, un par sens), additionnée sur les deux lignes s'il y a une correspondance, sans compter l'attente. Si aucun car ne fait ce trajet dans ce sens (arrêt desservi à la descente seulement), c'est la durée du retour | `legs[].min`, `ride_min` |
| 4 ter. Commune des arrêts | IGN, géocodage inverse (`data.geopf.fr/geocodage/reverse`, sans clé, en cache dans `cache/ign.json`) | les flux nomment souvent l'arrêt sans sa commune (« Office du Tourisme ») : la commune de l'adresse la plus proche, à moins de 1 km, est mise devant (« Champagny-en-Vanoise, Office du Tourisme »), sauf si le nom la contient déjà (accents, tirets et casse ignorés). Hors de France, rien | `legs[].to` |
| 4 quater. Profil du vélo | IGN, altitudes de la route la plus courte (déjà lues pour le D+) | 41 points [km, altitude] à pas régulier, dessinés dans l'onglet Vélo. Clé de cache `road2` (les anciennes entrées `road` n'avaient pas le profil) | `road.bike.profile` |
| 5. Marche de l'arrêt au départ | idem | IGN Géoplateforme, itinéraire piéton `bdtopo-osrm` (`shortest`), puis altitudes RGE ALTI le long du tracé (D+ / D− avec 3 m d'hystérésis) ; au-delà de 5 km, l'arrêt ne compte pas | `walk` |
| 6. Sans car : la route depuis la gare | idem | gare la plus proche du départ principal par la route : on mesure jusqu'à trois gares, si elles ne sont pas plus de 1,5 fois plus loin que la première à vol d'oiseau (`STATIONS_COMPARED`, `STATION_DETOUR` ; Castérino : Saint-Dalmas à 12,9 km, pas Tende à 17,7 km). À moins de 3 km à vol d'oiseau, c'est la marche (mode `train`). Sinon, IGN voiture `fastest` (taxi ou stop : km, minutes) et `shortest` (vélo : km, D+ ; l'IGN n'a pas de profil vélo). La route compte entre 3 et 40 km, sinon rien : sous 3 km, elle s'arrête avant le départ (le Montenvers, par le train à crémaillère). Un trajet dont un kilomètre monte à plus de 40 % est refusé (`ROAD_STEEP`, `drivable?`) : l'IGN prend la route la plus proche sans regarder l'altitude, et donnait le tunnel du Mont-Blanc pour l'Aiguille du Midi (vraies routes : 24 % au plus). Refusé aussi s'il finit plus de 400 m sous le départ (`ROAD_BELOW_M` : le Montenvers, le Nid d'Aigle) | `mode: road`, `road` |
| 7. « Sans attendre le car » | idem | la même route, depuis la gare d'où part le car (de 3 à 60 km) | `road` d'un `mode: bus` |
| 7 bis. Tracés du mode épopée | idem | pour le trajet principal de chaque refuge et pour chacun de ses autres départs (`others`, par nom ; la position seule quand aucun accès n'est connu) : les cars d'après `shapes.txt` (`Transit.ride_shapes`, coupé aux deux arrêts ; à défaut, comme pour la N94, la route IGN entre les arrêts), la marche de l'arrêt au départ à partir de 150 m, la route la plus rapide (stop) et la plus courte (vélo). Lignes simplifiées à 13 m, encodées (« encoded polyline ») et partagées entre refuges. Clés de cache `line …` | `catalog/hut_routes.json` |
| 8. La carte | `bin/build-site` | `MapData.attach_transit` met `transit` sur chaque refuge, celui du refuge gardé ou sinon celui de sa partie non gardée (`winterId`) | `DATA.huts[].transit` |

Le code se trouve dans `lib/transit.rb` : lecture des GTFS, réseau, choix du départ, appels IGN. Les tests sont dans `tests/unit/test_transit.rb`, sur un petit réseau GTFS écrit dans le test. Tout ce qui touche au réseau est hors de tests/check.sh.

**Choix du départ.** Skitour liste souvent plusieurs départs par refuge (L'Étendard : Saint-Sorlin, col de la Croix de Fer, Plan du Suet). On retient le départ principal, celui qui a le plus de topos, ainsi que ceux qui ont au moins 30 % de ses topos (`MIN_TOPO_SHARE`). Parmi eux, on prend celui dont l'arrêt desservi est le plus près, et à distance égale celui qui a le plus de topos. Les points Camptocamp n'ont pas de compte : on les garde tous. La fiche précise quand le départ affiché n'est pas le principal. Il n'y a pas de correction pour un départ « de vallée » loin du refuge : décision du 13/12/2026, la méthode reste simple.

**Lignes écartées ou signalées.** Seuls comptent les services qui roulent au moins un samedi ou un dimanche de l'hiver (`active_services`) : la carte sert pour les week-ends, et une ligne de semaine seulement est un car scolaire ou de navetteurs. C'est le cas de la S26 d'Altigo (La Grave → collège des Garcins à Briançon), que le Pavé aurait prise, et de la 58 vers Revel (La Pra n'a plus de car). Les lignes scolaires sont aussi écartées par leur nom : `network_id` SCOL chez M réso, ou « scolaire » dans le nom. Elles sont ouvertes à tous sur le papier, mais descendent à 7 h et remontent à 17 h en période scolaire. Sans ce filtre, la 322 aurait fait passer Prabert pour desservi. Les lignes à la demande restent, avec « (sur réservation) » dans le détail de la fiche. On les repère par `network_id` FLEXO chez M réso, `route_type` 715, « à la demande » ou « sur réservation » dans le nom, ou un arrêt d'arrivée en `drop_off_type` 2. C'est le cas de la C34 vers Saint-Dalmas et de la Y85 vers Plaine Joux.

**Les lignes.** `kind` vient du flux (`car` ou `navette`), et toute ligne de type ferroviaire (GTFS `route_type` 2, 100 à 117) est un train. Le nom affiché est le `route_short_name` quand il ressemble à un numéro (S32, 55, T77), sinon le `route_long_name` (« Direction Le Fornet : Train rouge » donne « Train rouge »).

### Cadence

| Quoi | Quand | Commande |
| --- | --- | --- |
| Départs | une fois, puis quand des refuges entrent au catalogue ou que leurs liens Skitour / Camptocamp changent. Environ 3 min : 1,1 s entre deux appels Skitour (limite de 60 par minute, et de 1 000 par 24 h) | `bin/refresh-departures`, ou `--only ID,...` pour quelques refuges (clé `SKITOUR_API_KEY` dans `secrets.env` ; sans clé, il garde les départs Skitour du dernier relevé) |
| Horaires d'hiver | **mi-décembre**, quand les stations ont publié leurs navettes, puis **début janvier** pour celles qui publient tard. Au premier lancement : environ 12 min, et 180 Mo de GTFS. Ensuite, quelques minutes : les zips de `cache/gtfs/` ne resservent que 24 h (un flux peut changer sans que sa date affichée bouge), et les marches et routes IGN restent dans `cache/ign.json`. Supprimer ce fichier pour tout remesurer | `bin/refresh-transit` (`--only id1,id2` pour quelques refuges) |

Ensuite on relit le diff de `catalog/hut_transit.json`, puis commit et push, avec `catalog/hut_routes.json` et `catalog/rail_lines.json`. Le site se reconstruit à chaque relevé et reprend le fichier tel quel. Aucun workflow GitHub ne lance ces deux scripts. Les automatiser serait possible, avec la clé Skitour en secret et le cache GTFS en `actions/cache`, mais l'IGN et Skitour ont des limites : le calcul reste à la main.

**Premier relevé (13/12/2026, avec le flux Grésivaudan).** 168 refuges ont un départ, 128 via Skitour et 40 via Camptocamp. 138 ont un accès :

- 93 en car ou navette (`bus`), dont 91 avec la gare d'où part le car ;
- 9 avec une gare au départ ou à moins de 3 km (`train`) ;
- 36 par la route depuis la gare (`road`).

Sur les 30 sans accès, la gare est à plus de 40 km de route, ou le départ se fait par un train à crémaillère (Couvercle). Certaines navettes n'ont pas de gare à une correspondance près, comme à Val d'Isère, où la navette « J » ne passe pas à la gare routière : la fiche montre la navette sans gare.

### Quand un flux manque ou vieillit

- **Flux pas encore publié pour l'hiver** : le script relit le même flux sur les dates de l'hiver précédent. Les lignes trouvées ainsi portent `stale` et la fiche affiche « Horaires de l'hiver dernier : à confirmer auprès de l'exploitant ». Au 13/12/2026, c'est le cas des navettes Vaï (Hautes-Alpes) et du Giffre. Les flux des 2 Alpes et de Courchevel ne couraient alors que jusqu'à mi-décembre : à relancer début janvier.
- **Jeu de données disparu ou renommé** : le script affiche `feed not found on transport.data.gouv.fr: <slug>`. Il faut chercher le nouveau slug (`https://transport.data.gouv.fr/api/datasets`, la liste complète, sans clé). Les flux republiés chaque saison sous un autre slug sont repérés par `title` (une regex sur le titre).
- **Un refuge n'a pas de car alors qu'il en a un** : un réseau manque dans `transit_feeds.json`. Il faut chercher son slug dans la liste des datasets, puis l'ajouter avec son `kind`.
- **Lignes d'hiver M réso (Grenoble, Grésivaudan), vérifié le 13/12/2026** : les lignes « Destinations neige » N93 (Grenoble gare routière → Chamrousse), N94 (Grenoble gare routière → Prapoutel), N95 et N96 (vers Prapoutel), N97 (Super Collet) et N98 (Allevard → Le Pleynet) sont dans le flux Grésivaudan (`horaires-theoriques-du-reseau-tougo`, `network_id` NATURE). M réso ne les publie qu'à l'approche de la saison : elles étaient en ligne le 10/12/2025, mais pas encore le 13/12/2026, pour un début de service le 19/12/2026. Même leur propre API (`data.mobilites-m.fr/api/routers/default/index/routes`) ne les avait pas. **Trouvées à la relance du 28/12/2026** (N93, N94, N96 et N98) : Aiguebelle a la N94 depuis Brignoud pour Prabert et la N98 pour Le Pleynet. Le flux avait changé les 16 et 17/12, mais transport.data.gouv.fr affichait toujours la date du 24/11. L'historique des versions d'un flux se lit dans `https://transport.data.gouv.fr/api/datasets/<datagouv_id>` (champ `history`). Chamrousse n'est un départ que pour La Pra et Aiguebelle, avec 1 topo chacun : sous le seuil, la N93 n'y changera rien. L'agrégat régional Oùra ne contient aucun réseau grenoblois. Le réseau TAG n'est pas lu : à Chamrousse, il n'a que la scolaire 187.
- **IGN lent ou en panne** : le 13/12/2026, un itinéraire a mis 2 min à revenir pendant un quart d'heure. Les appels ont 20 s de délai et 3 essais. Un refuge en échec garde son résultat précédent. Le cache permet de relancer sans tout refaire.
- **Libellés** : le nom court d'une ligne est gardé quand c'est un code (« S32 », « LIGNE 7 » devient « 7 », « D »). Sinon, c'est le nom long. « Navette hivernale station » avec le nom court « Arvieux » donne « Navette Arvieux ». Les noms tout en capitales sont remis en casse normale (`Transit.tidy`), sauf les sigles de `ACRONYMS` (SNCF, OT…).
- Navitia, qui alimente Camptocamp, demande une clé, que nous n'avons pas. La distance « à l'arrêt » de Camptocamp n'est pas mesurée : c'est une durée Navitia multipliée par 1,12 m/s. Elle n'est donc pas utilisée.

### Limites connues

- L'IGN ne connaît ni les routes fermées l'hiver (col de la Croix de Fer…) ni la neige. La marche de l'arrêt au départ suit le chemin d'été. Le D+ du vélo est celui de la route la plus courte.
- Un car qui ne roule que quelques jours de l'hiver compte comme desservi. Le détail des horaires reste chez l'exploitant (« Horaires de l'hiver (transport.data.gouv.fr) »).
- Licences : Skitour est en CC BY-SA, avec un lien vers skitour.fr obligatoire (la fiche le donne). Les GTFS de transport.data.gouv.fr sont sous licence ouverte ou ODbL selon le réseau. L'IGN Géoplateforme est sous licence Etalab.

## Suivi des relevés (`/releves/`)

Une page réservée au mot de passe admin (voir [Accès](#accès-mot-de-passe-public-ou-admin)), [dernierecouchette.fr/releves/](https://dernierecouchette.fr/releves/) (lien depuis la carte pour l'admin seulement : la date « màj », un simple texte pour les autres, suivie de « ✓ 148/149 », les refuges de la carte relevés sans problème sur ceux de la carte, comptés par point comme « N refuges » : un refuge est ok si son id et celui de sa partie non gardée fusionnée sont ok, ou skip pour un refuge réservable seulement par téléphone ou mail), dit si la récupération des places s'est bien passée pour chaque refuge au dernier relevé.

- **Production** : à chaque relevé, `bin/fetch-availability --history` appelle `FetchLog.record` (module `lib/fetch_log.rb`), qui classe chaque refuge et met à jour `history/fetch_log.json` sur la branche `data`. `bin/build-site` génère ensuite la page à partir de `templates/releves.html`, dans `releves/index.html` à côté de la carte (`site/releves/` en ligne).
- **États** : `ok` (nuits reçues ; une remarque si aucun calendrier d'ouverture n'est publié, normal pour un refuge fermé), `warn` « à vérifier » (réponse sans aucune nuit : souvent un changement de format), `err` (requête en échec : délai, erreur HTTP, page sans données ; le message de l'exception est gardé), `skip` « non relevé » (refuges `MANUAL`).
- **`fetch_log.json`** : `last_run` (le dernier relevé, une entrée par refuge : état, nuits reçues, durée, message ; la durée d'un refuge ne compte que ses requêtes, pas l'attente de son tour quand le site a déjà 2 requêtes en cours, voir `Couchette.polite`), `runs` (les 48 derniers relevés résumés par source, avec la liste des refuges en problème), `last_success` (dernier relevé réussi par refuge). Le déclencheur vient du champ `source` de `workflow_dispatch` (« cron-job.org »), sinon de `GITHUB_EVENT_NAME` (push, manuel) ou vaut « local ».
- **Page** : le dernier relevé (durée, nombre de requêtes, déclencheur s'il ne vient pas de cron-job.org, résumé), un billet par source (refuges sans erreur / total, 24 derniers relevés en barres, temps de réponse moyen par refuge, dernier succès), puis le tableau des refuges filtrable (À traiter, Erreurs, Remarques, Non relevés, Tous) avec recherche. Le nom d'un refuge en erreur ou « à vérifier » est un lien vers sa fiche sur la carte (`../#refuge=<id>` ; la carte ouvre la fiche, et l'id d'une partie « Non Gardé » ouvre le refuge auquel elle est fusionnée).
- **Effet de bord** : ce fichier change à chaque relevé, donc la branche `data` reçoit un commit par relevé (et non plus seulement en cas de changement de places).
- Sans `--history` (tout lancement à la main), le journal n'est pas écrit non plus ; `--log <fichier>` permet de l'écrire ailleurs pour tester.

## Historique des disponibilités

Chaque relevé ajoute une ligne par changement de places, pour toutes les nuits à venir renvoyées (pas seulement le week-end).

**Sur la carte** : dans la fiche d'un refuge, un clic sur une nuit déplie sous elle (et replie celle d'une autre nuit ; un second clic la replie ; toutes repliées à l'ouverture) une petite courbe en escalier des places libres sur les 14 derniers jours (trois dates dessous : il y a 14 jours, il y a 7 jours, « auj. » ; repliée, la nuit en montre la forme seule, en petit, à la place de la barre de remplissage : même échelle pour toutes les nuits de la fiche, la plus grande variation remplit la hauteur, chaque aperçu centré sur le milieu de sa courbe), sans légende au repos. Au survol de la souris (ou au doigt sur téléphone : toucher puis glisser de côté, la ligne reste après), une ligne verticale suit le pointeur et la légende donne les places à ce moment (« mar. 17/11 4 h : 6 pl. »). `bin/build-site` lit `availability_*.csv` à côté du journal des relevés (`--log`, donc `history/`) et met dans les données de la carte, pour chaque nuit affichée (et la partie non gardée d'un refuge fusionné), son état au début de la fenêtre et ses changements depuis (`MapData.night_history` : `[minute, places]`, -1 = fermé, vide = places inconnues). Environ 22 Ko pour deux week-ends. Une nuit sans historique n'affiche rien.

- **Où** : branche `data` du dépôt ; en local, le dossier `history/` est un worktree git de cette branche.
- **Qui écrit** : seulement `bin/fetch-availability --history`, que passent le workflow et `deploy/run_update.sh`. Sans cette option (défaut), le script n'écrit ni l'historique ni le journal des relevés : un lancement à la main ne touche jamais `history/`. (`--no-history` est encore accepté et ne fait rien.) Le dossier est toujours `history/` à côté de `rb/` : une copie du projet a son propre `history/`.
- **Fichiers** : `availability_AAAA-MM.csv` (un par mois de relevé) et `state.json` (dernier état connu par refuge/nuit, une ligne par clé pour des diffs git légers ; les nuits passées en sont retirées).
- **Colonnes** : `fetched_at, hut_id, date, opening, free_beds, capacity` (heure de Paris).
- **Lire** : l'état d'une nuit à un instant = la dernière ligne avant cet instant pour ce `hut_id` et cette `date`.
- **Volume** : état initial 5 084 lignes (308 Ko) le 21/11/2026 ; ensuite quelques dizaines à centaines de lignes par jour attendues en saison (à confirmer).

**Limites**

- Fenêtre suivie : d'aujourd'hui à la fin du mois suivant (FFCAM, WP Booking System, `/api/dispo`) ou 30 jours (Open System). Les réservations plus lointaines ne sont vues qu'en entrant dans la fenêtre ; une 2e requête par refuge l'élargirait mais a été écartée (charge x2).
- FFCAM décale parfois la fenêtre vers les premières dates réservables d'un refuge : des nuits lointaines (jusqu'en juillet) apparaissent pour certains.
- Une requête en erreur n'enregistre rien (pas de faux « 0 place »).
- Lancer `bin/fetch-availability --history` en local sans `git pull` dans `history/` fait diverger l'historique : ne le faire que volontairement, après `git pull`.

## Mise en ligne

Le site est publié par GitHub Actions sur GitHub Pages, derrière le domaine dernierecouchette.fr acheté chez OVH, en HTTPS.

| Élément | Réglage |
| --- | --- |
| Dépôt | `jor-di/ffcam-huts`, public, branche par défaut `main` (obligatoire pour la publication Pages et `workflow_dispatch`) |
| Déclenchement | cron-job.org appelle `workflow_dispatch` (voir ci-dessous) ; pas de planning GitHub |
| Tâche | `.github/workflows/update.yml` : lancé par cron-job.org (`workflow_dispatch`) et via « Run workflow » (relevé + publication), et à chaque push sur `main` (publication seule, à partir du dernier relevé : ~30 s) ; `TZ=Europe/Paris` |
| Étapes | checkout `main` → Ruby (`ruby/setup-ruby@v1`, version de `.ruby-version`) → `tests/unit.sh` + `tests/check.sh` (un échec arrête tout, avant l'historique et Pages) → checkout `data` dans `history/` → `bin/fetch-availability --history` (sauf sur un push : le dernier relevé est repris du cache Actions, où chaque relevé range son CSV ; relevé quand même si le cache est vide) → `bin/build-site` → commit de `history/` si changement → `bin/check-fetch-alerts` (alerte mail, ne bloque jamais) → `bin/protect-site site` (chiffrement de toutes les pages, secret `SITE_PASSWORDS`) → envoi du site (`upload-pages-artifact`) ; puis job `deploy` à part : déploiement Pages (dans le même job, `deploy-pages` ne trouvait parfois pas l'artifact tout juste envoyé : actions/deploy-pages#451, deux échecs les 23 et 24/11/2026) |
| Pages | Settings → Pages → Source = **GitHub Actions** (corrigé le 24/11/2026 : sur « Deploy from a branch », GitHub publiait aussi le dépôt brut à chaque push, et le site montrait le README ~2 min) ; Custom domain = `dernierecouchette.fr` ; « Enforce HTTPS » à cocher une fois le certificat prêt |
| DNS (OVH) | 4 × A `@` → `185.199.108-111.153`, 4 × AAAA `@` → `2606:50c0:8000-8003::153`, CNAME `www` → `jor-di.github.io.`, TXT `_github-pages-challenge-jor-di` (domaine vérifié) ; NS, MX et SPF d'origine conservés |
| Compte | GitHub perso `jor-di` ; sur la machine, clé SSH dédiée `~/.ssh/id_ed25519_github_perso` via l'alias `github-perso` ; identité perso automatique sous `~/code/perso/` (`includeIf`) ; le compte pro reste en HTTPS via `gh` |
| Secrets | `secrets.env` (local, `chmod 600`, ignoré par git) : `SKITOUR_API_KEY`, `IGN_API_KEY` (vide). Le workflow n'en a pas besoin. |

### Déclenchement par cron-job.org

Le planning GitHub ne tient pas ses horaires : du 21 au 23/11/2026, un seul passage sur cinq créneaux, et en retard. Le relevé est donc lancé de l'extérieur par une tâche [cron-job.org](https://cron-job.org) (compte gratuit), qui appelle l'API GitHub :

| Champ | Valeur |
| --- | --- |
| URL | `https://api.github.com/repos/jor-di/ffcam-huts/actions/workflows/update.yml/dispatches` |
| Méthode | `POST` |
| En-têtes | `Authorization: Bearer <jeton>`, `Accept: application/vnd.github+json`, `X-GitHub-Api-Version: 2026-03-10`, `Content-Type: application/json` |
| Corps | `{"ref": "main", "inputs": {"source": "cron-job.org"}}` |
| Horaires | deux tâches, fuseau Europe/Paris : saison `7 0,5-23 * 12,1-4 *` (toutes les heures sauf 1 h–4 h, déc.–avr.) ; hors saison `7 7 * 5-11 *` (7 h 07, de mai à novembre) |
| Réponse attendue | `204 No Content` (cron-job.org la marque en succès) : GitHub a seulement **accepté** le lancement (≈ 2 s) ; le relevé dure ensuite ~2 min et peut échouer sans que cron-job.org le sache (voir l'onglet Actions, GitHub mail les échecs) |

- Jeton : GitHub → Settings → Developer settings → Fine-grained tokens ; dépôt `jor-di/ffcam-huts` seulement ; permission **Actions : Read and write** ; jeton actuel **sans expiration** (il ne peut que lancer les workflows de ce dépôt) ; s'il fuit ou est révoqué : Regenerate token, puis le recoller dans les deux tâches cron-job.org. Il n'est stocké que chez cron-job.org.
- Le champ `source` est gardé dans `fetch_log.json` ; /releves/ n'affiche le déclencheur que s'il ne vient pas de cron-job.org (« manuel (Actions) », « local ») : un lancement à la main se repère ainsi d'un coup d'œil.
- Si cron-job.org s'arrête (jeton expiré, compte désactivé), plus aucun relevé n'est lancé : activer dans la tâche l'email en cas d'échec, et surveiller la date du dernier relevé sur /releves/. Le planning GitHub a été retiré du workflow (doublons avec cron-job.org quand il finissait par partir).

### Alertes par mail

Pas de service d'envoi : les alertes sont des **issues GitHub**, et GitHub envoie un mail au propriétaire du dépôt quand une issue est ouverte ou commentée (vérifier que les notifications par mail sont actives : GitHub → Settings → Notifications). Une issue par sujet, tenue à jour par `lib/github_issues.rb` : ouverte au premier problème, mise à jour avec un commentaire quand la liste change (sinon rien, pas de mail toutes les heures), commentée puis fermée quand tout remarche. Jeton : celui du workflow (`GITHUB_TOKEN`, permission `issues: write`), rien à créer. En local, sans jeton, les scripts affichent ce qu'ils signaleraient.

Les issues et ce qu'il faut faire pour chacune : voir [Maintenance](#quand-une-issue-souvre).

Un plantage du workflow lui-même (tests en échec, erreur Ruby) est signalé à part par GitHub (« Run failed »), au compte qui a créé le jeton de cron-job.org.

## Maintenance

Au quotidien, rien à faire : tout tourne seul et les problèmes arrivent par mail (issues GitHub, voir [Alertes par mail](#alertes-par-mail)). Le travail de maintenance, c'est répondre à ces issues, et tenir à jour les fichiers de `catalog/manual/` quand un refuge change.

### Rythme

| Quoi | Quand | Où |
| --- | --- | --- |
| Relevé des places, historique, alerte « Relevés en erreur », publication du site | toutes les heures de décembre à avril, une fois par jour le reste de l'année ; après chaque push sur `main` | `update.yml` (cron-job.org) |
| Liens des fiches (`bin/check-links`), refuges d'hiver (`bin/check-winter-rooms`), listes des portails (`bin/check-catalog`) | chaque lundi à 6 h ; après un push qui touche `catalog/`, `templates/` ou ces scripts | `links.yml` (cron-job.org) |
| Accès sans voiture (`bin/refresh-transit`) | mi-décembre et début janvier ; `bin/refresh-departures` avant, quand des refuges ont été ajoutés | à la main, en local ; voir [Y aller sans voiture](#y-aller-sans-voiture) |
| Catalogue (`bin/refresh-huts && bin/refresh-coordinates && bin/refresh-links`) | à l'issue « Catalogue des refuges », sinon quelques fois par an ; puis relire le diff (un refuge seulement masqué pour la saison serait retiré : le remettre), commit + push des JSON | à la main, en local (Overpass peut prendre plusieurs minutes ; clé Skitour dans `secrets.env`) |

### Fichiers de données

**Produits par script, lancés à la main** (`catalog/`, branche `main`) : ne pas les éditer, relancer le script.

| Fichier | Contenu | Script | Contrôle automatique |
| --- | --- | --- | --- |
| `catalog/huts.json` | 173 refuges : id, nom, type, portail, site (dont 29 « Non Gardé » FFCAM, fusionnés sur la carte : 149 marqueurs) | `bin/refresh-huts` | `bin/check-catalog` (issue « Catalogue des refuges ») |
| `catalog/hut_coordinates.json` | GPS, altitude, id OSM, site OSM | `bin/refresh-coordinates` | aucun |
| `catalog/hut_links.json` | liens Camptocamp et Skitour | `bin/refresh-links` | `bin/check-links` |
| `catalog/hut_departures.json` | départs de ski de chaque refuge (Skitour, comptés ; sinon Camptocamp) | `bin/refresh-departures` | aucun |
| `catalog/hut_transit.json` | accès sans voiture : gare, lignes, marche, route | `bin/refresh-transit` | aucun |
| `catalog/hut_routes.json` | tracés de ces trajets, pour le mode épopée | `bin/refresh-transit` | aucun |
| `catalog/rail_lines.json` | voies ferrées desservies cet hiver près des refuges, pour le mode épopée | `bin/refresh-transit` | aucun |

**Tenus à la main** (`catalog/manual/`, branche `main`) : lus par les scripts ou la carte ; chaque fichier porte un `_comment` qui dit son rôle.

| Fichier | Contenu | Contrôle automatique |
| --- | --- | --- |
| `catalog/manual/manual_huts.json` | refuges ajoutés à la main : position, site, téléphone, email, et `refugepro` (slug du calendrier) ou `wpbs` (pages du calendrier WordPress) s'ils en ont un | aucun (relus par `bin/refresh-huts`) |
| `catalog/manual/archived_huts.json` | refuges retirés du site (site mort, fermeture définitive…) : date, raison et ancienne entrée complète de `manual_huts.json` pour pouvoir les remettre ; exclus de `catalog/huts.json` par `bin/refresh-huts` (même si un portail les liste encore), affichés sur `/releves/` (« Refuges archivés ») | aucun |
| `catalog/manual/coordinates_overrides.json` | 7 corrections GPS faites à la main | aucun |
| `catalog/manual/transit_lines.json` | remontées et trains à crémaillère absents de tous les horaires GTFS (train du Montenvers, téléphérique de l'Aiguille du Midi) : arrêts, durée, tracé IGN, saison et page de l'exploitant. Lus par `bin/refresh-transit` avec les horaires ; une saison finie avant l'hiver est gardée « à confirmer » et le script le dit : relire la page, puis mettre à jour `season` et `checked` | aucun |
| `catalog/manual/elevations.json` | altitude de secours des 20 refuges qu'aucune autre source ne renseigne (tag `ele` OSM non lu pour un refuge corrigé à la main, sinon relief à sa position : Copernicus GLO-90 via Open-Meteo, ±30 m), utilisée par `bin/refresh-coordinates` seulement quand le refuge n'a pas d'altitude | aucun |
| `catalog/manual/booking_links.json` | liens « Site du refuge » / « Résa » (icône calendrier) qu'on ne peut pas deviner (voir [La carte](#la-carte)) | `bin/check-links` (issue « Liens cassés ») |
| `catalog/manual/link_exceptions.json` | sites qui refusent le contrôle des liens depuis GitHub Actions (401 / 403 / 429, souvent Cloudflare) mais marchent dans un navigateur : date de la vérification à la main et date de fin ; jusque-là, leur refus est une remarque sur `/releves/`, plus « à vérifier » ; et (`urls`) les liens « à vérifier » déjà traités à la main (cause connue, rien à corriger), en remarque jusqu'à leur date de fin | `bin/check-links` : une exception échue repasse « à vérifier » |
| `catalog/manual/season_texts.json` | ce que disaient les pages surveillées (`"watch"` de `manual_huts.json`) sur l'ouverture des refuges à saisons écrites à la main, à leur dernière vérification | `bin/check-links --accept-seasons` ; comparé chaque semaine par `bin/check-links` (issue « Saisons de gardiennage à revoir ») |
| `catalog/manual/seasonal_closures.json` | refuges qui ne publient aucun calendrier quand ils sont fermés pour la saison : une réponse vide est alors une remarque sur `/releves/`, pas « À vérifier », et n'ouvre pas d'issue (voir `lib/fetch_log.rb`) | les relevés (sans lui, « à vérifier » puis issue « Relevés en erreur ») |
| `catalog/manual/type_overrides.json` | type affiché sur la carte quand celui du portail est faux : Graydon en `refuge_non_garde` (« CHALET » pour la FFCAM, jamais gardé), Refuge du Bois en `autre` (pas un refuge de pleine montagne). Seule la carte change (pastille, icône, fiche, liste) ; le catalogue et le CSV gardent le type du portail (voir `lib/map_data.rb`) | aucun |
| `catalog/manual/free_access_huts.json` | refuges FFCAM sans partie « Non Gardé » vendue en ligne : `huts` (42 le 08/12/2026), refuge d'hiver ouvert sans réservation hors gardiennage, une nuit sans données de la centrale devient « Non gardé · Accès libre » (gris, rien à réserver) avec une note qui donne ses couchages ; `excluded` (6 : Lavey et Cortalets en travaux, Dent d'Oche, chalets de Gourette, Maljasset, Contamines), avec `reason`. Chaque entrée garde ce que le site du refuge disait à la vérification (`season`, `beds`, `alerts`, `checked`), comparé chaque semaine par `bin/check-winter-rooms` (voir [Vérification des refuges d'hiver](#vérification-des-refuges-dhiver)) | `bin/check-winter-rooms` (issue « Refuges d'hiver ») ; `--accept <id>` après vérification |

**Écrits par les workflows** (`history/`, branche `data`) : jamais à la main.

| Fichier | Contenu | Écrit par |
| --- | --- | --- |
| `availability_AAAA-MM.csv`, `state.json` | historique des places, une ligne par changement ; dernier état connu par refuge et nuit (voir [Historique](#historique-des-disponibilités)) | `bin/fetch-availability --history`, à chaque relevé |
| `fetch_log.json` | journal des relevés : état de chaque refuge, sources, durées (`/releves/`, « ✓ ok/total » de la carte) | idem ; lu par `bin/check-fetch-alerts` |
| `links.json` | dernier contrôle des liens (`/releves/`) | `bin/check-links --history`, chaque semaine |
| `winter_rooms.json` | dernier contrôle des refuges d'hiver (`/releves/`) | `bin/check-winter-rooms --history`, chaque semaine |

### Quand une issue s'ouvre

| Issue (étiquette) | Quand | Script, lancé par | Que faire |
| --- | --- | --- | --- |
| « Relevés en erreur » (`releves`) | un refuge en erreur (ou réponse vide) dans chacun des **10 derniers relevés** de `fetch_log.json` (en hiver ~10 h, de mai à novembre ~10 jours) | `bin/check-fetch-alerts`, après chaque relevé (`update.yml`) | ouvrir le refuge sur `/releves/` : source qui a changé de format → `lib/sources/` ; refuge qui ne publie rien hors saison → `seasonal_closures.json` ; site mort ou fermeture définitive → `archived_huts.json` |
| « Liens cassés » (`liens`) | un lien « Site du refuge » ou « Résa » (icône calendrier), ou un lien écrit dans une page du site, ne répond pas, ou un sous-domaine `.ffcam.fr` inconnu renvoie vers www.ffcam.fr | `bin/check-links --history`, chaque semaine (`links.yml`) | corriger le lien dans `booking_links.json` (ou `manual_huts.json` pour un site, `templates/` pour un lien de page) ; site qui refuse seulement les robots → `link_exceptions.json` |
| « Saisons de gardiennage à revoir » (`saisons`) | une page surveillée (`"watch"`) d'un refuge à saisons écrites à la main (`"guarded"` de `manual_huts.json`) dit autre chose sur l'ouverture qu'à sa dernière vérification, ou ne répond pas | `bin/check-links --history`, chaque semaine et après un push qui touche `catalog/` (`links.yml`) | relire la page, corriger `"guarded"` au besoin, puis `bin/check-links --accept-seasons <id>` et pousser (voir [Vérification des liens](#vérification-des-liens)) |
| « Refuges d'hiver : sites à revérifier » (`hiver`) | le site d'un refuge FFCAM sans partie « Non Gardé » en ligne dit autre chose que `catalog/manual/free_access_huts.json` (période de gardiennage, couchages hors gardiennage, phrase nouvelle ou disparue sur des travaux ou une fermeture), ou un refuge n'y est pas encore classé | `bin/check-winter-rooms --history`, chaque semaine après `bin/check-links` (`links.yml`, ~50 requêtes) ; aussi après un push qui touche `catalog/` | lire le site du refuge, corriger l'entrée de `free_access_huts.json` (`huts` ↔ `excluded`), puis `bin/check-winter-rooms --accept <id>` |
| « Catalogue des refuges : nouveaux ou disparus » (`catalogue`) | un portail lu par `bin/refresh-huts` (centrale FFCAM, VANOISE, NEOUVIELLE, BOREON, menu Open System de la Vanoise) liste un refuge absent du catalogue (ni archivé) : lancer `bin/refresh-huts && bin/refresh-coordinates && bin/refresh-links` ; ou un refuge du catalogue (hors `manual_huts.json`) n'est plus listé : fermé pour la saison (remarque si connu de `seasonal_closures.json`, ex. Entre-Deux-Eaux l'hiver), changé de système, ou à archiver. Le catalogue n'est jamais modifié tout seul | `bin/check-catalog`, chaque semaine après `bin/check-links` (`links.yml`, ~25 requêtes) ; aussi après un push qui touche `catalog/`, ce qui ferme l'issue une fois le catalogue à jour | nouveau refuge : `bin/refresh-huts && bin/refresh-coordinates && bin/refresh-links` ; refuge disparu : attendre s'il est fermé pour la saison, sinon `archived_huts.json` |

Puis pousser : le push relance le contrôle, qui ferme l'issue (« Relevés en erreur » : au prochain relevé réussi du refuge).

### Vérification des liens

`bin/check-links` contrôle chaque lien des fiches, plus les liens externes écrits dans les pages (`<a href="https://…">` de `templates/*.html` : mode d'emploi hors gardiennage de la FFCAM, GitHub, crédits des fonds de carte ; pas les feuilles de style, polices, tuiles ni l'API du formulaire de retour) (~300, ~45 s, mêmes limites de politesse que les relevés) : réponse HTTP 2xx (401 / 403 / 429 = « à vérifier » : certains sites, comme refugesclareethabor.com, refusent les adresses de GitHub Actions alors que la page marche dans un navigateur ; une fois vérifié à la main, le site va dans `catalog/manual/link_exceptions.json` avec une date de fin, et son refus devient une simple remarque jusqu'à cette date), et pour une page de réservation FFCAM (`reservation.html`, lien direct de la centrale), présence de l'id du refuge dans la page (sinon « à vérifier » : page sans widget, refuge fermé pour travaux…). Un « à vérifier » dont la cause est connue et qu'il n'y a rien à corriger (Étang Fourcat et Lavey fermés pour travaux, sans widget) peut être marqué **traité** : son adresse exacte va dans `urls` de `catalog/manual/link_exceptions.json` (date de vérification, date de fin, raison) ; jusqu'à la date de fin il s'affiche en remarque « traité le … : raison », puis revient « à vérifier ». Un lien cassé n'est jamais excusé. Avec `--history`, il écrit `history/links.json` (branche `data` : date, nombre de liens, liens en problème), affiché sur /releves/ (section « Liens des fiches et des pages ») au relevé suivant, et tient l'issue « Liens cassés » à jour (seulement les liens cassés, pas les « à vérifier »).

Lancé par `.github/workflows/links.yml` (même groupe de concurrence que les relevés : jamais en même temps) dans deux cas. D'abord après chaque push sur `main` qui touche `catalog/`, `templates/`, `bin/check-links`, `lib/map_data.rb`, `lib/http.rb` ou le workflow lui-même : un lien corrigé, un refuge archivé ou une exception ajoutée sort ainsi de /releves/ (au relevé suivant) et de l'issue sans attendre le lundi. Sinon, chaque semaine (`workflow_dispatch`) depuis une troisième tâche cron-job.org, avec le même jeton :

| Champ | Valeur |
| --- | --- |
| URL | `https://api.github.com/repos/jor-di/ffcam-huts/actions/workflows/links.yml/dispatches` |
| Horaire | `0 6 * * 1` (lundi 6 h, Europe/Paris) |
| Méthode, en-têtes, corps | comme la tâche des relevés |

À la main : `bin/check-links` (affiche les problèmes), par exemple après un `bin/refresh-huts`.

**Saisons écrites à la main.** Les refuges dont la carte suit des saisons saisies à la main (`"guarded"` de `catalog/manual/manual_huts.json` : Selle, Glière, Habert d'Aiguebelle) ont aussi une liste `"watch"` : les pages où ces saisons sont publiées, sur un ou plusieurs sites (le leur, la fiche refuges.info par son API `https://www.refuges.info/api/point?id=<n>&format=geojson&detail=complet`…). Chaque passage de `bin/check-links` lit ces pages, n'en garde que les phrases qui parlent d'ouverture (un mois, « ouvert », « fermé », « gardiennage », « gardé », « saison » ; pour une réponse JSON, chaque texte qu'elle contient) et les compare à celles de `catalog/manual/season_texts.json`, enregistrées à la dernière vérification. Une phrase nouvelle ou disparue, ou une page qui ne répond pas, va dans l'issue « Saisons de gardiennage à revoir » (refuge, saisons actuelles, page, phrases d'avant et d'après). Le script ne lit pas les dates lui-même : relire la page, corriger `"guarded"` au besoin, puis `bin/check-links --accept-seasons <id>…` (sans id : tous les refuges surveillés ; refuse d'écrire si une page ne répond pas) et pousser : le push relance le contrôle, qui ferme l'issue. `history/links.json` n'en garde que l'état par page (les phrases sont dans l'issue). Pour surveiller un nouveau refuge : ajouter `"watch"` à son entrée, puis `--accept-seasons <id>` (un test unitaire vérifie que chaque page surveillée a sa référence). `"watch"` ne passe pas dans `catalog/huts.json`.

### Vérification des refuges d'hiver

Les refuges FFCAM qui ne vendent pas leur partie non gardée en ligne (pas de « X Non Gardé » dans la centrale) n'ont aucune donnée hors gardiennage : la carte les montrerait « Pas de données » dans « Gardé ». `catalog/manual/free_access_huts.json` dit, refuge par refuge, si son refuge d'hiver est ouvert (`huts` : « Non gardé · Accès libre » sur la carte les nuits sans données) ou non (`excluded`). Ces informations vivent sur le site de chaque refuge et changent (travaux, fermeture, nouvelle période de gardiennage) : `bin/check-winter-rooms` relit chaque semaine les sites des refuges concernés (FFCAM, gardés, site `.ffcam.fr`, sans « Non Gardé » au catalogue : 48 le 08/12/2026) et en tire la « Période de gardiennage », les couchages « Hors gardiennage » et les phrases du texte du refuge qui parlent de travaux ou de fermeture (pas les actualités FFCAM communes à tous les sites, « À la Une des refuges… »). Tout écart avec ce qui est stocké, ou un refuge non classé, est « à vérifier » : issue « Refuges d'hiver » et tableau « Refuges d'hiver » sur `/releves/` (`history/winter_rooms.json`, branche `data`). Un site injoignable est seulement montré sur `/releves/` (c'est l'affaire de la vérification des liens).

Traiter l'issue : lire le site du refuge, corriger au besoin l'entrée (passer de `huts` à `excluded` ou l'inverse, `reason`, `note`), puis `bin/check-winter-rooms --accept <id> …` (stocke ce que le site montre maintenant) et pousser : le push relance `links.yml`, qui ferme l'issue. Un refuge nouveau s'ajoute d'abord à la main dans `huts` ou `excluded`, puis `--accept`.

## Accès (mot de passe public ou admin)

Tout le site demande un **mot de passe**, sans prénom : un mot de passe **public** ouvre la carte (`/`) et `/a-propos/`, un mot de passe **admin** les ouvre aussi, plus le suivi des relevés `/releves/`. Chaque rôle peut avoir plusieurs mots de passe (un par groupe, par exemple, pour en retirer un sans changer les autres). Les pages gardent `<meta name="robots" content="noindex, nofollow">`. GitHub Pages ne sert que des fichiers statiques, sans login possible côté serveur : les pages sont donc **chiffrées**, et un écran de connexion (`templates/login.html`) les déchiffre dans le navigateur.

- **Avertissement** : après chaque connexion, la carte affiche une fois la fenêtre « Hey ! Un petit mot avant d'entrer » (pictogramme montagne + niveau de risque façon BERA ; accès dangereux, parfois impossibles, site réservé à des personnes aguerries). La page de connexion pose `dc-warn` dans le `localStorage`, la carte ouvre la fenêtre (`<dialog id="warn">`) et l'efface à la fermeture. Une connexion retenue (« Se souvenir de moi ») ne la remontre pas.
- **Statistiques de visite** : GoatCounter (sans cookie, tableau de bord https://dernierecouchette.goatcounter.com, compte de Jordi). `templates/login.html` charge le compteur et l'appelle à la main (`gc`) : une page ouverte compte pour son chemin (`/`, `/a-propos/`, `/releves/`), le formulaire de connexion pour `/connexion` + le chemin. Les visites faites avec le mot de passe admin ne sont pas comptées (`skipgc` dans le `localStorage`, que `count.js` respecte de lui-même, posé à la connexion admin). Avec le mot de passe admin, `window.dcAdmin` montre le bouton « Visites » sur /releves/ et fait de « màj » (en-tête de la carte) un lien vers /releves/. Ce n'est qu'un bouton caché : les chiffres restent protégés par le compte GoatCounter. En local (127.0.0.1), GoatCounter ne compte rien.
- **Aperçu de partage** (WhatsApp, etc.) : balises Open Graph dans `templates/login.html`, la seule page lisible sans mot de passe (titre, phrase « Les places libres dans les refuges pour le prochain week-end. », image). L'image `templates/og.png` (1200 × 630, teinte crépuscule de l'en-tête) est fixe et ne montre aucune donnée ; `bin/build-site` la copie à la racine du site. Source : `templates/og.svg` (Fraunces, IBM Plex Mono), à re-rendre en PNG après une modification. Les applis gardent l'aperçu en cache : un changement peut mettre quelques jours à se voir.
- **Les mots de passe** : secret GitHub `SITE_PASSWORDS` (Settings → Secrets and variables → Actions), une ligne `public:…` ou `admin:…` par mot de passe (lignes vides et `#` ignorées ; le mot de passe peut contenir `:` ; au moins un de chaque, tous différents). Copie locale dans `users.txt` (jamais commité), puis `gh secret set SITE_PASSWORDS -R jor-di/ffcam-huts < users.txt`.
- **Ajouter, retirer, changer un mot de passe** : modifier le secret, puis Actions → « Update availability » → Run workflow (ou attendre le prochain relevé). Un mot de passe retiré ne marche plus dès cette publication, même dans un navigateur qui avait retenu la connexion ; les autres restent valables.
- **Côté navigateur** : « Se souvenir de moi » garde la clé dérivée du mot de passe (pas le mot de passe) et son rôle (`public` / `admin`) dans le `localStorage` ; sinon elle ne dure que le temps de l'onglet. Une clé publique retenue n'ouvre pas /releves/ : l'écran de connexion dit « Cette page demande le mot de passe admin. » sans oublier la clé (elle ouvre toujours le reste). Un lien « déconnexion » (à côté de « ← Retour à la carte », en haut de /a-propos/ et /releves/) l'efface. Sur Chrome et Edge, la page propose aussi d'enregistrer le mot de passe dans le gestionnaire de mots de passe du navigateur, sous le compte « Dernière couchette » (API Credential Management : sans navigation ni requête, Chrome ne repère pas la connexion de lui-même), et s'en sert pour se connecter seule sur un appareil où rien n'est retenu ; la déconnexion coupe cette connexion automatique jusqu'au prochain login.
- **Sans le secret**, l'étape « Protect the site » échoue et rien n'est publié (le site en ligne garde la version précédente ; l'historique est déjà enregistré). En local, `bin/protect-site DIR --allow-public` laisse les pages en clair.

Fonctionnement (`bin/protect-site site`) :

- À chaque publication, deux clés aléatoires (AES-256) : `Kp` chiffre en AES-GCM les pages publiques, `Ka` les pages admin (les dossiers de `ADMIN_DIRS` : `releves/`).
- Chaque mot de passe donne sa clé par PBKDF2-HMAC-SHA256, 600 000 itérations, sel = SHA-256(`dernierecouchette:site`). Le sel est fixe, pour que le navigateur ne fasse qu'un calcul et que la clé retenue reste valable d'une publication à l'autre.
- Une page publique contient `Kp` chiffrée une fois par mot de passe (public et admin) ; une page admin, `Ka` chiffrée une fois par mot de passe admin seulement. Chaque entrée porte son rôle (`role`), les entrées admin en premier.
- Au login, le navigateur (WebCrypto) refait le calcul, essaie les entrées l'une après l'autre (une entrée qui n'est pas la sienne échoue tout de suite, en AES-GCM), ouvre la clé de la page, déchiffre la page et la met à la place de l'écran de connexion. Les scripts sont relancés dans l'ordre, sans `document.write`, que Chrome peut bloquer sur un réseau mobile lent.

Limites :

- Le dépôt est public : le code et la branche `data` (historique brut des places et journal des relevés `fetch_log.json`) restent lisibles sur GitHub. Seules les pages publiées sont protégées.
- Un mot de passe faible se casse hors ligne (les pages chiffrées sont téléchargeables) : choisir des mots de passe longs.
- Une personne connectée peut copier ce qu'elle voit ou partager le mot de passe : le mot de passe public est fait pour circuler, il filtre et avertit plus qu'il ne protège.

## Opérations courantes

Au quotidien il n'y a rien à faire : cron-job.org lance le relevé, qui publie seul. Les données et les alertes : voir [Maintenance](#maintenance). Les commandes se lancent à la racine du dépôt.

| Quand | Commande | Notes |
| --- | --- | --- |
| Modifier le code ou la carte | éditer, puis `git commit` + `git push` | le push relance un relevé et republie |
| Voir le résultat en local | `bin/fetch-availability && bin/build-site && xdg-open map.html` | sans `--history`, rien n'est écrit dans `history/` (pas de divergence avec l'historique en ligne) |
| Forcer une mise à jour en ligne | onglet Actions → « Update availability » → Run workflow | |
| Ajouter, retirer ou changer un mot de passe public ou admin | modifier le secret `SITE_PASSWORDS`, puis Run workflow | voir [Accès](#accès-mot-de-passe-public-ou-admin) |
| Tester l'écran de connexion en local | `bin/build-site -o site/index.html && SITE_PASSWORDS=$'public:test\nadmin:chef' bin/protect-site site && python3 -m http.server -d site 8000` | ouvrir http://127.0.0.1:8000/ (WebCrypto exige `localhost`/`127.0.0.1` ou HTTPS) |
| Vérifier la fusion gardé / « Non Gardé » (après `bin/refresh-huts`) | `ruby -Ilib -rjson -rmap_data -e 'h=JSON.parse(File.read("huts.json"))["huts"].to_h{\|x\| [x["id"], x.merge("nights"=>{})]}; MapData.merge_winter_rooms(h); puts h.values.select{\|x\| x["type"]=="refuge_non_garde"}.map{\|x\| x["name"]}'` | liste les « Non Gardé » restés seuls ; aujourd'hui 5 (Goûter, Tête Rousse, Argentière, Leschaux, Platé : leur refuge gardé n'est pas dans la centrale) |
| Un refuge n'a pas de GPS | ajouter une entrée dans `catalog/manual/coordinates_overrides.json` (via Nominatim), relancer `bin/refresh-coordinates` | 7 corrections aujourd'hui |
| Ajouter un refuge Refuge Pro | trouver le slug (`https://refuge-pro.com/embed/calendrier/<nom>` doit répondre), l'ajouter dans `catalog/manual/manual_huts.json` avec `refugepro`, position (Nominatim) et téléphone (`telephoneRefuge` de la page), puis `bin/refresh-huts && bin/refresh-links` | voir l'annexe |
| Ajouter un refuge Open System hors Vanoise | site contenant un widget `ui:"OPRF-<n>"` (script `open-system.fr`) : entrée dans `catalog/manual/manual_huts.json` avec `"opensystem": true` (et `"guarded"`, ses saisons de gardiennage, si le widget vend aussi les nuits hors gardiennage, comme la Glière), id `OPRF-<n>`, position, `site` (page du widget, bouton « Résa » (icône calendrier)), `website`, téléphone, email, puis `bin/refresh-huts && bin/refresh-coordinates && bin/refresh-links` | ajouter aussi ses réponses (planning, Camptocamp) aux deux scénarios de `tests/fixtures/` (voir [tests/README.md](tests/README.md)) ; exemple : le Goléon (voir aussi la [recherche du 25/11/2026](#refuges-gardés-repérés-mais-non-ajoutés-recherche-du-25112026)) |
| Ajouter un refuge WP Booking System | page du site contenant `wpbs-container` : entrée dans `catalog/manual/manual_huts.json` avec `"wpbs": [{"url": "<page>"}]`, id `WPBS-<nom>`, position, site, téléphone, email, puis `bin/refresh-huts && bin/refresh-links` | ajouter aussi sa réponse aux deux scénarios de `tests/fixtures/` (voir [tests/README.md](tests/README.md)) |
| Ajouter un refuge réservable seulement par téléphone | entrée dans `catalog/manual/manual_huts.json` sans `refugepro` ni `wpbs` (position, site, téléphone, email), avec `"guarded"` (ses saisons de gardiennage) si on les connaît : sinon il est « sur demande » toute l'année ; avec des saisons, ajouter aussi `"watch"` (pages où elles sont publiées), puis `bin/check-links --accept-seasons <id>` | voir [Vérification des liens](#vérification-des-liens) |
| Saisons d'un refuge à revoir (issue « Saisons de gardiennage à revoir ») | relire la page, corriger `"guarded"` dans `catalog/manual/manual_huts.json`, puis `bin/check-links --accept-seasons <id>` et pousser | l'issue se ferme au contrôle suivant |
| Ajouter un portail de la centrale | `bin/refresh-huts --portals FFCAM VANOISE NEOUVIELLE BOREON OPENSYSTEM ENTREPYRPYRENEES` | ou modifier `Couchette::DEFAULT_PORTALS` dans `lib/couchette.rb` |
| Récupérer l'historique | `git pull` dans `history/` | avant tout relevé local avec `--history` |
| Tester une autre date | `bin/fetch-availability --date 2027-02-20 --nights 2` | |
| Lancer les tests | `tests/unit.sh && tests/check.sh` | hors ligne, une quinzaine de secondes ; aussi au début de chaque relevé GitHub Actions |
| Changer de version de Ruby | modifier `.ruby-version` (version proposée par `ruby/setup-ruby`), lancer les tests avec cette version | |
| Ajouter la couche IGN SCAN 25 | remplir `IGN_API_KEY` dans `secrets.env`, puis `bin/build-site` | la clé finit en clair dans la page publiée |

## Tests

Deux commandes, hors ligne, lancées aussi par GitHub Actions avant chaque relevé (un échec arrête le relevé avant l'historique et la publication) :

- `tests/unit.sh` : tests unitaires minitest (`tests/unit/`, quelques secondes) : dates des week-ends, formats des fichiers, règles de réservation, lecture du calendrier WP Booking System (page enregistrée réduite, `tests/unit/fixtures/`), historique et journal, chiffrement des pages (`bin/protect-site`), fusion des « Non Gardé » FFCAM et liens des fiches (`lib/map_data.rb`), alertes (`bin/check-fetch-alerts` : 10 relevés de suite ; verdicts de `bin/check-links` ; issue GitHub sans jeton), limiteur de politesse, erreurs HTTP, ligne de commande, et le fait que `bin/fetch-availability` n'écrit pas `history/` sans `--history`.
- `tests/check.sh` (ou `tests/check.sh ruby`) : rejoue tout le pipeline (réponses HTTP enregistrées dans `tests/fixtures/`, corps compressés en gzip, horloge fixée par `COUCHETTE_NOW`) dans un dossier temporaire et compare octet par octet chaque fichier produit (JSON, CSV, `history/`, `map.html`, `releves/index.html`) à `tests/golden/`, les sorties de l'ancienne version Python.

Toutes les requêtes passent par `Couchette.fetch` (`lib/http.rb`), qui les enregistre (`COUCHETTE_RECORD_DIR`) ou les rejoue (`COUCHETTE_REPLAY_DIR`) ; sans ces variables, rien ne change. Format des enregistrements, scénarios, erreurs ajoutées à la main et façon de réenregistrer : [tests/README.md](tests/README.md).

## En suspens

Ce qui reste à décider ou à brancher. Retirer une ligne quand elle est réglée.

| Sujet | Ce qui manque | Pour le régler |
| --- | --- | --- |
| Refuge de la Coire : saison d’été | Seule la [page d’hiver](https://www.refugedelacoire.fr/reservations-hiver/) est lue. La [page d’été](https://www.refugedelacoire.fr/reservations-ete/) a deux calendriers WP Booking System (14 et 15, à partir de juin 2027) dont on ne sait pas encore à quoi chacun correspond (dortoir / bivouac ?). Aujourd’hui, si une page a plusieurs calendriers, un jour est pris dans le premier, sans additionner les places. | Décider comment combiner les deux calendriers (n’en garder qu’un avec `calendars`, ou additionner les places, ce qui demande une petite évolution de `Couchette.fetch_wpbs_availability`), puis ajouter `{"url": "https://www.refugedelacoire.fr/reservations-ete/"}` à la liste `wpbs` de la Coire dans `catalog/manual/manual_huts.json`. À faire au printemps, avant l’ouverture des réservations d’été. |
| Saisons de gardiennage écrites à la main | Glière, Selle, Habert d'Aiguebelle : `"guarded"` dans `catalog/manual/manual_huts.json`, d'après leur site en novembre 2026 (Selle : dates de printemps 2026) ; Aiguebelle d'après refuges.info en décembre 2026 (15/01 → 15/10), son site ne donnant pas de dates. Le Nant du Beurre n'en a plus besoin depuis sa réservation en ligne (décembre 2026 : l'API dit les nuits fermées). | Surveillé par `bin/check-links` (pages `"watch"`, issue « Saisons de gardiennage à revoir ») : corriger quand l'issue s'ouvre, puis `--accept-seasons`. |

## Pièges connus et décisions

**Pièges**

- Un refuge peut avoir des places libres et être fermé (`CLOSE`) : « réservable » = `OPEN` **et** places > 0.
- Les « Non Gardé » sont des entrées séparées de leur refuge gardé dans la centrale (salle hors-sac) ; en hiver ce sont presque les seuls réservables. Sur la carte, ils sont fusionnés avec leur refuge gardé (voir « Gardé / non gardé, une propriété de la nuit »).
- Les emails des refuges sont obfusqués (`name<a></a><ff></ff>…`) : seule la partie avant @ est fiable ; elle donne le site `name.ffcam.fr`.
- Les tâches planifiées GitHub partent avec retard (minutes, parfois des heures : 8 h le 22/11/2026) ou pas du tout, et sont désactivées après 60 jours sans activité : d'où cron-job.org, et plus de `schedule` dans le workflow (voir « Déclenchement par cron-job.org »).
- Le dépôt peut être modifié directement sur GitHub (ça a été le cas du README) : faire `git pull --rebase` avant de pousser.
- Le Ratou n'a ni site ni position exacte (panneau « Chalet du Ratou ») ; Averole et Orédon sont tagués autrement qu'en refuge dans OSM.

**Décisions**

- Pas de base de données : fichiers JSON/CSV versionnés ; une base hébergée seulement si on affiche l'historique de façon interactive.
- Hébergement GitHub Pages plutôt qu'un VPS (gratuit, sans maintenance) ; dépôt public accepté.
- Une seule requête par refuge et par relevé (charge FFCAM ~3 000 requêtes/jour en saison) ; pas de 2e requête pour voir plus loin.
- Politesse envers les sites interrogés (`Couchette.polite` dans `lib/http.rb`) : au plus 2 requêtes simultanées et 0,3 s minimum entre deux départs par site, quel que soit le nombre d'ouvriers (`--workers`, 4 par défaut). Un relevé complet prend ~80 s (152 requêtes) ; en cas d'échec, 3 essais espacés de 2 puis 4 s, délai de 30 s par lecture et 60 s au total par requête (un serveur qui envoie quelques octets de temps en temps ne déclenchait pas le délai de lecture : le 4/12/2026 un relevé est resté bloqué jusqu'à l'annulation par GitHub au bout de 15 min). Toutes les 30 s, `bin/fetch-availability` écrit dans le log les refuges encore en cours après une minute (« still fetching … »).
- Clés : la clé d'exemple de la doc Skitour et les accès privés IGN n'ont pas été utilisés ; uniquement des clés personnelles.
- Les noms « FFCAM » / « CAF » sont évités dans le nom du site (marques de la fédération).
- Réécriture en Ruby (novembre 2026) : le code Python d'origine a été porté script par script dans `rb/` (devenu `bin/` + `lib/` le 24/11/2026, module `Ffcam` renommé `Couchette`), vérifié en rejouant les mêmes réponses HTTP et en comparant chaque fichier produit octet par octet (`tests/check.sh`), puis supprimé. Toujours sans dépendance (bibliothèque standard seulement).
- `lib/py.rb` écrit les fichiers exactement comme la version Python (nombres `1e+16`, arrondis, JSON `", "` / `": "` et échappements, CSV en `\r\n`, `True`) : l'historique de la branche `data` et les JSON du dépôt sont comparés et versionnés ligne à ligne, un changement de format aurait produit un énorme diff sans changement réel, et `tests/golden/` (sorties Python) reste la référence. Les noms et messages d'erreur (`TimeoutError: The read operation timed out`…) sont gardés pour la même raison (`fetch_log.json`, CSV).

## Annexe : source de chaque refuge

Chaque refuge de `catalog/huts.json` a un champ `portal` qui dit d'où vient sa liste et comment ses places sont relevées. Les deux scripts concernés sont toujours `bin/refresh-huts` (liste des refuges) puis `bin/fetch-availability` (places), qui appellent les méthodes du module `Couchette` indiquées (`lib/sources.rb` et `lib/sources/`).

| `portal` | Refuges | Liste des refuges (`bin/refresh-huts` → `Couchette.fetch_huts`) | Places (dans `bin/fetch-availability`) | Identifiant |
| --- | --- | --- | --- | --- |
| `FFCAM` | 116 | `Couchette.fetch_centrale_huts` : `structuresList` de la centrale, `apporigin=FFCAM` | `Couchette.fetch_centrale_availability` : POST `action=availability`, calendrier HTML | `BK_STRUCTURE:<n>` |
| `VANOISE` | 8 | idem, `apporigin=VANOISE` (refuges absents du portail FFCAM) | idem, `apporigin=VANOISE` | `BK_STRUCTURE:<n>` |
| `NEOUVIELLE` | 3 | idem, `apporigin=NEOUVIELLE` | idem | `BK_STRUCTURE:<n>` |
| `BOREON` | 1 | idem, `apporigin=BOREON` | idem | `BK_STRUCTURE:<n>` |
| `OPENSYSTEM` | 32 | `Couchette.fetch_opensystem_huts` : menu de refuge-leisse.vanoise.com + widget `OPRF` de chaque site ; hors Vanoise (20) : `catalog/manual/manual_huts.json` (`opensystem`) | `Couchette.fetch_opensystem_availability` : JSONP `etape-rest.for-system.com` | `OPRF-<n>` |
| `REFUGEPRO` | 11 | `catalog/manual/manual_huts.json` (entrées avec `refugepro`) | `Couchette.fetch_refugepro_availability` : page `refuge-pro.com/embed/calendrier/<slug>` | `RP-<slug>` |
| `WPBS` | 1 | `catalog/manual/manual_huts.json` (entrées avec `wpbs`) | `Couchette.fetch_wpbs_availability` : calendrier WP Booking System de la page du site (`Couchette.parse_wpbs`) | `WPBS-<nom>` |
| `DISPO` | 1 | `catalog/manual/manual_huts.json` (entrées avec `dispo`) | `Couchette.fetch_dispo_availability` : API `/api/dispo` du site du refuge | `MANUAL-nant-du-beurre` (id d'avant) |
| `MANUAL` | 1 | `catalog/manual/manual_huts.json` (entrées sans `refugepro`, `wpbs`, `opensystem` ni `dispo`) | aucune requête : nuits « sur demande » | `MANUAL-<nom>` |

Coordonnées : `bin/refresh-coordinates` (OpenStreetMap, ou position donnée dans `catalog/manual/manual_huts.json`, ou `catalog/manual/coordinates_overrides.json`). Liens : `bin/refresh-links` (Camptocamp, Skitour).

Les 115 refuges du portail FFCAM sont listés dans `catalog/huts.json` (nom, id, site `*.ffcam.fr`) et ne sont pas répétés ici. Tous les autres :

### Portail VANOISE de la centrale FFCAM (Parc national de la Vanoise)

| Refuge | Identifiant |
| --- | --- |
| Refuge Entre-Deux-Eaux | `BK_STRUCTURE:5h5skpilec4l` |
| Refuge de Plan Sec | `BK_STRUCTURE:5a1mymmzijik` |
| Refuge de l'Arpont | `BK_STRUCTURE:xxxld3htkpn` |
| Refuge de l'Orgère | `BK_STRUCTURE:5a1nrby5i831` |
| Refuge de la Fournache | `BK_STRUCTURE:5a1ngkc39duv` |
| Refuge de la Valette | `BK_STRUCTURE:5a1novae31ez` |
| Refuge du Roc | `BK_STRUCTURE:5a1njyztnljl` |
| Refuge du Saut | `BK_STRUCTURE:5a1nww29smum` |

### Portails NEOUVIELLE et BOREON de la centrale FFCAM

| Refuge | Identifiant |
| --- | --- |
| Refuge d'Aygues-Cluses | `BK_STRUCTURE:xxx5ybjcpt6a` |
| Refuge d'Orédon | `BK_STRUCTURE:iyuctdomm9k` |
| Refuge de l'OULE | `BK_STRUCTURE:xxx5ylsjmuv1` |
| Gîte du Boréon | `BK_STRUCTURE:5e92vrpttey6` |

### Open System (Parc de la Vanoise et ajoutés à la main)

| Refuge | Identifiant (`ui:` du widget) |
| --- | --- |
| Refuge de Plaisance | `OPRF-93151` |
| Refuge de Plan du Lac | `OPRF-92949` |
| Refuge de Prariond | `OPRF-93152` |
| Refuge de Rosuel | `OPRF-93149` |
| Refuge de Turia | `OPRF-93145` |
| Refuge de Vallonbrun | `OPRF-92996` |
| Refuge de la Femma | `OPRF-92951` |
| Refuge de la Leisse | `OPRF-92948` |
| Refuge de la Martin | `OPRF-93146` |
| Refuge du Bois | `OPRF-93150` |
| Refuge du Col du Palet | `OPRF-93148` |
| Refuge du Fond des Fours | `OPRF-93147` |

Hors Vanoise, ajoutés à la main dans `catalog/manual/manual_huts.json` (`"opensystem": true`), position et altitude de refuges.info sauf pour le Goléon, contacts pris sur leur site. Les trois du Queyras classés gîtes d'étape sur refuges.info sont de vrais refuges, gardés et réservés comme les autres :

| Refuge | Identifiant | Remarques |
| --- | --- | --- |
| Refuge du Goléon | `OPRF-130844` | Villar-d'Arêne (La Grave), 2472 m. Widget sur la page « Réserver » de [refugedugoleon.com](https://refugedugoleon.com/) ; 19 couchages ; position OSM way/116800177 ; ouvert l'hiver du 1/02 au 11/04 et l'été du 13/06 au 12/09 (2026). |
| Refuge des Fonts | `OPRF-71503` | Sixt-Fer-à-Cheval (Haut-Giffre), 1368 m. Widget sur l'accueil de [lesfonts.com](https://www.lesfonts.com/). |
| Refuge du Grenairon | `OPRF-70785` | Sixt-Fer-à-Cheval, 1974 m. Widget sur la page [« Tarifs et réservation »](http://grenairon.com/tarifs-et-reservation/). |
| Refuge Alfred Wills | `OPRF-48837` | Lac d'Anterne, 1810 m. Widget sur la page [module-reserv](https://refuge-wills.com/module-reserv/). |
| Refuge du Requin | `OPRF-135092` | Chamonix (Mer de Glace), 2516 m. Widget sur la page [« Réservation »](https://refugedurequin.fr/reservation/). |
| Refuge de Bostan | `OPRF-128664` | Samoëns, 1770 m. Pas de widget : le site renvoie vers sa [page Open System](https://prestataire.for-system.com/f128664_fr-.aspx) ; le planning répond pour 128664. |
| Refuge du Ruitor | `OPRF-135180` | Sainte-Foy-Tarentaise, 2038 m. Widget sur l'[accueil](https://ruitor.com/refuge_v2/accueil/accueil.php). |
| Refuge de la Glière | `OPRF-118005` | Champagny-en-Vanoise, 2010 m. Widget (HTML intégré dans Wix) sur la page [« Réservations »](https://www.refugedelagliere.fr/reservations). Gardé de mi-juin à septembre (`"guarded": [["06-15", "09-30"]]`) ; le widget vend aussi les nuits non gardées, relevées `UNGUARDED` (« Non gardé », lit non garanti). Téléphone l'été seulement. |
| Refuge du Pic du Mas de la Grave | `OPRF-127248` | La Grave, 1944 m. Widget sur la page [« Réservations »](https://refugedupicdumasdelagrave.fr/reservations/). |
| Refuge Evariste Chancel | `OPRF-47925` | La Grave, 2506 m, au-dessus du téléphérique des glaciers de la Meije. Widget (HTML intégré dans Wix) sur la page [« Tarifs & Réservation »](https://www.refuge-chancel.com/tarifs-reservation). Ouvert l'hiver de mi-décembre au 1er mai et l'été de mi-juin à mi-septembre. |
| Refuge Agnel | `OPRF-38275` | Molines-en-Queyras, 2585 m. Réservé via le site des refuges du Queyras ([montourduqueyras.fr](https://www.montourduqueyras.fr/fr/il4-refuge_i38275-refuge-agnel.aspx)). |
| Refuge de Furfande | `OPRF-38255` | Arvieux, 2291 m. Widget sur [refugedefurfande.com](https://www.refugedefurfande.com/reservation) et sur [montourduqueyras.fr](https://www.montourduqueyras.fr/fr/il4-refuge_i38255-refuge-de-furfande.aspx). |
| Refuge des Fonts de Cervières | `OPRF-38263` | Cervières, 2040 m. Via [montourduqueyras.fr](https://www.montourduqueyras.fr/fr/il4-refuge_i38263-refuge-des-fonts.aspx). |
| Refuge de la Cime | `OPRF-38256` | Ceillac, 1822 m. Classé gîte d'étape sur refuges.info. Via [montourduqueyras.fr](https://www.montourduqueyras.fr/fr/il4-refuge_i38256-refuge-de-la-cime.aspx). |
| Refuge de Basse Rua | `OPRF-38259` | Arvieux, 1760 m. Classé gîte d'étape sur refuges.info. Via [montourduqueyras.fr](https://www.montourduqueyras.fr/fr/il4-refuge_i38259-refuge-de-basse-rua.aspx). |
| Refuge de la Blanche | `OPRF-38260` | Saint-Véran, 2499 m. Classé gîte d'étape sur refuges.info. Via [montourduqueyras.fr](https://www.montourduqueyras.fr/fr/il4-refuge_i38260-refuge-de-la-blanche.aspx). |
| Refuge du Rulhe | `OPRF-130670` | Ariège, 2185 m. Widget sur la page [« Contact »](https://rulhe.com/contact/). |
| Refuge d'En Beys | `OPRF-65730` | Orlu (Ariège), 1980 m. Widget sur la page [« Réserver »](https://refuge-enbeys.com/fr/le-refuge-mode-d-emploi/reserver.html). |
| Refuge des Camporells | `OPRF-101222` | Capcir, 2240 m. Pas de site : [page Open System](https://agrepy-mb-prestataire.for-system.com/f101222_fr-.aspx) du réseau AGREPY ; ouvert l'hiver. |
| Refuge de Sant Guillem | `OPRF-102187` | Vallespir, 1283 m. Widget sur la page [« Contact »](https://refugesantguillem.com/contact/). |

### Refuges archivés

Retirés du site mais gardés dans `catalog/manual/archived_huts.json` (date, raison, ancienne entrée). Pour en remettre un : recopier son `entry` dans `catalog/manual/manual_huts.json`, le retirer de `archived_huts.json`, puis `bin/refresh-huts`, `bin/refresh-coordinates`, `bin/refresh-links`.

| Refuge | Identifiant | Archivé le | Raison |
| --- | --- | --- | --- |
| Refuge l' Auberge de Bellecombe | `BK_STRUCTURE:xxx5xjr51ovb` | 06/12/2026 | Vanoise, 2349 m, portail VANOISE de la centrale FFCAM. Réponse vide (aucune nuit) à chaque relevé depuis le 05/12/2026. Site [aubergedebellecombe.com](https://www.aubergedebellecombe.com/). |
| La Loge à Ponard | `OPRF-73092` | 01/12/2026 | Haut-Jura, 1182 m, Open System. Site [lalogeaponard.com](https://www.lalogeaponard.com/) hors ligne (nom de domaine introuvable) : plus de page de réservation à proposer. |

### Refuges gardés repérés mais non ajoutés (recherche du 25/11/2026)

Méthode : refuges.info, type « refuge gardé » (`https://www.refuges.info/api/bbox?bbox=-2,41.5,8,47&type_points=10&format=geojson&detail=complet&nb_points=all`) : 328 refuges, dont 230 absents du catalogue (à 600 m près ou par le nom) ; 86 en France, les autres en Suisse, Italie, Espagne, Andorre (non regardés). Pour chacun des 86, le site indiqué par refuges.info (accueil et jusqu'à 3 pages « réservation / tarifs / contact ») a été parcouru à la recherche d'un outil de réservation connu. Détection automatique : un outil chargé seulement plus loin dans le site a pu échapper. Les refuges Open System trouvés sont dans le tableau ci-dessus ; le reste :

**Réservation en ligne, mais avec un outil que le code ne lit pas** (nouvelle source à écrire) :

| Refuge | Outil | Remarques |
| --- | --- | --- |
| Refuge de La Tour de Borne (Drôme) | WP Simple Booking Calendar (`wpsbc`), pas WP Booking System | [page réservation](https://latourdeborne.org/reservation/) : jours vert / orange / rouge, mis à jour à la main, sans nombre de places ; seulement pour la gestion libre (septembre à juin). |
| Refuge de la Combe Madame (Belledonne) | WP Booking Calendar (`wpbc`) | [combemadame.fr](https://www.combemadame.fr/) |
| Refuge du Plan de l'Aiguille (Chamonix) | WP Booking Calendar (`wpbc`) | [refugeplandelaiguille.com](https://www.refugeplandelaiguille.com/) |
| Refuge du Carrelet (Écrins) | MotoPress Hotel Booking (`mphb`) | [refugeducarrelet.com](https://refugeducarrelet.com/) |
| Refuge Robert Blanc (Beaufortain) | HBook | [refugerobertblanc.fr](https://refugerobertblanc.fr/) |
| Refuge des Cosmiques, Refuge de la Charpoua (Chamonix) | site de réservation de la Compagnie des guides | [reservation.chamonix-guides.com](https://reservation.chamonix-guides.com/refuge-de-la-charpoua.html) |
| Refuge du Soreiller (Écrins) | HelloAsso | paiement seulement, pas de calendrier |

**Refuges FFCAM absents de la centrale** (ils y apparaîtront seuls s'ils y entrent) : Durier, Gros Morond (réservation par téléphone) ; Croix du Bonhomme (fermé pour travaux) ; Pilatte (fermé par arrêté municipal) ; Bérarde, Châtelleret, Balaïtous (pas de réservation en ligne sur leur site) ; Nid d'Aigle (lien du site en 404) ; Bastan (fermé, en attente de travaux).

**Site en panne ou absent** : Jean Collet (404), Plan Glacier (500), Lacs Merlet (403), Chardonnière (nom de domaine introuvable), Mas de la Barque (délai dépassé) ; une quinzaine sans site sur refuges.info.

**Formulaire, téléphone ou rien de détectable** (candidats pour `MANUAL`, « sur demande », coordonnées à vérifier une par une) : Longon, Estrop, Gorgerette, Mont Chiran (04, 06) ; Bassiès, Estagnous (Ariège) ; Buron d'Eylac (Cantal) ; Ubine (Airbnb), Lessy, Spée, Vogealle, Folly (Haute-Savoie) ; Adèle Planchard, Chancel, Vallonpierre, Gîte des Trois Cols (Hautes-Alpes) ; Wallon-Marcadau, Migouélou, Espuguettes, Hospice du Rioumajou (Hautes-Pyrénées) ; Alpe du Pin, Muzelle (fiche du Parc des Écrins), Fare, Pierre du Carre (Isère) ; Arlet, Ayous (Pyrénées-Atlantiques) ; Ras de la Carança, Puigmal (Pyrénées-Orientales) ; Plan Lombardie, la Balme (Savoie).

### Refuge Pro (ajoutés dans `catalog/manual/manual_huts.json`)

| Refuge | Calendrier |
| --- | --- |
| Refuge Buffère | [`refuge-buffere`](https://refuge-pro.com/embed/calendrier/refuge-buffere) |
| Refuge I Re Magi | [`re-magi`](https://refuge-pro.com/embed/calendrier/re-magi) |
| Refuge Laval | [`laval`](https://refuge-pro.com/embed/calendrier/laval) |
| Refuge Ricou | [`ricou`](https://refuge-pro.com/embed/calendrier/ricou) |
| Refuge Terzo Alpini | [`terzo-alpini`](https://refuge-pro.com/embed/calendrier/terzo-alpini) |
| Refuge de Terre Rouge | [`refuge-de-terre-rouge`](https://refuge-pro.com/embed/calendrier/refuge-de-terre-rouge) |
| Refuge des Marches | [`marches`](https://refuge-pro.com/embed/calendrier/marches) |
| Refuge du Chardonnet | [`chardonnet`](https://refuge-pro.com/embed/calendrier/chardonnet) |
| Refuge du Clôt des Vaches | [`refuge-du-clot-des-vaches`](https://refuge-pro.com/embed/calendrier/refuge-du-clot-des-vaches) |
| Refuge du Galibier | [`galibier`](https://refuge-pro.com/embed/calendrier/galibier) |
| Rifugio Guido Rey | [`rifugio-guido-rey`](https://refuge-pro.com/embed/calendrier/rifugio-guido-rey) |

### WP Booking System (ajoutés dans `catalog/manual/manual_huts.json`)

| Refuge | Identifiant | Calendrier |
| --- | --- | --- |
| Refuge de la Coire | `WPBS-coire` | [réservations hiver](https://www.refugedelacoire.fr/reservations-hiver/) (calendrier 12) ; été pas encore lu |

### Site du refuge avec `/api/dispo` (ajouté dans `catalog/manual/manual_huts.json`)

| Refuge | Identifiant | Réservation |
| --- | --- | --- |
| Refuge du Nant du Beurre | `MANUAL-nant-du-beurre` | [refugedunantdubeurre.fr](https://refugedunantdubeurre.fr/#reservation) (API `https://refugedunantdubeurre.fr/api/dispo`) ; gardé du 12/12 au 28/03 |

### Sans réservation en ligne lisible (ajoutés dans `catalog/manual/manual_huts.json`)

| Refuge | Comment réserver |
| --- | --- |
| Refuge de la Selle | tél. 09 70 02 03 83 · [site](https://www.refugedelaselle.com/contact/) ; gardé au printemps (21/03 → début mai) et l'été (6/06 → 6/09), fermé sur la carte en dehors (refuge d'hiver payé sur HelloAsso) |
| Habert d'Aiguebelle (Belledonne, 1740 m) | tél. 09 88 19 02 03 ou habertaiguebelle@gmail.com · [site](https://refugedaiguebelle.fr/) ; refuge privé de l'association LM7 (comme les 7 Laux), réservation confirmée par un chèque d'acompte de 15 €/pers. ; gardé du 15/01 au 15/10 selon refuges.info (le site ne donne pas de dates), fermé sur la carte en dehors |
