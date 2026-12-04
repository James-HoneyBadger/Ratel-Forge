"""Unit tests for inventory collection."""

from __future__ import annotations

import tempfile
import unittest
from pathlib import Path

from ratelforge.inventory import (
    collect,
    detect_family,
    parse_os_release,
    read_installed,
)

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
                return 0, "git\t1:2.39.2\tii \ncurl\t7.88.1\tii \n"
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

    def test_missing_synthetic_os_release_does_not_report_the_host(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            inventory = collect(
                Path(tmp) / "absent",
                runner=lambda argv: (1, ""),
                architecture="x86_64",
                which=lambda command: "/usr/bin/apt-get" if command == "apt-get" else None,
                path_exists=lambda path: path == "/etc/debian_version",
            )

        self.assertIsNone(inventory.family)
        self.assertIsNone(inventory.package_manager)

    def test_debian_inventory_ignores_residual_entries_and_strips_arch(self) -> None:
        def runner(argv):
            return 0, (
                "git\t1:2.39.2\tii \n"
                "libc6:amd64\t2.36-9\tii \n"
                "removed-package\t1.0\trc \n"
                "half-installed\t2.0\tiU \n"
            )

        packages, ok, reason = read_installed("debian", runner)
        self.assertTrue(ok)
        self.assertEqual(reason, "")
        self.assertTrue(packages["git"].startswith("1:"))
        # Architecture-qualified names are also visible under their bare name.
        self.assertEqual(packages["libc6"], "2.36-9")
        self.assertEqual(packages["libc6:amd64"], "2.36-9")
        self.assertNotIn("removed-package", packages)
        self.assertNotIn("half-installed", packages)

    def test_failed_debian_query_is_reported_not_silently_empty(self) -> None:
        packages, ok, reason = read_installed("debian", lambda argv: (1, ""))
        self.assertEqual(packages, {})
        self.assertFalse(ok)
        self.assertIn("dpkg-query", reason)

    def test_void_package_and_version_are_one_field(self) -> None:
        def runner(argv):
            self.assertEqual(argv[0], "xbps-query")
            return 0, (
                "ii bash-5.2.015_1 The GNU Bourne Again Shell\n"
                "ii python3-3.12.1_1 Python interpreter\n"
                "un python-2.7_1 removed\n"
            )

        packages, ok, _ = read_installed("void", runner)
        self.assertTrue(ok)
        self.assertEqual(packages["bash"], "5.2.015_1")
        self.assertEqual(packages["python3"], "3.12.1_1")
        self.assertNotIn("un", packages)

    def test_unimplemented_family_inventory_is_explicit(self) -> None:
        packages, ok, reason = read_installed("gentoo", lambda argv: (0, ""))
        self.assertEqual(packages, {})
        self.assertFalse(ok)
        self.assertIn("gentoo", reason)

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
