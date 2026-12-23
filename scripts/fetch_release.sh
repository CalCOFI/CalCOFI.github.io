#!/usr/bin/env bash
# fetch_release.sh — put the release's catalog sidecars in _data/ so Jekyll can build the
# dataset pages from the record and nothing else. Run before `bundle exec jekyll build`
# (scripts/build.sh does both; .github/workflows/{pages,refresh}.yml run it too).
#
#   _data/datasets.json           the record (calcofi4db::build_dataset_catalog(), schema 1.x)
#   _data/versions.json           the release history (the release strip's "all releases")
#   _data/grid.geojson            the station-grid cells (the extent map's backdrop; 225 from v2026.10.04)
#   _data/coverage_stations.json  which grid cells each dataset actually sampled, and how much
#                                 (~470 KB; read at BUILD time to draw the map's filled marks —
#                                 never shipped to the browser)
#   _data/release_catalog.json    the release's own catalog.json (what a row is on the front door:
#                                 organism observations, measurements, the taxon table's size)
#   _data/release_coverage.json   the release's own coverage.json (~660 KB) — `taxa[]`, one row per
#                                 taxon OBSERVED, with its rank and the datasets it was seen in: the
#                                 front door's species count and each dataset page's (plan
#                                 2026-09-09 § D4). Read at BUILD time, never shipped to the browser
#   _data/release_anchors.json    the version ids the rendered RELEASES.html really carries, so the
#                                 ship's log anchors a release entry only where the page has a
#                                 heading for it (plan 2026-09-09 § N2)
#   _data/dataset_measurements.json  every PER-CAST measurement_type each dataset ships
#                                 (sample_measurement), measured from the release's own parquet
#                                 through the catalog by scripts/fetch_dataset_measurements.py — the
#                                 record's coverage.variables[] is the `obs` grain only, so a dataset
#                                 page listed 2 of calcofi_ctd-derived's 9 measurements (#26). Needs
#                                 python `duckdb`; absent, the pages list profile variables only
#   _data/taxa.json               the species catalog record (calcofi4db::build_taxa_catalog(),
#                                 schema 1.0, ~2.4 MB) — every taxon with an observation at or below
#                                 it, its lineage, its per-dataset observations and the names each
#                                 dataset uses. _plugins/species.rb draws /species/ from it and
#                                 NOTHING else; without it the site builds with no species pages
#                                 (plan 2026-09-09 § D7)
#   _data/measurements.json       the measurements catalog record
#                                 (calcofi4db::build_measurements_catalog(), schema 1.1, ~170 KB) —
#                                 one entry per measurement KEY with its series, per-year, per-month,
#                                 per-depth-band and per-flag counts, bounds and related keys. A
#                                 per-cast key (grain "sample", read from sample_measurement) is one
#                                 entry too; the schema version does not move for it (additive field)
#                                 _plugins/measurements.rb draws /measurements/ from it and NOTHING
#                                 else; without it the site builds with no measurement pages and the
#                                 front door's measurement doors fall back to the Explorer
#                                 (plan 2026-09-10 § D4, the D-2 rule)
#   _data/taxa_media.json         the species FACES sidecar (scripts/fetch_species_media.py,
#                                 schema 1.0) — per taxon the PhyloPic silhouette, a licensed
#                                 photo, a drawing, the NOAA larval plate, the max length and
#                                 Wikipedia's lead.  NOT release content and NOT keyed by release:
#                                 one copy at gs://calcofi-files-public/species-media/, silently
#                                 absent, in which case the species pages draw no faces
#                                 (plan 2026-09-11 § D6)
#   _data/erddap_measurement_type.json  which of THOSE datasets' ERDDAP tables carry a
#                                 `measurement_type` variable — a measurement page constrains its
#                                 ERDDAP row per series only where the server says the column exists
#   _data/erddap_taxon_key.json   which of the record's current ERDDAP datasets carry a `taxon_key`
#                                 variable, probed once here from erddap.calcofi.io/erddap/info —
#                                 a species page constrains its ERDDAP link only where the server
#                                 says the column exists
#   _data/zip_manifest.json       the per-dataset zips a person downloads (publish_to-zip.qmd in
#                                 workflows, schema 1.x+): csv · xlsx (where it fits a sheet) · parquet, each
#                                 with its URL, bytes, sha256 and, where a format is not written, the
#                                 reason in plain words. _plugins/downloads.rb draws the Download
#                                 button, its dialog and the catalog rows' control from it. Silently
#                                 ABSENT until the first upload: then no Download button renders
#                                 anywhere and nothing else changes. ZIP_MANIFEST_URL overrides it
#                                 (a URL, a file:// URL or a plain local path), for a local build
#                                 against zips that are not uploaded yet
#
# All of them are git-ignored: the site is a rendering of the promoted release, never a copy of it.
# `_data/land.geojson` is NOT here: the coastline is cartography, not a dataset fact, so it is a
# committed asset built once by scripts/build_land.py.
#
# Resolution order — the production prefix's own `latest.txt`, and nothing else from that prefix:
#   1. GET {RELEASE_BASE}/latest.txt  → the promoted version
#   2. if {RELEASE_BASE}/{version}/datasets.json exists, that is the record
#   3. otherwise fall back to $DATASETS_RELEASE_URL (a full URL to a datasets.json), print a
#      loud NOTE, and never guess another version under the production prefix
#
# v2026.09.06 (2026-09-06) was the first promoted release to write datasets.json, so step 2 now
# succeeds and step 3 fires only if DATASETS_RELEASE_URL is set on purpose (a rehearsal).
#
# `taxa.json` is resolved exactly the same way, one release behind: the promoted release's
# {record_dir}/taxa.json first, then $TAXA_RELEASE_URL with a loud NOTE, and otherwise NOTHING is
# written — the build then draws no species pages at all rather than inventing one (plan § D-2).
# TAXA_RELEASE_URL takes a full http(s) URL *or* a local path (or a file:// URL) so a staging
# record can be rendered from disk; the bridge goes away when a promoted release carries taxa.json.
#
# `measurements.json` is resolved with MEASUREMENTS_RELEASE_URL as its bridge (plan 2026-09-10
# § D4), but since 2026-09-12 a SET variable OVERRIDES the promoted release's own file (see the
# note at the block) — the promoted file is read only when the variable is unset, and otherwise
# nothing at all — no measurement pages rather than an invented one.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DATA="$ROOT/_data"

RELEASE_BASE="${CALCOFI_RELEASE_BASE:-https://storage.googleapis.com/calcofi-db/ducklake/releases}"
RELEASES_HTML="${CALCOFI_RELEASES_HTML:-https://storage.calcofi.io/calcofi-db/ducklake/releases/RELEASES.html}"
FALLBACK_URL="${DATASETS_RELEASE_URL:-}"
TAXA_FALLBACK="${TAXA_RELEASE_URL:-}"
MEAS_FALLBACK="${MEASUREMENTS_RELEASE_URL:-}"

mkdir -p "$DATA"

# a private preview build (scripts/build_preview.sh) reads its candidate release from a private bucket,
# so every request carries CALCOFI_RELEASE_TOKEN when it is set; the public build sends no header
AUTH=()
[ -n "${CALCOFI_RELEASE_TOKEN:-}" ] && AUTH=(-H "Authorization: Bearer $CALCOFI_RELEASE_TOKEN")

get() {  # get <url> <dest>; quiet, fails on any non-2xx
  curl -fsSL --retry 3 --retry-delay 2 ${AUTH[@]+"${AUTH[@]}"} -o "$2" "$1"
}

version="$(curl -fsSL --retry 3 ${AUTH[@]+"${AUTH[@]}"} "$RELEASE_BASE/latest.txt" | tr -d '[:space:]' || true)"
if [ -z "$version" ]; then
  echo "ERROR: could not resolve $RELEASE_BASE/latest.txt" >&2
  exit 1
fi
echo "promoted release: $version"

record_url="$RELEASE_BASE/$version/datasets.json"
if get "$record_url" "$DATA/datasets.json"; then
  source_kind="promoted"
elif [ -z "$FALLBACK_URL" ]; then
  echo "ERROR: $record_url is missing and no DATASETS_RELEASE_URL fallback is set" >&2
  exit 1
else
  record_url="$FALLBACK_URL"
  source_kind="fallback"
  echo
  echo "NOTE: datasets.json from a non-promoted release ------------------------------------"
  echo "NOTE: the promoted release $version carries no datasets.json (it predates the catalog)."
  echo "NOTE: building from  $record_url"
  echo "NOTE: DATASETS_RELEASE_URL is set; unset it to render the promoted release."
  echo "NOTE: ------------------------------------------------------------------------------"
  echo
  get "$record_url" "$DATA/datasets.json"
fi

# the sidecars that travel with the record: grid.geojson from the SAME release folder, so the
# station grid and the bboxes drawn over it always come from one release
record_dir="${record_url%/*}"
get "$record_dir/grid.geojson" "$DATA/grid.geojson" ||
  echo "WARN: no grid.geojson beside the record — the extent maps will draw without the station grid" >&2

# which cells each dataset sampled: the map's filled marks, and the frame rule's second half
get "$record_dir/coverage_stations.json" "$DATA/coverage_stations.json" ||
  echo "WARN: no coverage_stations.json beside the record — the maps will draw the grid but not the sampled stations" >&2

# the release's own catalog (calcofi4db freeze_plan(): every table with its rows, bytes and objects) —
# the landing page's `taxa` number is tables[name == taxon].rows, which the record does not carry.
# Optional: an older promoted release may have none, and the page then draws no taxa tile (plan
# 2026-09-07 § D-2: a number the build cannot read is not rendered, never typed). Named
# release_catalog.json, not catalog.json, because Jekyll would load _data/catalog.json as
# site.data.catalog — the very key _plugins/datasets.rb builds.
get "$record_dir/catalog.json" "$DATA/release_catalog.json" ||
  echo "NOTE: no catalog.json beside the record — the front door draws no row counts" >&2

# the release's column dictionary (metadata.json: `columns` keyed "table.column" with units and
# meaning, the same source as the columns.csv inside every download zip). Optional: without it a
# dataset page draws no Field descriptions table (_plugins/dataset_extras.rb), never a typed one.
get "$record_dir/metadata.json" "$DATA/release_metadata.json" ||
  echo "NOTE: no metadata.json beside the record — dataset pages draw no field descriptions" >&2

# the release's measured coverage: taxa[] is every taxon actually observed, with its rank — the
# honest species count the band shows (the taxon TABLE's 2,614 rows include ancestors and vocabulary
# entries never observed). Optional, exactly like catalog.json: without it the species tile collapses
# and the dataset pages keep saying "taxa" (plan 2026-09-07 § D-2: never a typed number).
get "$record_dir/coverage.json" "$DATA/release_coverage.json" ||
  echo "NOTE: no coverage.json beside the record — the front door draws no species count" >&2

# the species catalog record: every taxon of the release's taxon table with an observation at or
# below it, with its lineage, its per-dataset counts and the name each dataset uses. Resolved
# exactly as datasets.json is (plan 2026-09-09 § D7): the promoted release's own taxa.json first,
# then the TAXA_RELEASE_URL bridge, and otherwise nothing at all — _plugins/species.rb then draws
# no /species/ pages and says so once, rather than typing a taxon anywhere.
rm -f "$DATA/taxa.json"
if get "$record_dir/taxa.json" "$DATA/taxa.json"; then
  taxa_kind="promoted"; taxa_url="$record_dir/taxa.json"
elif [ -n "$TAXA_FALLBACK" ]; then
  taxa_kind="fallback"; taxa_url="$TAXA_FALLBACK"
  echo
  echo "NOTE: taxa.json from a non-promoted release ---------------------------------------"
  echo "NOTE: the promoted release $version carries no taxa.json (it predates the species catalog)."
  echo "NOTE: building the species pages from  $taxa_url"
  echo "NOTE: TAXA_RELEASE_URL is set; unset it to render the promoted release."
  echo "NOTE: ------------------------------------------------------------------------------"
  echo
  case "$taxa_url" in
    http://*|https://*) get "$taxa_url" "$DATA/taxa.json" ;;
    # a local record: file:// or a plain path, so a staging build can render from disk
    file://*)           cp "${taxa_url#file://}" "$DATA/taxa.json" ;;
    *)                  cp "$taxa_url" "$DATA/taxa.json" ;;
  esac
else
  taxa_kind="none"; taxa_url=""
  echo "NOTE: no taxa.json beside the record and no TAXA_RELEASE_URL — the site builds with no species pages"
fi

if [ -s "$DATA/taxa.json" ]; then
  python3 - "$DATA/taxa.json" "$taxa_kind" "$taxa_url" <<'PYT'
import json, sys
path, kind, url = sys.argv[1:4]
d = json.load(open(path))
c = d.get("counts", {})
print(f"taxa {kind}: schema {d.get('schema_version')} · release {d['release']['version']} · "
      f"{c.get('pages')} pages · {c.get('taxa_observed')} taxa observed · "
      f"{c.get('species_observed')} species · {c.get('datasets')} datasets")
print(f"       {url}")
PYT

  # which of THOSE datasets' ERDDAP tables carry a taxon_key column. A species page links the
  # tabledap page of the dataset that observed it most, constrained to its taxon_key — but only
  # where the server says the column exists; otherwise the plain tabledap page. Probed once here
  # (one small GET per dataset) and cached, so Jekyll never touches the network.
  python3 - "$DATA/datasets.json" "$DATA/taxa.json" "$DATA/erddap_taxon_key.json" <<'PYE' || echo "NOTE: ERDDAP variables not probed — species pages will link the plain tabledap page" >&2
import json, sys, urllib.request
drec, trec, out = sys.argv[1:4]
rec = json.load(open(drec))
keys = {d["dataset_key"] for d in json.load(open(trec)).get("datasets", [])}
ids = []
for d in rec.get("datasets", []):
    if d.get("dataset_key") not in keys:
        continue
    for x in d.get("distributions") or []:
        # the dataset's OWN tabledap table, current, not the _sample / _attribute companions
        if (x.get("format") == "erddap" and x.get("status") != "superseded"
                and str(x.get("url", "")).endswith(".html") and x.get("id") == d["dataset_key"]):
            ids.append(x["id"])
has = {}
for i in sorted(set(ids)):
    try:
        with urllib.request.urlopen(f"https://erddap.calcofi.io/erddap/info/{i}/index.csv", timeout=20) as r:
            body = r.read().decode("utf-8", "replace")
        has[i] = any(line.startswith("variable,taxon_key,") for line in body.splitlines())
    except Exception:
        pass                      # unreachable is not a fact: the id simply gets no entry
json.dump(has, open(out, "w"), indent=1, sort_keys=True)
print(f"erddap taxon_key: {sum(has.values())} of {len(has)} probed datasets carry the column")
PYE
fi

# the measurements catalog record: one entry per measurement KEY the release carries, with its
# series, its per-year / month / depth / flag counts, its declared bounds and what fell outside
# them. Resolved exactly as taxa.json is (plan 2026-09-10 § D4): the promoted release's own
# measurements.json first, then the MEASUREMENTS_RELEASE_URL bridge, and otherwise nothing at all —
# _plugins/measurements.rb then draws no /measurements/ pages and says so once.
# Since 2026-09-12 a SET MEASUREMENTS_RELEASE_URL wins over the promoted record, not just fills its
# absence: every promoted release now carries a measurements.json, so a bridge that only filled a
# gap could never reach the site again — and the 1.1 bridge (the measurement faces, built from the
# promoted release's own tables with the newer builder) would sit unread until the next release.
# A set variable is a deliberate act; it is announced loudly and goes away when unset.
rm -f "$DATA/measurements.json"
if [ -n "$MEAS_FALLBACK" ]; then
  meas_kind="bridge"; meas_url="$MEAS_FALLBACK"
  echo
  echo "NOTE: measurements.json from MEASUREMENTS_RELEASE_URL, overriding the promoted release ----"
  echo "NOTE: building the measurement pages from  $meas_url"
  echo "NOTE: unset MEASUREMENTS_RELEASE_URL to render the promoted release $version's own record."
  echo "NOTE: ------------------------------------------------------------------------------"
  echo
  case "$meas_url" in
    http://*|https://*) get "$meas_url" "$DATA/measurements.json" ;;
    file://*)           cp "${meas_url#file://}" "$DATA/measurements.json" ;;
    *)                  cp "$meas_url" "$DATA/measurements.json" ;;
  esac
elif get "$record_dir/measurements.json" "$DATA/measurements.json"; then
  meas_kind="promoted"; meas_url="$record_dir/measurements.json"
else
  meas_kind="none"; meas_url=""
  echo "NOTE: no measurements.json beside the record and no MEASUREMENTS_RELEASE_URL — the site builds with no measurement pages"
fi

if [ -s "$DATA/measurements.json" ]; then
  python3 - "$DATA/measurements.json" "$meas_kind" "$meas_url" <<'PYM'
import json, sys
path, kind, url = sys.argv[1:4]
d = json.load(open(path))
c = d.get("counts", {})
print(f"measurements {kind}: schema {d.get('schema_version')} · release {d['release']['version']} · "
      f"{c.get('measurements')} measurements · {c.get('series')} series · {c.get('datasets')} datasets · "
      f"{c.get('obs_env_rows')} values at the release grain")
print(f"       {url}")
PYM

  # which of THOSE datasets' ERDDAP tables carry a `measurement_type` column. A measurement page
  # links one tabledap row per series, constrained to that series — but only where the server says
  # the column exists; otherwise the plain tabledap page, saying so. Probed once here (one small
  # GET per dataset) and cached, so Jekyll never touches the network.
  python3 - "$DATA/datasets.json" "$DATA/measurements.json" "$DATA/erddap_measurement_type.json" <<'PYX' || echo "NOTE: ERDDAP variables not probed — measurement pages will link the plain tabledap page" >&2
import json, sys, urllib.request
drec, mrec, out = sys.argv[1:4]
rec = json.load(open(drec))
keys = {d["dataset_key"] for d in json.load(open(mrec)).get("datasets", [])}
ids = []
for d in rec.get("datasets", []):
    if d.get("dataset_key") not in keys:
        continue
    for x in d.get("distributions") or []:
        # the dataset's OWN tabledap table, current, not the _sample / _attribute companions
        if (x.get("format") == "erddap" and x.get("status") != "superseded"
                and str(x.get("url", "")).endswith(".html") and x.get("id") == d["dataset_key"]):
            ids.append(x["id"])
has = {}
for i in sorted(set(ids)):
    try:
        with urllib.request.urlopen(f"https://erddap.calcofi.io/erddap/info/{i}/index.csv", timeout=20) as r:
            body = r.read().decode("utf-8", "replace")
        has[i] = any(line.startswith("variable,measurement_type,") for line in body.splitlines())
    except Exception:
        pass                      # unreachable is not a fact: the id simply gets no entry
json.dump(has, open(out, "w"), indent=1, sort_keys=True)
print(f"erddap measurement_type: {sum(has.values())} of {len(has)} probed datasets carry the column")
PYX
fi

# the species FACES: taxa_media.json — the silhouette, photo, drawing, plate, size and sentence per
# taxon (plan 2026-09-11 § D6).  It is NOT release content: the media come from eight external
# services on their own cadence, so scripts/fetch_species_media.py builds it into
# gs://calcofi-files-public/species-media/ (.github/workflows/species-media.yml) and the site reads
# it from there.  Silently absent: a release with no sidecar yet renders the species pages exactly
# as it does today, with no faces and no gap.
#
# THE SIDECAR IS NOT KEYED BY RELEASE, and neither are the thumbnails it points at.  This line read
# "$MEDIA_BASE/$version/taxa_media.json" until 2026-09-12, so promoting v2026.09.11 silently took
# every face, size ladder and sourced sentence off every species page: the media had only ever been
# built for v2026.09.10, and § D6's "silently absent" made the loss look deliberate.  The media
# describe taxa, which outlive releases; one copy serves every release.  $version is still read
# below only to fall back to the old per-release layout, and the sidecar's own `release` field says
# which catalog it was built against.
rm -f "$DATA/taxa_media.json"
MEDIA_BASE="${CALCOFI_MEDIA_BASE:-https://storage.googleapis.com/calcofi-files-public/species-media}"
media_url="$MEDIA_BASE/taxa_media.json"
get "$media_url" "$DATA/taxa_media.json" ||
  { media_url="$MEDIA_BASE/$version/taxa_media.json"       # the pre-2026-09-12 layout
    get "$media_url" "$DATA/taxa_media.json" &&
      echo "NOTE: fell back to the per-release species media at $media_url"; }
if [ -s "$DATA/taxa_media.json" ]; then
  python3 - "$DATA/taxa_media.json" "$media_url" <<'PYF'
import json, sys
path, url = sys.argv[1:3]
d = json.load(open(path))
c = d.get("coverage", {})
print(f"species media: schema {d.get('schema_version')} · release {d.get('release')} · "
      f"fetched {d.get('fetched')} · {c.get('taxa')} taxa · {c.get('silhouette')} silhouettes · "
      f"{c.get('photo')} photos · {c.get('drawing')} drawings · {c.get('plate')} plates · "
      f"{c.get('size')} sizes · {c.get('text')} sentences")
print(f"       {url}")
PYF
else
  rm -f "$DATA/taxa_media.json"
  echo "NOTE: no taxa_media.json under $MEDIA_BASE — the species pages draw no faces"
fi

# the measurement FACES: measurements_media.json — per measurement key the NERC key ring (P01 →
# S27/S25/S06/A05/P06/P07/P02), the ChEBI structures drawn by RDKit in the page's own ink, the
# Wikipedia leads and NOAA CPC's ONI table (plan 2026-09-11 § D8).  It is NOT release content: the
# vocabularies and the leads change on their own cadence, so scripts/fetch_measurement_faces.py
# builds it into gs://calcofi-files-public/measurement-media/
# (.github/workflows/measurement-media.yml) and the site reads it from there.  Silently absent: a
# release with no sidecar yet renders the measurement pages exactly as it does today, with no faces
# and no gap.
#
# LIKE THE SPECIES SIDECAR, IT IS NOT KEYED BY RELEASE, and neither are the structures it points
# at.  A molecule, a NERC concept and an EOV outlive a release exactly as a taxon does; one copy
# serves every release, and the sidecar's own `release` field says which catalog it was built
# against.  There is no per-release fallback here because this layout never had one.
rm -f "$DATA/measurements_media.json"
MEAS_MEDIA_BASE="${CALCOFI_MEASUREMENT_MEDIA_BASE:-https://storage.googleapis.com/calcofi-files-public/measurement-media}"
meas_media_url="$MEAS_MEDIA_BASE/measurements_media.json"
if get "$meas_media_url" "$DATA/measurements_media.json" && [ -s "$DATA/measurements_media.json" ]; then
  python3 - "$DATA/measurements_media.json" "$meas_media_url" <<'PYM2'
import json, sys
path, url = sys.argv[1:3]
d = json.load(open(path))
c = d.get("coverage", {})
print(f"measurement media: schema {d.get('schema_version')} · release {d.get('release')} · "
      f"fetched {d.get('fetched')} · {c.get('keys')} keys · {c.get('nerc')} NERC chains · "
      f"{c.get('keys_with_structure')} keys with a structure ({c.get('structures')} drawings) · "
      f"{c.get('leads')} leads · {c.get('standsin')} stand-ins")
print(f"       {url}")
PYM2
else
  rm -f "$DATA/measurements_media.json"
  echo "NOTE: no measurements_media.json under $MEAS_MEDIA_BASE — the measurement pages draw no faces"
fi

# the per-dataset zips (csv · xlsx · parquet) and what is in each: the Download button's source until
# the record itself carries them as `bundle` distributions (_plugins/downloads.rb reads the record
# first). NOT keyed by release in the path: one manifest at {calcofi-db}/publish/zip/, whose own
# `release` field says which release its zips hold. Optional and silently absent — before the first
# upload the site renders exactly as it did, with no Download button anywhere. ZIP_MANIFEST_URL points
# the build at another copy: a URL, a file:// URL or a plain local path (a manifest on this disk,
# e.g. ~/_big/calcofi/publish/zip/manifest.json, before the zips are uploaded).
rm -f "$DATA/zip_manifest.json"
ZIP_MANIFEST="${ZIP_MANIFEST_URL:-https://storage.googleapis.com/calcofi-db/publish/zip/manifest.json}"
case "$ZIP_MANIFEST" in
  http://*|https://*) get "$ZIP_MANIFEST" "$DATA/zip_manifest.json" 2>/dev/null || true ;;
  file://*)           cp "${ZIP_MANIFEST#file://}" "$DATA/zip_manifest.json" 2>/dev/null || true ;;
  *)                  cp "$ZIP_MANIFEST" "$DATA/zip_manifest.json" 2>/dev/null || true ;;
esac
if [ -s "$DATA/zip_manifest.json" ] && python3 - "$DATA/zip_manifest.json" "$ZIP_MANIFEST" "$version" <<'PYZ'
import json, sys
path, url, promoted = sys.argv[1:4]
d = json.load(open(path))
import re
m = re.match(r"\d+", str(d.get("schema_version", "")))
if not m or int(m.group()) < 1:      # a HIGHER schema is read: its fields are additive, the rest ignored
    print(f"NOTE: zip manifest schema {d.get('schema_version')!r}, expected 1.x or later — no Download buttons")
    sys.exit(1)
ds = d.get("datasets") or []
n = sum(1 for x in ds for b in x.get("bundles") or [] if b.get("written"))
print(f"zip manifest: schema {d.get('schema_version')} · release {d.get('release')} · "
      f"{len(ds)} datasets · {n} zips")
print(f"       {url}")
if d.get("release") and d.get("release") != promoted:
    print(f"NOTE: the zips are release {d.get('release')}, the promoted release is {promoted} — "
          f"the dialog names the zips' own release")
PYZ
then :; else
  rm -f "$DATA/zip_manifest.json"
  echo "NOTE: no zip manifest at $ZIP_MANIFEST — the dataset pages draw no Download button"
fi

# versions.json is release-history, kept at the prefix root, never inside a version folder
get "$RELEASE_BASE/versions.json" "$DATA/versions.json" ||
  echo "WARN: no versions.json at $RELEASE_BASE — the release strip will show this release only" >&2

# each promoted version's RELEASE_NOTES.md first `##` heading, for the ship's log's release entries
# (plan 2026-09-07 § D-5) — optional, one small GET per version, a version with no notes gets none
python3 - "$DATA/versions.json" "$RELEASE_BASE" "$DATA/release_headings.json" <<'PY2' || echo "NOTE: release headings not fetched — the log names releases by version alone" >&2
import json, re, sys, urllib.request
vpath, base, out = sys.argv[1:4]
try:
    versions = [v["version"] for v in json.load(open(vpath)).get("versions", []) if v.get("version")]
except Exception:
    versions = []
heads = {}
for v in versions[:40]:
    try:
        with urllib.request.urlopen(f"{base}/{v}/RELEASE_NOTES.md", timeout=10) as r:
            for line in r.read().decode("utf-8", "replace").splitlines():
                if line.startswith("## "):
                    heads[v] = re.sub(r"[`*]", "", line[3:]).strip(); break
    except Exception:
        pass
json.dump(heads, open(out, "w"), indent=1, ensure_ascii=False)
print(f"release headings: {len(heads)} of {len(versions)} versions")
PY2

# which version headings the RENDERED changelog actually carries. workflows'
# scripts/render_md_on_storage.R stamps id="v2026.09.06" — the version string itself — on a version
# heading, but a release collapsed into a range section ("# v2026.08.04 – v2026.08.06") has an id
# only for the versions the heading names. _plugins/news.rb anchors a release entry only where the
# id is in this list and links the unanchored page otherwise, so the set is READ here rather than
# assumed. Optional: on a failure the list is empty and every release entry links the page's top.
python3 - "$RELEASES_HTML" "$DATA/release_anchors.json" <<'PY3'
import json, re, sys, urllib.request
url, out = sys.argv[1:3]
ids = []
try:
    with urllib.request.urlopen(url, timeout=20) as r:
        html = r.read().decode("utf-8", "replace")
    # the dotted form only: id="v2026.09.06", never the slug id="v2026-09-06-2026-09-06"
    ids = sorted({m for m in re.findall(r'id="(v\d[\d.]*)"', html)}, reverse=True)
except Exception as e:
    print(f"NOTE: could not read {url} ({e}) — release entries will link the changelog unanchored")
json.dump(ids, open(out, "w"), indent=1)
print(f"changelog anchors: {len(ids)} version headings on RELEASES.html")
PY3

# every per-cast measurement_type each dataset ships (sample_measurement), MEASURED from the release's
# own parquet through the release catalog fetched above (CalCOFI.github.io#26). The record's
# coverage.variables[] is the `obs` grain only, so without this a dataset page lists a dataset's
# profile variables and none of its per-cast ones (calcofi_ctd-derived showed 2 of its 9). Optional,
# like every sidecar: no `duckdb` module, no catalog or an unreachable object leaves the file absent and
# the pages draw the profile group alone. Locally the git-ignored .venv-media (`pip install duckdb`).
PYBIN="python3"; [ -x "$ROOT/.venv-media/bin/python" ] && PYBIN="$ROOT/.venv-media/bin/python"
rm -f "$DATA/dataset_measurements.json"
"$PYBIN" "$ROOT/scripts/fetch_dataset_measurements.py" --data "$DATA" ||
  echo "NOTE: per-cast measurements not measured — the dataset pages list the profile variables only" >&2

# the record lists the zips and netCDF files of the release BEFORE it (they are built after it is
# written): point those rows at this release's own files, so every page, data.json and JSON-LD agree
python3 "$ROOT/scripts/current_files.py" "$DATA/datasets.json" "$DATA/zip_manifest.json" ||
  echo "NOTE: could not refresh the zip and netCDF links — they may name the release before" >&2

python3 - "$DATA/datasets.json" "$source_kind" "$record_url" <<'PY'
import json, sys
path, kind, url = sys.argv[1], sys.argv[2], sys.argv[3]
d = json.load(open(path))
c = d.get("counts", {})
print(f"record {kind}: schema {d.get('schema_version')} · release {d['release']['version']} · "
      f"{c.get('datasets')} datasets · {c.get('holdings')} holdings · {c.get('reference')} reference rows")
print(f"       {url}")
PY
