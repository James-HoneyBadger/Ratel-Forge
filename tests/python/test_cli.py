"""Tests for the command-line interface."""

from __future__ import annotations

import contextlib
import io
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from ratelforge.cli import main
from ratelforge.executor import CommandResult
from tests.python.support import debian_adapter, inventory


def run_cli(argv):
    stdout, stderr = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
        code = main(argv)
    return code, stdout.getvalue(), stderr.getvalue()


class CliTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.os_release = Path(self.tmp.name) / "os-release"
        self.os_release.write_text('ID=debian\nID_LIKE=debian\nVERSION_ID="12"\n')

    def test_inspect_json_reports_the_synthetic_family(self) -> None:
        code, out, _ = run_cli(["inspect", "--json", "--os-release", str(self.os_release)])
        self.assertEqual(code, 0)
        payload = json.loads(out)
        self.assertEqual(payload["family"], "debian")
        self.assertEqual(payload["version"], "12")

    def test_inspect_tolerates_a_missing_os_release(self) -> None:
        code, out, _ = run_cli(
            ["inspect", "--json", "--os-release", str(Path(self.tmp.name) / "absent")]
        )
        self.assertEqual(code, 0)
        self.assertIsNone(json.loads(out)["family"])

    def test_plan_json_is_machine_readable(self) -> None:
        code, out, _ = run_cli(
            ["plan", "--profile", "core", "--json", "--os-release", str(self.os_release)]
        )
        self.assertEqual(code, 0)
        payload = json.loads(out)
        self.assertIn("plan_id", payload)
        self.assertEqual(payload["distro_family"], "debian")
        self.assertTrue(any(action["kind"] == "install" for action in payload["actions"]))

    def test_plan_requires_a_profile(self) -> None:
        with self.assertRaises(SystemExit) as raised:
            run_cli(["plan", "--os-release", str(self.os_release)])
        self.assertEqual(raised.exception.code, 2)

    def test_unknown_profile_is_a_usage_error(self) -> None:
        code, _, err = run_cli(
            ["plan", "--profile", "nope", "--os-release", str(self.os_release)]
        )
        self.assertEqual(code, 2)
        self.assertIn("Unknown profile", err)

    def test_apply_defaults_to_a_dry_run(self) -> None:
        code, out, _ = run_cli(
            ["apply", "--profile", "core", "--os-release", str(self.os_release)]
        )
        self.assertEqual(code, 0)
        self.assertIn("dry run", out)

    def test_apply_yes_refuses_a_synthetic_os_release(self) -> None:
        code, _, err = run_cli(
            ["apply", "--profile", "core", "--yes", "--os-release", str(self.os_release)]
        )
        self.assertEqual(code, 2)
        self.assertIn("synthetic os-release", err)

    def test_live_apply_refreshes_even_if_cached_packages_are_missing(self) -> None:
        calls = []

        def record(argv):
            calls.append(tuple(argv))
            return CommandResult(tuple(argv), 0)

        with patch("ratelforge.cli.collect", return_value=inventory()), \
             patch("ratelforge.planner.get_adapter", return_value=debian_adapter({"unrelated"})), \
             patch("ratelforge.executor.os.geteuid", return_value=0), \
             patch("ratelforge.executor.run_command", side_effect=record):
            code, out, err = run_cli(["apply", "--profile", "core", "--yes", "--json"])

        self.assertEqual((code, err), (0, ""))
        self.assertTrue(json.loads(out)["report"]["ok"])
        self.assertEqual(calls[0], ("apt-get", "update"))
        self.assertTrue(all(cmd[:2] == ("apt-get", "install") for cmd in calls[1:]))

    def test_unknown_authorization_is_a_usage_error(self) -> None:
        code, _, err = run_cli(
            [
                "plan",
                "--profile",
                "core",
                "--allow-authorization",
                "no.such.capability",
                "--os-release",
                str(self.os_release),
            ]
        )
        self.assertEqual(code, 2)
        self.assertIn("unknown authorization", err)

    def test_verify_reports_each_capability_read_only(self) -> None:
        code, out, _ = run_cli(
            ["verify", "--profile", "core", "--json", "--os-release", str(self.os_release)]
        )
        self.assertEqual(code, 1)
        payload = json.loads(out)
        self.assertEqual(
            {result["capability"] for result in payload},
            {"core.shell", "core.search"},
        )
        self.assertTrue(
            all(
                result["status"] in {"satisfied", "missing", "unverifiable"}
                for result in payload
            )
        )

    def test_verify_requires_a_profile(self) -> None:
        with self.assertRaises(SystemExit) as raised:
            run_cli(["verify", "--os-release", str(self.os_release)])
        self.assertEqual(raised.exception.code, 2)

    def test_inspect_reports_inventory_status(self) -> None:
        code, out, _ = run_cli(["inspect", "--json", "--os-release", str(self.os_release)])
        self.assertEqual(code, 0)
        self.assertIn("inventory_ok", json.loads(out))


if __name__ == "__main__":
    unittest.main()
