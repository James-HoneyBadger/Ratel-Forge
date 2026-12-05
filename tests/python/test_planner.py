"""Unit tests for plan generation."""

from __future__ import annotations

import unittest

from ratelforge.adapters import get_adapter
from ratelforge.catalog import load_catalog
from ratelforge.models import (
    ACTION_INSTALL,
    ACTION_PLANNED,
    ACTION_SATISFIED,
    ACTION_SYNC,
    ACTION_UNAVAILABLE,
    Capability,
    PackageRef,
    Profile,
)
from ratelforge.planner import PlanOptions, build_plan
from ratelforge.profiles import load_profiles, resolve_profiles
from tests.python.support import debian_adapter, inventory


def profile(name):
    catalog = load_catalog()
    profiles = load_profiles()
    return resolve_profiles(profiles, [name], catalog), catalog


class PlannerTests(unittest.TestCase):
    def test_installs_missing_packages_with_adapter_commands(self) -> None:
        profiles, catalog = profile("core")
        plan = build_plan(inventory(), profiles, catalog, adapter=debian_adapter())

        installs = [action for action in plan.actions if action.kind == ACTION_INSTALL]
        self.assertTrue(installs)
        shell = next(action for action in installs if action.capability == "core.shell")
        self.assertIn("git", shell.packages)
        self.assertEqual(shell.commands[0][:4], ("apt-get", "install", "-y", "--no-install-recommends"))
        self.assertTrue(shell.requires_root)

    def test_already_installed_capability_is_satisfied(self) -> None:
        profiles, catalog = profile("core")
        installed = ("git", "curl", "wget", "tmux", "jq")
        plan = build_plan(inventory(installed=installed), profiles, catalog, adapter=debian_adapter())

        shell = next(action for action in plan.actions if action.capability == "core.shell")
        self.assertEqual(shell.kind, ACTION_SATISFIED)
        self.assertEqual(shell.commands, ())

    def test_unsupported_family_is_unavailable_not_installed(self) -> None:
        profiles, catalog = profile("core")
        plan = build_plan(inventory(family=None), profiles, catalog)
        self.assertTrue(plan.actions)
        self.assertTrue(all(action.kind == ACTION_UNAVAILABLE for action in plan.actions))
        self.assertTrue(all(action.commands == () for action in plan.actions))

    def test_family_without_mapping_is_unavailable(self) -> None:
        profiles, catalog = profile("containers")
        plan = build_plan(inventory(family="fedora"), profiles, catalog, adapter=get_adapter("fedora"))
        docker = next(action for action in plan.actions if action.capability == "containers.docker")
        self.assertEqual(docker.kind, ACTION_UNAVAILABLE)
        self.assertIn("fedora", docker.reason)

    def test_unavailable_packages_are_filtered_with_an_advisory(self) -> None:
        profiles, catalog = profile("python")
        adapter = debian_adapter({"python3", "python3-venv"})
        plan = build_plan(inventory(), profiles, catalog, adapter=adapter)

        python = next(action for action in plan.actions if action.capability == "python.dev")
        self.assertEqual(python.kind, ACTION_UNAVAILABLE)
        self.assertNotIn("python3-pip", python.packages)
        self.assertTrue(any("not available" in advisory for advisory in plan.advisories))

    def test_installed_package_removed_from_repo_remains_satisfied(self):
        profiles, catalog = profile("core")
        plan = build_plan(inventory(installed=("git", "curl", "wget", "tmux", "jq")),
                          profiles, catalog, adapter=debian_adapter({"ripgrep"}))
        shell = next(a for a in plan.actions if a.capability == "core.shell")
        self.assertEqual(shell.kind, ACTION_SATISFIED)

    def test_unsupported_source_cannot_be_silently_dropped(self):
        catalog = {"a": Capability("a", "A", {"debian": (
            PackageRef("git"), PackageRef("other", source="aur"))})}
        plan = build_plan(inventory(), [Profile("p", "P", "", ("a",))],
                          catalog, adapter=debian_adapter())
        self.assertEqual(plan.actions[0].kind, ACTION_UNAVAILABLE)
        self.assertFalse(any(a.kind == ACTION_SYNC for a in plan.actions))

    def test_native_availability_probe_does_not_filter_snap(self):
        catalog = {"a": Capability("a", "A", {"debian": (
            PackageRef("git"), PackageRef("other", source="snap"))})}
        plan = build_plan(inventory(), [Profile("p", "P", "", ("a",))],
                          catalog, adapter=debian_adapter({"git"}))
        action = next(a for a in plan.actions if a.kind == ACTION_INSTALL)
        self.assertIn(("snap", "install", "other"), action.commands)

    def test_duplicate_ref_does_not_make_action_depend_on_itself(self):
        refs = (PackageRef("git"), PackageRef("git"))
        catalog = {"a": Capability("a", "A", {"debian": refs})}
        profiles = [Profile("p", "P", "", ("a",))]
        plan = build_plan(inventory(), profiles, catalog, adapter=debian_adapter())
        action = next(a for a in plan.actions if a.kind == ACTION_INSTALL)
        self.assertEqual(action.depends_on, ())
        self.assertEqual(action.packages, ("git",))

    def test_native_package_does_not_satisfy_same_name_from_snap(self):
        catalog = {"a": Capability("a", "A", {"debian": (PackageRef("git", "snap"),)})}
        profiles = [Profile("p", "P", "", ("a",))]
        plan = build_plan(inventory(installed=("git",)), profiles, catalog, adapter=debian_adapter())
        self.assertIn(("snap", "install", "git"), plan.actions[-1].commands)

    def test_live_apply_can_refresh_when_the_cache_misses(self):
        profiles, catalog = profile("core")
        plan = build_plan(inventory(), profiles, catalog,
                          adapter=debian_adapter({"unrelated"}),
                          options=PlanOptions(defer_native_availability=True))
        self.assertEqual(plan.actions[0].commands, (("apt-get", "update"),))
        self.assertTrue(all(a.kind == ACTION_INSTALL for a in plan.actions[1:]))
        self.assertTrue(any("after refresh" in a for a in plan.advisories))

    def test_unknown_availability_is_reported(self) -> None:
        profiles, catalog = profile("core")
        plan = build_plan(inventory(), profiles, catalog, adapter=debian_adapter())
        self.assertTrue(any("could not be verified" in advisory for advisory in plan.advisories))

    def test_packages_are_not_planned_twice_across_profiles(self) -> None:
        profiles, catalog = profile("full")
        plan = build_plan(inventory(), profiles, catalog, adapter=debian_adapter())
        planned: list[str] = []
        for action in plan.actions:
            planned.extend(action.packages)
        self.assertEqual(len(planned), len(set(planned)))

    def test_consequential_capability_requires_authorization(self) -> None:
        profiles, catalog = profile("containers")
        plan = build_plan(inventory(), profiles, catalog, adapter=debian_adapter())
        docker = next(action for action in plan.actions if action.capability == "containers.docker")
        self.assertTrue(docker.requires_authorization)
        self.assertTrue(any("--allow-authorization containers.docker" in line for line in plan.advisories))

        authorized = build_plan(
            inventory(),
            profiles,
            catalog,
            adapter=debian_adapter(),
            options=PlanOptions(allow_authorization=frozenset({"containers.docker"})),
        )
        self.assertFalse(any("requires separate authorization" in line for line in authorized.advisories))

    def test_overlapping_capability_is_not_claimed_satisfied(self) -> None:
        catalog = {
            "a": Capability(
                id="a",
                title="A",
                packages={"debian": (PackageRef("shared-tool"),)},
            ),
            "b": Capability(
                id="b",
                title="B",
                packages={"debian": (PackageRef("shared-tool"), PackageRef("extra-tool"))},
            ),
        }
        profiles = [
            Profile(
                id="overlap",
                title="Overlap",
                description="",
                capabilities=("a", "b"),
            )
        ]
        plan = build_plan(
            inventory(),
            profiles,
            catalog,
            adapter=debian_adapter({"shared-tool", "extra-tool"}),
        )
        first = next(action for action in plan.actions if action.capability == "a")
        second = next(action for action in plan.actions if action.capability == "b")
        self.assertEqual(first.kind, ACTION_INSTALL)
        self.assertEqual(second.kind, ACTION_INSTALL)
        self.assertEqual(second.packages, ("extra-tool",))

        only_first = build_plan(
            inventory(),
            [profiles[0].__class__(id="only", title="Only", description="", capabilities=("a", "b"))],
            {
                "a": catalog["a"],
                "b": Capability(
                    id="b",
                    title="B",
                    packages={"debian": (PackageRef("shared-tool"),)},
                ),
            },
            adapter=debian_adapter({"shared-tool"}),
        )
        covered = next(action for action in only_first.actions if action.capability == "b")
        self.assertEqual(covered.kind, ACTION_PLANNED)
        self.assertNotEqual(covered.kind, ACTION_SATISFIED)
        self.assertIn("earlier action", covered.reason)

    def test_unauthorized_capability_does_not_trigger_metadata_sync(self) -> None:
        catalog = {
            "docker": Capability(
                id="docker",
                title="Docker",
                packages={"debian": (PackageRef("docker.io"),)},
                requires_authorization=True,
            )
        }
        profiles = [
            Profile(
                id="only-docker",
                title="Only Docker",
                description="",
                capabilities=("docker",),
            )
        ]
        unauthorized = build_plan(inventory(), profiles, catalog, adapter=debian_adapter())
        self.assertFalse(any(action.kind == ACTION_SYNC for action in unauthorized.actions))

        authorized = build_plan(
            inventory(),
            profiles,
            catalog,
            adapter=debian_adapter(),
            options=PlanOptions(allow_authorization=frozenset({"docker"})),
        )
        self.assertTrue(any(action.kind == ACTION_SYNC for action in authorized.actions))

    def test_unreadable_inventory_is_never_treated_as_installed(self) -> None:
        profiles, catalog = profile("core")
        from ratelforge.models import Inventory

        broken = Inventory(
            distro_id="debian",
            distro_like=(),
            family="debian",
            version="12",
            architecture="x86_64",
            package_manager="apt-get",
            installed={},
            os_release="synthetic",
            inventory_ok=False,
            inventory_reason="dpkg-query exited 1",
        )
        plan = build_plan(broken, profiles, catalog, adapter=debian_adapter())
        self.assertTrue(any("inventory unavailable" in line for line in plan.advisories))
        self.assertFalse(
            any(action.kind == ACTION_SATISFIED for action in plan.actions)
        )

    def test_skipped_capability_produces_no_action(self) -> None:
        profiles, catalog = profile("core")
        plan = build_plan(
            inventory(),
            profiles,
            catalog,
            adapter=debian_adapter(),
            options=PlanOptions(skip_capabilities=frozenset({"core.search"})),
        )
        self.assertFalse(any(action.capability == "core.search" for action in plan.actions))
        self.assertTrue(any("skipped by request" in line for line in plan.advisories))

    def test_missing_metadata_yields_a_refresh_action(self) -> None:
        profiles, catalog = profile("core")
        plan = build_plan(inventory(), profiles, catalog, adapter=debian_adapter())

        self.assertEqual(plan.actions[0].kind, ACTION_SYNC)
        self.assertEqual(plan.actions[0].commands, (("apt-get", "update"),))
        self.assertTrue(plan.actions[0].requires_root)
        self.assertTrue(any("could not be verified" in line for line in plan.advisories))

    def test_no_refresh_action_when_nothing_needs_installing(self) -> None:
        profiles, catalog = profile("core")
        installed = ("git", "curl", "wget", "tmux", "jq", "ripgrep", "fd-find", "bat")
        plan = build_plan(
            inventory(installed=installed), profiles, catalog, adapter=debian_adapter()
        )
        self.assertFalse(any(action.kind == ACTION_SYNC for action in plan.actions))

    def test_plan_id_is_stable_and_content_addressed(self) -> None:
        profiles, catalog = profile("core")
        first = build_plan(
            inventory(), profiles, catalog, adapter=debian_adapter(), now="2026-01-01T00:00:00Z"
        )
        second = build_plan(
            inventory(), profiles, catalog, adapter=debian_adapter(), now="2030-01-01T00:00:00Z"
        )
        self.assertEqual(first.plan_id, second.plan_id)

        changed = build_plan(
            inventory(installed=("git",)), profiles, catalog, adapter=debian_adapter()
        )
        self.assertNotEqual(first.plan_id, changed.plan_id)


if __name__ == "__main__":
    unittest.main()
