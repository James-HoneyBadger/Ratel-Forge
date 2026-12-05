"""Controlled execution of an approved plan."""

from __future__ import annotations

import os
import shutil
import subprocess
from dataclasses import dataclass
from datetime import datetime, timezone
from typing import Callable, Sequence

from .models import (
    ACTION_BLOCKED,
    ACTION_EXECUTED,
    ACTION_FAILED,
    ACTION_INSTALL,
    ACTION_PLANNED,
    ACTION_SATISFIED,
    ACTION_SKIPPED,
    ACTION_SYNC,
    ACTION_UNAVAILABLE,
    ExecutionReport,
    OperationRecord,
    Plan,
    PlanAction,
)


@dataclass(frozen=True)
class CommandResult:
    argv: tuple[str, ...]
    returncode: int
    stdout: str = ""
    stderr: str = ""


Runner = Callable[[Sequence[str]], CommandResult]


def run_command(argv: Sequence[str]) -> CommandResult:
    try:
        completed = subprocess.run(
            list(argv), capture_output=True, text=True, check=False, timeout=3600
        )
    except (OSError, subprocess.SubprocessError) as exc:
        return CommandResult(tuple(argv), 127, "", str(exc))
    return CommandResult(tuple(argv), completed.returncode, completed.stdout, completed.stderr)


class Executor:
    """Execute plan actions, refusing anything not explicitly authorized.

    Dry-run is the default. A dry run records what *would* happen and never
    invokes the runner, which keeps previews trustworthy.
    """

    def __init__(
        self,
        *,
        runner: Runner | None = None,
        dry_run: bool = True,
        allow_authorization: frozenset[str] = frozenset(),
        use_sudo: bool = True,
        euid: int | None = None,
    ) -> None:
        self._runner = runner or run_command
        self._dry_run = dry_run
        self._allow_authorization = allow_authorization
        self._use_sudo = use_sudo
        self._euid = os.geteuid() if euid is None and hasattr(os, "geteuid") else euid

    @property
    def dry_run(self) -> bool:
        return self._dry_run

    def execute(self, plan: Plan) -> ExecutionReport:
        report = ExecutionReport(
            plan_id=plan.plan_id,
            dry_run=self._dry_run,
            started_at=datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        )

        completed: set[str] = set()
        for action in plan.actions:
            record = self._execute_action(action, completed)
            report.records.append(record)
            if record.kind in (ACTION_EXECUTED, ACTION_SKIPPED, ACTION_PLANNED):
                completed.add(action.capability)
            if report.records[-1].kind == ACTION_FAILED:
                break
        return report

    def _execute_action(self, action: PlanAction, completed: set[str]) -> OperationRecord:
        if action.kind == ACTION_SATISFIED:
            return OperationRecord(action.capability, ACTION_SKIPPED, "already satisfied")

        if action.kind == ACTION_UNAVAILABLE:
            return OperationRecord(
                action.capability, ACTION_UNAVAILABLE, action.reason or "unavailable"
            )

        if action.kind not in (ACTION_INSTALL, ACTION_SYNC, ACTION_PLANNED):
            return OperationRecord(
                action.capability,
                ACTION_BLOCKED,
                f"no executor for action kind {action.kind!r}",
            )

        if action.requires_authorization and action.capability not in self._allow_authorization:
            return OperationRecord(
                action.capability,
                ACTION_BLOCKED,
                "needs separate authorization (see the plan's advisories)",
            )

        if not set(action.depends_on).issubset(completed):
            return OperationRecord(action.capability, ACTION_BLOCKED,
                                   "required earlier actions did not complete")
        if action.kind == ACTION_PLANNED:
            if not action.depends_on:
                return OperationRecord(action.capability, ACTION_BLOCKED,
                                       "no earlier action covers this capability")
            return OperationRecord(action.capability,
                                   ACTION_PLANNED if self._dry_run else ACTION_SKIPPED,
                                   "covered by earlier actions")

        if not action.commands:
            return OperationRecord(
                action.capability, ACTION_FAILED, "no command was generated for this action"
            )

        if self._dry_run:
            return OperationRecord(
                action.capability, ACTION_PLANNED, "would run", commands=action.commands
            )

        for command in action.commands:
            argv = self._with_privilege(action, command)
            if argv is None:
                return OperationRecord(
                    action.capability,
                    ACTION_FAILED,
                    "root privileges are required but sudo is unavailable",
                    commands=(command,),
                    returncode=126,
                )
            result = self._runner(argv)
            if result.returncode != 0:
                detail = result.stderr.strip() or f"command exited {result.returncode}"
                return OperationRecord(
                    action.capability, ACTION_FAILED, detail, commands=(argv,), returncode=result.returncode
                )

        return OperationRecord(
            action.capability,
            ACTION_EXECUTED,
            "completed",
            commands=action.commands,
        )

    def _with_privilege(
        self, action: PlanAction, command: Sequence[str]
    ) -> tuple[str, ...] | None:
        if not action.requires_root:
            return tuple(command)
        if self._euid == 0:
            return tuple(command)
        if not self._use_sudo:
            return None
        if shutil.which("sudo") is None:
            return None
        return ("sudo", *command)
