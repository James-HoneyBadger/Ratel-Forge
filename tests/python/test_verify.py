"""Unit tests for read-only profile verification."""

from __future__ import annotations

import unittest

from ratelforge.models import Capability, PackageRef, Profile
from ratelforge.verify import (
    STATUS_MISSING,
    STATUS_SATISFIED,
    STATUS_UNVERIFIABLE,
    all_satisfied,
    verify_profiles,
)
from tests.python.support import inventory

CATALOG = {
    "core.shell": Capability(
        id="core.shell",
        title="Shell",
        packages={"debian": (PackageRef("git"), PackageRef("curl"))},
    ),
    "debian.only": Capability(
        id="debian.only",
        title="Debian only",
        packages={"debian": (PackageRef("jq"),)},
    ),
}

PROFILES = [
    Profile(
        id="test",
        title="Test",
        description="",
        capabilities=("core.shell",),
    )
]


class VerificationTests(unittest.TestCase):
    def test_present_packages_are_satisfied(self) -> None:
        results = verify_profiles(
            inventory(installed=("git", "curl")), PROFILES, CATALOG
        )
        self.assertEqual(len(results), 1)
        self.assertEqual(results[0].status, STATUS_SATISFIED)
        self.assertEqual(results[0].missing, ())
        self.assertTrue(all_satisfied(results))

    def test_absent_packages_are_missing_not_inferred(self) -> None:
        results = verify_profiles(inventory(installed=("git",)), PROFILES, CATALOG)
        self.assertEqual(results[0].status, STATUS_MISSING)
        self.assertEqual(results[0].missing, ("curl",))
        self.assertFalse(all_satisfied(results))

    def test_unreadable_inventory_is_unverifiable_not_missing(self) -> None:
        broken = inventory(installed=())
        broken = type(broken)(
            distro_id=broken.distro_id,
            distro_like=broken.distro_like,
            family=broken.family,
            version=broken.version,
            architecture=broken.architecture,
            package_manager=broken.package_manager,
            installed={},
            os_release=broken.os_release,
            inventory_ok=False,
            inventory_reason="dpkg-query exited 1",
        )
        results = verify_profiles(broken, PROFILES, CATALOG)
        self.assertEqual(results[0].status, STATUS_UNVERIFIABLE)
        self.assertIn("inventory unavailable", results[0].reason)
        self.assertFalse(all_satisfied(results))

    def test_family_without_mapping_is_unverifiable(self) -> None:
        profiles = [
            Profile(
                id="fedora-test",
                title="Fedora test",
                description="",
                capabilities=("debian.only",),
            )
        ]
        results = verify_profiles(
            inventory(family="fedora", installed=("jq",)), profiles, CATALOG
        )
        self.assertEqual(results[0].status, STATUS_UNVERIFIABLE)
        self.assertIn("fedora", results[0].reason)

    def test_foreign_package_is_unverifiable_from_native_inventory(self) -> None:
        catalog = {"a": Capability("a", "A", {"debian": (PackageRef("git", "snap"),)})}
        profiles = [Profile("p", "P", "", ("a",))]
        result, = verify_profiles(inventory(installed=("git",)), profiles, catalog)
        self.assertEqual(result.status, STATUS_UNVERIFIABLE)
        self.assertEqual(result.present, ())
        self.assertIn("snap", result.reason)

    def test_shared_package_satisfies_both_capabilities(self) -> None:
        catalog = {
            "a": Capability(
                id="a", title="A", packages={"debian": (PackageRef("git"),)}
            ),
            "b": Capability(
                id="b", title="B", packages={"debian": (PackageRef("git"),)}
            ),
        }
        profiles = [
            Profile(
                id="both",
                title="Both",
                description="",
                capabilities=("a", "b"),
            )
        ]
        results = verify_profiles(inventory(installed=("git",)), profiles, catalog)
        self.assertTrue(all(result.status == STATUS_SATISFIED for result in results))
        self.assertTrue(all_satisfied(results))


if __name__ == "__main__":
    unittest.main()
