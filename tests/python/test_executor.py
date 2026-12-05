"""Unit tests for controlled execution."""

from __future__ import annotations

import unittest
from unittest.mock import patch

from ratelforge.catalog import load_catalog
from ratelforge.executor import CommandResult, Executor
from ratelforge.models import (
    ACTION_BLOCKED,
    ACTION_UNAVAILABLE,
    ACTION_EXECUTED,
    ACTION_FAILED,
    ACTION_PLANNED,
    ACTION_SKIPPED,
)
from ratelforge.planner import PlanOptions, build_plan
from ratelforge.profiles import load_profiles, resolve_profiles
from tests.python.support import debian_adapter, inventory


def make_plan(profile_id="core", authorized=(), installed=()):
    catalog = load_catalog()
    profiles = resolve_profiles(load_profiles(), [profile_id], catalog)
    return build_plan(
        inventory(installed=installed),
        profiles,
        catalog,
        adapter=debian_adapter(),
        options=PlanOptions(allow_authorization=frozenset(authorized)),
    )


class RecordingRunner:
    def __init__(self, returncodes=None):
        self.calls = []
        self._returncodes = list(returncodes or [])

    def __call__(self, argv):
        self.calls.append(tuple(argv))
        code = self._returncodes.pop(0) if self._returncodes else 0
        return CommandResult(tuple(argv), code, "", "boom" if code else "")


class ExecutorTests(unittest.TestCase):
    def test_dry_run_never_invokes_the_runner(self) -> None:
        runner = RecordingRunner()
        report = Executor(runner=runner, dry_run=True, euid=1000).execute(make_plan())

        self.assertTrue(report.dry_run)
        self.assertEqual(runner.calls, [])
        self.assertTrue(report.records)
        self.assertTrue(all(record.kind == ACTION_PLANNED for record in report.records))

    @patch("ratelforge.executor.shutil.which", return_value="/mock/sudo")
    def test_consequential_action_is_blocked_without_authorization(self, _which) -> None:
        runner = RecordingRunner()
        report = Executor(runner=runner, dry_run=False, euid=1000).execute(make_plan("containers"))

        docker = next(record for record in report.records if record.capability == "containers.docker")
        self.assertEqual(docker.kind, ACTION_BLOCKED)
        self.assertIn("authorization", docker.detail)
        self.assertFalse(report.ok)
        self.assertFalse(any("docker" in " ".join(call) for call in runner.calls))

    @patch("ratelforge.executor.shutil.which", return_value="/mock/sudo")
    def test_authorized_action_runs_through_sudo(self, _which) -> None:
        runner = RecordingRunner()
        report = Executor(
            runner=runner,
            dry_run=False,
            euid=1000,
            allow_authorization=frozenset({"containers.docker"}),
        ).execute(make_plan("containers", authorized=("containers.docker",)))

        self.assertTrue(report.ok)
        self.assertTrue(any(record.kind == ACTION_EXECUTED for record in report.records))
        self.assertTrue(runner.calls)
        self.assertTrue(all(call[0] == "sudo" for call in runner.calls))

    def test_failure_stops_execution_and_is_reported(self) -> None:
        runner = RecordingRunner(returncodes=[1])
        report = Executor(runner=runner, dry_run=False, euid=0).execute(make_plan())

        self.assertFalse(report.ok)
        self.assertEqual(len(report.failures), 1)
        self.assertEqual(report.records[-1].returncode, 1)
        self.assertEqual(len(runner.calls), 1)

    def test_unavailable_actions_make_the_report_incomplete(self) -> None:
        catalog = load_catalog()
        profiles = resolve_profiles(load_profiles(), ["core"], catalog)
        plan = build_plan(inventory(family=None), profiles, catalog)
        report = Executor(dry_run=True, euid=0).execute(plan)

        self.assertFalse(report.ok)
        self.assertTrue(report.blocked)
        self.assertTrue(
            all(record.kind == ACTION_UNAVAILABLE for record in report.blocked)
        )

    def test_overlap_is_completed_only_after_owner(self):
        from ratelforge.models import Capability, PackageRef, Profile
        catalog = {name: Capability(name, name, {"debian": (PackageRef("shared"),)})
                   for name in ("a", "b")}
        profiles = [Profile("p", "P", "", ("a", "b"))]
        plan = build_plan(inventory(), profiles, catalog, adapter=debian_adapter())
        runner = RecordingRunner()
        report = Executor(runner=runner, dry_run=False, euid=0).execute(plan)
        self.assertTrue(report.ok)
        self.assertEqual(len(runner.calls), 2)  # metadata sync and one install
        self.assertEqual(report.records[-1].kind, ACTION_SKIPPED)
        dry = Executor(dry_run=True).execute(plan)
        self.assertTrue(dry.ok)
        self.assertEqual(dry.records[-1].kind, ACTION_PLANNED)

    def test_partial_availability_is_not_success(self):
        catalog = load_catalog()
        profiles = resolve_profiles(load_profiles(), ["python"], catalog)
        plan = build_plan(inventory(), profiles, catalog,
                          adapter=debian_adapter({"python3", "python3-venv"}))
        report = Executor(dry_run=True).execute(plan)
        self.assertFalse(report.ok)
        self.assertTrue(any(r.kind == ACTION_UNAVAILABLE for r in report.records))

    def test_authorization_is_enforced_for_covered_capability(self):
        from ratelforge.models import Capability, PackageRef, Profile
        catalog = {
            "a": Capability("a", "A", {"debian": (PackageRef("shared"),)}),
            "b": Capability("b", "B", {"debian": (PackageRef("shared"),)}, requires_authorization=True),
        }
        profiles = [Profile("p", "P", "", ("a", "b"))]
        plan = build_plan(inventory(), profiles, catalog, adapter=debian_adapter(),
                          options=PlanOptions(allow_authorization=frozenset({"b"})))
        report = Executor(dry_run=True).execute(plan)
        self.assertFalse(report.ok)
        self.assertEqual(report.records[-1].kind, ACTION_BLOCKED)

    def test_satisfied_actions_are_skipped_without_commands(self) -> None:
        runner = RecordingRunner()
        plan = make_plan(installed=("git", "curl", "wget", "tmux", "jq", "ripgrep", "fd-find", "bat"))
        report = Executor(runner=runner, dry_run=False, euid=0).execute(plan)

        self.assertTrue(report.ok)
        self.assertEqual(runner.calls, [])
        self.assertTrue(all(record.kind == ACTION_SKIPPED for record in report.records))


if __name__ == "__main__":
    unittest.main()
