"""Unit tests for the catalog and profile data."""

from __future__ import annotations

import json
import tempfile
import unittest
from pathlib import Path

from ratelforge.catalog import load_catalog
from ratelforge.errors import DataError, ProfileError
from ratelforge.models import SUPPORTED_FAMILIES
from ratelforge.profiles import load_profiles, resolve_profiles


class CatalogTests(unittest.TestCase):
    def test_bundled_catalog_is_valid(self) -> None:
        catalog = load_catalog()
        self.assertIn("core.shell", catalog)
        for capability in catalog.values():
            self.assertTrue(capability.packages)
            for family, refs in capability.packages.items():
                self.assertIn(family, SUPPORTED_FAMILIES)
                for ref in refs:
                    self.assertTrue(ref.name)

    def test_rejects_package_manager_options_as_names(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "catalog.json"
            for name in ("--config", "-y", "name with spaces", "x;echo", "dir/local.deb", "https://example.com/pkg.deb", "../pkg.deb"):
                with self.subTest(name=name):
                    path.write_text(json.dumps({"schema": 1, "capabilities": [
                        {"id": "x", "title": "X", "packages": {"debian": [name]}}
                    ]}))
                    with self.assertRaises(DataError):
                        load_catalog(path)

    def test_rejects_unknown_family(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "catalog.json"
            path.write_text(json.dumps({
                "schema": 1,
                "capabilities": [{
                    "id": "x.y",
                    "title": "X",
                    "packages": {"plan9": ["thing"]},
                }],
            }))
            with self.assertRaises(DataError):
                load_catalog(path)

    def test_rejects_duplicate_capability(self) -> None:
        entry = {"id": "x.y", "title": "X", "packages": {"debian": ["thing"]}}
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "catalog.json"
            path.write_text(json.dumps({"schema": 1, "capabilities": [entry, entry]}))
            with self.assertRaises(DataError):
                load_catalog(path)

    def test_rejects_duplicate_package_in_a_family(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "catalog.json"
            path.write_text(json.dumps({"schema": 1, "capabilities": [{
                "id": "tools", "title": "Tools",
                "packages": {"debian": ["git", {"name": "git", "source": "repo"}]},
            }]}))
            with self.assertRaisesRegex(DataError, "duplicate package repo:git"):
                load_catalog(path)

    def test_rejects_empty_package_list(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "catalog.json"
            path.write_text(json.dumps({
                "schema": 1,
                "capabilities": [{"id": "x.y", "title": "X", "packages": {"debian": []}}],
            }))
            with self.assertRaises(DataError):
                load_catalog(path)


class ProfileTests(unittest.TestCase):
    def setUp(self) -> None:
        self.catalog = load_catalog()
        self.profiles = load_profiles()

    def test_bundled_profiles_resolve(self) -> None:
        resolved = resolve_profiles(self.profiles, ["full"], self.catalog)
        ids = [profile.id for profile in resolved]
        self.assertEqual(ids[-1], "full")
        for dependency in ("core", "python", "web", "containers", "systems"):
            self.assertIn(dependency, ids)

    def test_unknown_profile_is_rejected(self) -> None:
        with self.assertRaises(ProfileError):
            resolve_profiles(self.profiles, ["nope"], self.catalog)

    def test_dependency_cycle_is_detected(self) -> None:
        from ratelforge.models import Profile

        profiles = {
            "a": Profile("a", "A", "", ("core.shell",), ("b",)),
            "b": Profile("b", "B", "", ("core.shell",), ("a",)),
        }
        with self.assertRaises(ProfileError):
            resolve_profiles(profiles, ["a"], self.catalog)

    def test_unknown_capability_is_rejected(self) -> None:
        from ratelforge.models import Profile

        profiles = {"a": Profile("a", "A", "", ("core.missing",), ())}
        with self.assertRaises(ProfileError):
            resolve_profiles(profiles, ["a"], self.catalog)


if __name__ == "__main__":
    unittest.main()
