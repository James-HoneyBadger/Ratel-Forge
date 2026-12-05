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
from .verify import (
    STATUS_MISSING,
    STATUS_SATISFIED,
    STATUS_UNVERIFIABLE,
    VerificationResult,
    all_satisfied,
    verify_profiles,
)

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

    verify = subparsers.add_parser(
        "verify", help="Check selected profiles against installed packages (read-only)"
    )
    verify.add_argument("--profile", action="append", default=[], metavar="ID", help="Profile id (repeatable)")
    verify.add_argument("--os-release", default="/etc/os-release", help="Synthetic os-release (testing)")
    verify.add_argument("--json", action="store_true", help="Machine-readable output")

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
    if report.ok:
        outcome = "ok"
    elif report.failures:
        outcome = "failed"
    else:
        outcome = "incomplete (blocked or unavailable work remains)"
    print("  Result         " + outcome)


def _print_verification(results: Sequence[VerificationResult]) -> None:
    print("Ratel Forge verification")
    for result in results:
        if result.status == STATUS_MISSING:
            detail = ", ".join(result.missing)
        elif result.status == STATUS_UNVERIFIABLE:
            detail = result.reason
        else:
            detail = ", ".join(result.present)
        print(f"  {result.status:<13} {result.capability:<24} {detail}".rstrip())

    counts = {
        status: sum(1 for result in results if result.status == status)
        for status in (STATUS_SATISFIED, STATUS_MISSING, STATUS_UNVERIFIABLE)
    }
    print("")
    print(
        "  Result         "
        f"{counts[STATUS_SATISFIED]} satisfied, "
        f"{counts[STATUS_MISSING]} missing, "
        f"{counts[STATUS_UNVERIFIABLE]} unverifiable"
    )


def _is_live_os_release(path: str) -> bool:
    """Real apply may only target the running system's own os-release."""

    try:
        return Path(path).resolve() == Path("/etc/os-release").resolve()
    except OSError:
        return False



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

        catalog = load_catalog()

        if getattr(args, "allow_authorization", None):
            unknown = sorted(set(args.allow_authorization) - set(catalog))
            if unknown:
                print(
                    "ratelforge: unknown authorization capability: " + ", ".join(unknown),
                    file=sys.stderr,
                )
                return _EXIT_USAGE
        if getattr(args, "skip", None):
            unknown = sorted(set(args.skip) - set(catalog))
            if unknown:
                print(
                    "ratelforge: unknown skipped capability: " + ", ".join(unknown),
                    file=sys.stderr,
                )
                return _EXIT_USAGE

        profiles = load_profiles()
        selected = resolve_profiles(profiles, args.profile, catalog)
        inventory = collect(args.os_release)

        if args.command == "verify":
            results = verify_profiles(inventory, selected, catalog)
            if args.json:
                print(json.dumps([result.to_dict() for result in results], indent=2, sort_keys=True))
            else:
                _print_verification(results)
            return _EXIT_OK if all_satisfied(results) else _EXIT_FAILURE

        if args.command == "apply" and args.yes:
            # A synthetic --os-release is a planning aid, never permission to
            # modify a host it does not actually describe.
            if not _is_live_os_release(args.os_release):
                print(
                    "ratelforge: apply --yes requires the running system's /etc/os-release;"
                    " synthetic os-release is read-only planning only",
                    file=sys.stderr,
                )
                return _EXIT_USAGE
            if not inventory.family or inventory.package_manager is None:
                print(
                    "ratelforge: apply --yes requires a supported distribution with a"
                    " detected package manager",
                    file=sys.stderr,
                )
                return _EXIT_USAGE
            if not inventory.inventory_ok:
                print(
                    "ratelforge: installed packages could not be read"
                    f" ({inventory.inventory_reason or 'unknown reason'}); refusing to apply",
                    file=sys.stderr,
                )
                return _EXIT_USAGE
        plan = build_plan(
            inventory,
            selected,
            catalog,
            options=PlanOptions(
                allow_authorization=frozenset(args.allow_authorization),
                skip_capabilities=frozenset(args.skip),
                defer_native_availability=args.command == "apply" and args.yes,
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
