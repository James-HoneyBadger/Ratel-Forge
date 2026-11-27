"""Command-line interface for the Ratel Forge planning core."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path
from typing import Sequence

from . import __version__
from .catalog import load_catalog
from .errors import RatelForgeError
from .executor import Executor
from .inventory import collect
from .models import ExecutionReport, Plan
from .planner import PlanOptions, build_plan
from .profiles import load_profiles, resolve_profiles

_EXIT_OK = 0
_EXIT_FAILURE = 1
_EXIT_USAGE = 2


def _build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="ratelforge",
        description="Declarative Linux developer-workstation planning",
    )
    parser.add_argument("--version", action="version", version=f"ratelforge {__version__}")
    subparsers = parser.add_subparsers(dest="command", required=True)

    inspect = subparsers.add_parser("inspect", help="Describe the current environment")
    inspect.add_argument("--os-release", default="/etc/os-release", help="Synthetic os-release (testing)")
    inspect.add_argument("--json", action="store_true", help="Machine-readable output")

    for name, description in (
        ("plan", "Resolve profiles and print the provisioning plan"),
        ("apply", "Execute a plan (dry-run unless --yes is given)"),
    ):
        sub = subparsers.add_parser(name, help=description)
        sub.add_argument("--profile", action="append", default=[], metavar="ID", help="Profile id (repeatable)")
        sub.add_argument("--os-release", default="/etc/os-release", help="Synthetic os-release (testing)")
        sub.add_argument("--allow-authorization", action="append", default=[], metavar="CAPABILITY",
                         help="Authorize a consequential capability (repeatable)")
        sub.add_argument("--skip", action="append", default=[], metavar="CAPABILITY",
                         help="Skip a capability (repeatable)")
        sub.add_argument("--json", action="store_true", help="Machine-readable output")
        if name == "apply":
            sub.add_argument("--yes", action="store_true", help="Execute for real (default: dry run)")

    return parser


def _print_inventory(inventory) -> None:
    print("Ratel Forge inventory")
    print(f"  Distribution   {inventory.distro_id or 'unknown'} {inventory.version}".rstrip())
    print(f"  Family         {inventory.family or 'unsupported'}")
    print(f"  Architecture   {inventory.architecture}")
    print(f"  Package mgr    {inventory.package_manager or 'not found'}")
    print(f"  Installed      {len(inventory.installed)} packages")


def _action_line(action) -> str:
    packages = getattr(action, "packages", ())
    if packages:
        detail = " ".join(packages)
    else:
        detail = getattr(action, "detail", "") or getattr(action, "reason", "")
    return f"  {action.kind:<12} {action.capability:<24} {detail}".rstrip()


def _print_plan(plan: Plan) -> None:
    print(f"Ratel Forge plan {plan.plan_id[:12]}")
    print(f"  Distribution   {plan.distro_label} ({plan.distro_family or 'unsupported'})")
    print(f"  Profiles       {', '.join(plan.profile_ids)}")
    print("")
    for action in plan.actions:
        print(_action_line(action))
    if plan.advisories:
        print("\n  Advisories")
        for advisory in plan.advisories:
            print(f"    • {advisory}")


def _print_report(report: ExecutionReport) -> None:
    mode = "dry run" if report.dry_run else "execution"
    print(f"Ratel Forge {mode} for plan {report.plan_id[:12]}")
    print("")
    for record in report.records:
        print(_action_line(record))
    print("")
    print("  Result         " + ("ok" if report.ok else "failed"))


def _load_inputs(args):
    catalog = load_catalog()
    profiles = load_profiles()
    selected = resolve_profiles(profiles, args.profile, catalog)
    inventory = collect(args.os_release)
    return catalog, selected, inventory


def main(argv: Sequence[str] | None = None) -> int:
    parser = _build_parser()
    args = parser.parse_args(argv)

    try:
        if args.command == "inspect":
            inventory = collect(args.os_release)
            if args.json:
                print(json.dumps(inventory.to_dict(), indent=2, sort_keys=True))
            else:
                _print_inventory(inventory)
            return _EXIT_OK

        if not args.profile:
            parser.error("at least one --profile is required")

        catalog, selected, inventory = _load_inputs(args)
        plan = build_plan(
            inventory,
            selected,
            catalog,
            options=PlanOptions(
                allow_authorization=frozenset(args.allow_authorization),
                skip_capabilities=frozenset(args.skip),
            ),
        )

        if args.command == "plan":
            if args.json:
                print(json.dumps(plan.to_dict(), indent=2, sort_keys=True))
            else:
                _print_plan(plan)
            return _EXIT_OK

        executor = Executor(
            dry_run=not args.yes,
            allow_authorization=frozenset(args.allow_authorization),
        )
        report = executor.execute(plan)
        if args.json:
            print(json.dumps({"plan": plan.to_dict(), "report": report.to_dict()}, indent=2, sort_keys=True))
        else:
            _print_plan(plan)
            print("")
            _print_report(report)
        return _EXIT_OK if report.ok else _EXIT_FAILURE

    except RatelForgeError as exc:
        print(f"ratelforge: {exc}", file=sys.stderr)
        return _EXIT_USAGE


if __name__ == "__main__":  # pragma: no cover
    raise SystemExit(main())
