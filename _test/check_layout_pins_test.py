#!/usr/bin/env python3
"""_test/check_layout_pins_test.py — which answers to a linked page fail scripts/check_layout.py, and
which only warn: a busy or slow web.archive.org warns, a missing page always fails (2026-12-23)."""
import importlib.util, os, sys, unittest, urllib.error
from unittest import mock

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location(
    "check_layout", os.path.join(os.path.dirname(__file__), "..", "scripts", "check_layout.py"))
cl = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cl)

ARCHIVED, OTHER = "https://web.archive.org/web/2026/https://calcofi.org/x/", "https://calcofi.org/x/"


class Answer:
    def __init__(self, status): self.status = status
    def __enter__(self): return self
    def __exit__(self, *a): return False


class Pins(unittest.TestCase):
    def ask(self, url, *answers):
        """(url_ok's verdict, how many requests it took) when the host gives `answers` in turn"""
        cl._PROBED.clear()
        said = [Answer(a) if a in (200, 206) else a if isinstance(a, Exception)
                else urllib.error.HTTPError(url, a, "", {}, None) for a in answers]
        with mock.patch("urllib.request.urlopen", side_effect=said) as m:
            return cl.url_ok(url, wait=0), m.call_count

    def test_an_answer_passes(self):
        self.assertEqual(self.ask(ARCHIVED, 200), (True, 1))
        self.assertEqual(self.ask(OTHER, 206), (True, 1))

    def test_a_busy_or_slow_archive_only_warns(self):
        for a in (429, 502, 503, 504, TimeoutError("timed out")):
            self.assertEqual(self.ask(ARCHIVED, a, a), (None, 2), a)

    def test_an_archive_that_recovers_passes(self):
        self.assertEqual(self.ask(ARCHIVED, 503, 200), (True, 2))

    def test_a_page_the_archive_does_not_have_fails(self):
        self.assertEqual(self.ask(ARCHIVED, 404), (False, 1))
        self.assertEqual(self.ask(ARCHIVED, 503, 404), (False, 2))

    def test_other_hosts_are_judged_as_before(self):
        self.assertEqual(self.ask(OTHER, 404), (False, 1))
        self.assertEqual(self.ask(OTHER, 503), (False, 1))
        self.assertEqual(self.ask(OTHER, TimeoutError("timed out")), (None, 1))


if __name__ == "__main__":
    unittest.main()
