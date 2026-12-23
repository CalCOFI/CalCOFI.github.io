"""scripts/current_files.py: the record's zip and netCDF rows follow the release (2026-12-23)."""
import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "scripts"))
from current_files import refresh  # noqa: E402

OLD, NEW = "v2026.12.19", "v2026.12.22"


def record(dist):
    return {"release": {"version": NEW}, "datasets": [{"dataset_key": "a_b", "distributions": dist}]}


def old_zip(f):
    return {"kind": "bundle", "format": f, "url": f"https://x/old/a_{OLD}_{f}.zip", "id": f"a_{OLD}_{f}", "title": "T",
            "bytes": 1, "sha256": "old", "release": OLD, "status": "current"}


def old_nc(i="a_b"):
    return {"kind": "download", "format": "netcdf", "url": f"https://x/old/{i}.nc", "id": i, "title": "CF netCDF",
            "bytes": 1, "sha256": "old", "release": OLD}


def entry(checked=NEW, formats=("csv", "parquet"), **kw):
    return {"a_b": {"checked_version": checked, "bundles": [
        {"format": f, "written": True, "url": f"https://x/new/a_{NEW}_{f}.zip", "bytes": 2, **kw} for f in formats]}}


def nc(i="a_b", version=NEW):
    return {i: {"version": version, "canonical_url": f"https://x/new/{i}.nc", "bytes": 2, "sha256": "new"}}


ERDDAP = {"kind": "service", "format": "erddap", "url": "https://e"}
PARQUET = {"kind": "download", "format": "parquet", "url": "https://t/obs.parquet"}


class CurrentFiles(unittest.TestCase):
    def go(self, dist, zips=None, netcdf=None):
        r, stale = refresh(record(dist), zips or {}, netcdf or {})
        return r["datasets"][0]["distributions"], stale

    def test_rows_point_at_this_release_in_place(self):
        d, stale = self.go([ERDDAP, old_zip("csv"), old_zip("parquet"), old_nc(), PARQUET], entry(), nc())
        self.assertEqual([x["url"] for x in d], ["https://e", f"https://x/new/a_{NEW}_csv.zip",
                         f"https://x/new/a_{NEW}_parquet.zip", "https://x/new/a_b.nc", "https://t/obs.parquet"])
        self.assertEqual((d[1]["id"], d[1]["release"], d[1]["title"]), (f"a_{NEW}_csv", NEW, "T"))
        self.assertEqual(stale, [])

    def test_an_old_checksum_never_describes_the_new_file(self):
        d, _ = self.go([old_zip("csv")], entry(formats=("csv",)))
        self.assertNotIn("sha256", d[0])
        self.assertEqual(d[0]["bytes"], 2)

    def test_a_format_no_longer_written_is_dropped(self):
        d, _ = self.go([old_zip("csv"), old_zip("xlsx")], entry(formats=("csv",)))
        self.assertEqual([x["format"] for x in d], ["csv"])

    def test_a_new_dataset_gains_its_files(self):
        d, _ = self.go([ERDDAP], entry(), nc())
        self.assertEqual([x["format"] for x in d], ["erddap", "csv", "parquet", "netcdf"])

    def test_two_netcdf_files_keep_their_own(self):
        d, _ = self.go([old_nc("a_b"), old_nc("a_b_full")], None, {**nc("a_b"), **nc("a_b_full")})
        self.assertEqual([x["url"] for x in d], ["https://x/new/a_b.nc", "https://x/new/a_b_full.nc"])

    def test_files_of_another_release_leave_the_record_and_are_named(self):
        before = [old_zip("csv"), old_nc()]
        d, stale = self.go(before, entry(checked=OLD), nc(version=OLD))
        self.assertEqual(d, before)
        self.assertEqual(len(stale), 2)

    def test_no_manifest_changes_nothing(self):
        self.assertEqual(self.go([ERDDAP, PARQUET])[0], [ERDDAP, PARQUET])


if __name__ == "__main__":
    unittest.main()
