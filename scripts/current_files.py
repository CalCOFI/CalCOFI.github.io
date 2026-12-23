#!/usr/bin/env python3
"""current_files.py — the record's zip and netCDF rows, pointed at the files of its own release.

A release's datasets.json is written before its zips and netCDF files are built (the publishers run
after promotion), so its `distributions[]` can only list the files of the release before: on
2026-12-23 every netCDF link on the site, and every zip in data.json, still gave v2026.12.19 under
v2026.12.22. scripts/fetch_release.sh runs this on `_data/datasets.json` once the zip manifest is
fetched, so the pages, data.json and the pages' JSON-LD all read the same corrected record.

A row changes only when its publisher says the file is for THIS release:
  zips     the zip manifest entry whose `checked_version` (else `version`) is the record's release
  netCDF   {NETCDF_BASE}/{id}/{release}/manifest.json, whose `canonical_url` is the file
Anything else (a publisher not run yet, an unreachable manifest) leaves the record's rows as they
are, and says so. URLs are used as given, never built.

  python3 scripts/current_files.py _data/datasets.json [_data/zip_manifest.json]
"""
import json
import os
import sys
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor

NETCDF_BASE = os.environ.get("NETCDF_BASE", "https://storage.googleapis.com/calcofi-files-public/netcdf")
ZIP_TITLES = {"csv": "CSV tables (zip)", "xlsx": "Excel workbook (zip)", "parquet": "Parquet tables (zip)"}
ZIP_FIELDS = ("bytes", "sha256", "excel_openable", "rows")


def is_zip(x):
    return x.get("kind") == "bundle" and x.get("format") in ZIP_TITLES


def is_netcdf(x):
    return x.get("kind") == "download" and x.get("format") == "netcdf"


def zip_rows(entry, old, release):
    """the bundle rows for a manifest entry, or None when it is not this release's"""
    if not entry or (entry.get("checked_version") or entry.get("version")) != release:
        return None
    was = {x["format"]: x for x in old}
    rows = []
    for b in entry.get("bundles") or []:
        f, url = b.get("format"), b.get("url")
        if f not in ZIP_TITLES or not b.get("written") or not url:
            continue
        row = {"kind": "bundle", "format": f, "title": ZIP_TITLES[f], "media_type": "application/zip",
               "status": "current", **was.get(f, {})}
        for k in ZIP_FIELDS:                      # never the old file's size or checksum on the new one
            row.pop(k, None)
            if b.get(k) is not None:
                row[k] = b[k]
        row.update(url=url, id=url.rsplit("/", 1)[-1].removesuffix(".zip"), release=release)
        rows.append(row)
    return rows or None


def netcdf_row(man, old, file_id, release):
    """the netCDF row for a per-release manifest, or None when it is not this release's"""
    if not man or man.get("version") != release or not man.get("canonical_url"):
        return None
    row = {"kind": "download", "format": "netcdf", "id": file_id, "title": "CF netCDF",
           "status": "current", **(old or {})}
    for k in ("bytes", "sha256", "cf_scope", "generated_utc"):
        row.pop(k, None)
        if man.get(k) is not None:
            row[k] = man[k]
    row.update(url=man["canonical_url"], release=release)
    return row


def swap(dist, match, new):
    """`new` rows in the place of the rows `match` selects (at the end when there were none)"""
    at = next((i for i, x in enumerate(dist) if match(x)), len(dist))
    return dist[:at] + new + [x for x in dist[at:] if not match(x)]


def refresh(record, zips, netcdf):
    """record with current rows; `zips` {key: manifest entry}, `netcdf` {file id: manifest}. Returns
    (record, [what still names another release])"""
    release, stale = record["release"]["version"], []
    for d in record.get("datasets") or []:
        key, dist = d["dataset_key"], d.get("distributions") or []
        rows = zip_rows(zips.get(key), [x for x in dist if is_zip(x)], release)
        if rows:
            dist = swap(dist, is_zip, rows)
        old = {x.get("id"): x for x in dist if is_netcdf(x)}
        new = []
        for i in old or [key]:
            row = netcdf_row(netcdf.get(i), old.get(i), i, release) or old.get(i)
            if row:
                new.append(row)
        if new:
            dist = swap(dist, is_netcdf, new)
        d["distributions"] = dist
        stale += [f"{x.get('id')} ({x['format']}, {x['release']})" for x in dist
                  if (is_zip(x) or is_netcdf(x)) and x.get("release") not in (None, release)]
    return record, stale


def fetch(file_id, release):
    try:
        with urllib.request.urlopen(f"{NETCDF_BASE}/{file_id}/{release}/manifest.json", timeout=20) as r:
            return json.load(r)
    except (urllib.error.URLError, ValueError, TimeoutError):
        return None


def main(path, zip_path=None):
    record = json.load(open(path))
    release = record["release"]["version"]
    zips = {}
    if zip_path and os.path.exists(zip_path):
        zips = {d["dataset_key"]: d for d in json.load(open(zip_path)).get("datasets") or []}
    ids = sorted({x.get("id") for d in record["datasets"] for x in d.get("distributions") or [] if is_netcdf(x)}
                 | {d["dataset_key"] for d in record["datasets"]})
    with ThreadPoolExecutor(8) as pool:
        netcdf = {i: m for i, m in zip(ids, pool.map(lambda i: fetch(i, release), ids)) if m}
    record, stale = refresh(record, zips, netcdf)
    with open(path, "w") as f:
        json.dump(record, f, ensure_ascii=False)
    rows = [x for d in record["datasets"] for x in d["distributions"]]
    print(f"current files: {sum(map(is_zip, rows))} zips, {sum(map(is_netcdf, rows))} netCDF for {release}")
    if stale:
        print(f"NOTE: {len(stale)} still from another release: {', '.join(stale[:8])}")


if __name__ == "__main__":
    main(*sys.argv[1:3])
