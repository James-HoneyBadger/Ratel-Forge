"""Unit tests for inventory collection."""

from __future__ import annotations

import tempfile
import unittest
from pathlib import Path

from ratelforge.inventory import collect, detect_family, parse_os_release

DEBIAN_RELEASE = """\
PRETTY_NAME="Debian GNU/Linux 12 (bookworm)"
NAME="Debian GNU/Linux"
VERSION_ID="12"
ID=debian
"""


class OsReleaseTests(unittest.TestCase):
    def test_parses_quotes_and_comments(self) -> None:
        values = parse_os_release("# comment\nID=debian\nID_LIKE=\"debian ubuntu\"\nVERSION_ID='12'\n")
        self.assertEqual(values["ID"], "debian")
        self.assertEqual(values["ID_LIKE"], "debian ubuntu")
        self.assertEqual(values["VERSION_ID"], "12")
        self.assertNotIn("comment", values)

    def test_ignores_lines_that_are_not_assignments(self) -> None:
        values = parse_os_release("HELLO\n=bad\nGOOD=yes\n")
        self.assertEqual(values, {"GOOD": "yes"})

    def test_detects_by_id_and_id_like(self) -> None:
        self.assertEqual(detect_family({"ID": "ubuntu"}), "debian")
        self.assertEqual(detect_family({"ID": "nixos", "ID_LIKE": "arch"}), "arch")
        self.assertEqual(detect_family({"ID": "opensuse-tumbleweed"}), "opensuse")

    def test_falls_back_to_package_manager(self) -> None:
        family = detect_family(
            {},
            which=lambda command: "/usr/bin/dnf" if command == "dnf" else None,
            path_exists=lambda path: False,
        )
        self.assertEqual(family, "fedora")


class CollectTests(unittest.TestCase):
    def test_collects_synthetic_debian_inventory(self) -> None:
        def runner(argv):
            if argv[0] == "dpkg-query":
                return 0, "git\t1:2.39.2\ncurl\t7.88.1\n"
            return 1, ""

        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "os-release"
            path.write_text(DEBIAN_RELEASE)
            inventory = collect(
                path,
                runner=runner,
                architecture="x86_64",
                which=lambda command: "/usr/bin/apt-get" if command == "apt-get" else None,
                path_exists=lambda path: False,
            )

        self.assertEqual(inventory.family, "debian")
        self.assertEqual(inventory.version, "12")
        self.assertEqual(inventory.architecture, "x86_64")
        self.assertEqual(inventory.package_manager, "apt-get")
        self.assertTrue(inventory.is_installed("git"))
        self.assertFalse(inventory.is_installed("nodejs"))

    def test_missing_os_release_is_not_fatal(self) -> None:
        inventory = collect(
            "/nonexistent/os-release",
            runner=lambda argv: (1, ""),
            which=lambda command: None,
            path_exists=lambda path: False,
        )
        self.assertIsNone(inventory.family)
        self.assertEqual(inventory.installed, {})


if __name__ == "__main__":
    unittest.main()
