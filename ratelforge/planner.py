"""Plan generation: turn a profile selection into explicit, reviewable work."""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timezone
from typing import Iterable, Mapping, Sequence

from .adapters import PackageManagerAdapter, get_adapter
from .models import (
    ACTION_INSTALL,
    ACTION_PLANNED,
    ACTION_SATISFIED,
    ACTION_SYNC,
    ACTION_UNAVAILABLE,
    Capability,
    Inventory,
    PackageRef,
    Plan,
    PlanAction,
    Profile,
    compute_plan_id,
)


@dataclass(frozen=True)
class PlanOptions:
    """Explicit authorizations and exclusions supplied by the user."""

    allow_authorization: frozenset[str] = frozenset()
    skip_capabilities: frozenset[str] = frozenset()
    defer_native_availability: bool = False


def _now() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def build_plan(
    inventory: Inventory,
    profiles: Sequence[Profile],
    catalog: Mapping[str, Capability],
    *,
    adapter: PackageManagerAdapter | None = None,
    options: PlanOptions | None = None,
    now: str | None = None,
) -> Plan:
    """Build a plan for ``profiles`` against ``inventory``.

    The plan records already-satisfied, unavailable, and consequential work
    separately; it never assumes a package exists merely because the catalog
    names it.
    """

    options = options or PlanOptions()
    adapter = adapter if adapter is not None else get_adapter(inventory.family)

    if not profiles:
        raise ValueError("At least one profile is required to build a plan")

    actions: list[PlanAction] = []
    advisories: list[str] = []
    planned_owner: dict[tuple[str, str], str] = {}
    seen_capabilities: set[str] = set()
    sync = adapter.sync_commands() if adapter is not None else ()
    defer_availability = options.defer_native_availability and bool(sync)

    if not inventory.inventory_ok:
        advisories.append(
            "installed-package inventory unavailable"
            f" ({inventory.inventory_reason or 'unknown reason'});"
            " every package is treated as missing"
        )

    for profile in profiles:
        for capability_id in profile.capabilities:
            if capability_id in seen_capabilities:
                continue
            seen_capabilities.add(capability_id)

            capability = catalog[capability_id]
            if capability_id in options.skip_capabilities:
                advisories.append(f"{capability_id}: skipped by request")
                continue

            refs = capability.for_family(inventory.family)
            if not refs:
                family = inventory.family or "unknown"
                actions.append(
                    PlanAction(
                        capability=capability.id,
                        title=capability.title,
                        kind=ACTION_UNAVAILABLE,
                        reason=f"no package mapping for the {family} family",
                    )
                )
                continue

            if adapter is None:
                actions.append(
                    PlanAction(
                        capability=capability.id,
                        title=capability.title,
                        kind=ACTION_UNAVAILABLE,
                        reason="no distribution adapter is available",
                    )
                )
                continue

            # Installed packages remain satisfied even if they have vanished
            # from the current repository. Never report a partial capability
            # as complete merely because unavailable requirements were dropped.
            missing_refs = [ref for ref in refs if not inventory.is_installed(ref.name, ref.source)]
            unsupported = [ref for ref in missing_refs if not adapter.install_commands((ref,))]
            if unsupported:
                actions.append(PlanAction(
                    capability=capability.id, title=capability.title,
                    kind=ACTION_UNAVAILABLE,
                    reason="unsupported package sources: " + ", ".join(sorted({ref.source for ref in unsupported})),
                ))
                continue
            if defer_availability and any(ref.source == adapter.native_source for ref in missing_refs):
                # A live apply refreshes first. Let the package manager resolve
                # requests against those fresh indexes, not this cached view.
                advisories.append(f"{capability.id}: native availability checked during install after refresh")
            available_refs = _filter_available(
                capability, missing_refs, adapter, advisories, probe_native=not defer_availability
            )
            if len(available_refs) != len(missing_refs):
                actions.append(
                    PlanAction(
                        capability=capability.id,
                        title=capability.title,
                        kind=ACTION_UNAVAILABLE,
                        reason="one or more required packages are unavailable from configured repositories",
                    )
                )
                continue

            missing = missing_refs
            if missing and capability.requires_authorization and capability.id not in options.allow_authorization:
                advisories.append(
                    f"{capability.id}: requires separate authorization "
                    f"(--allow-authorization {capability.id})"
                )
                actions.append(PlanAction(
                    capability=capability.id, title=capability.title,
                    kind=ACTION_INSTALL, packages=tuple(ref.name for ref in missing),
                    commands=adapter.install_commands(missing), requires_root=True,
                    requires_authorization=True, reason=capability.consequence,
                ))
                # Unauthorized actions cannot own work needed by later actions.
                continue
            fresh: list[PackageRef] = []
            covered_by: set[str] = set()
            for ref in missing:
                key = (ref.source, ref.name)
                owner = planned_owner.get(key)
                if owner is not None:
                    if owner != capability.id:
                        covered_by.add(owner)
                    continue
                planned_owner[key] = capability.id
                fresh.append(ref)

            if not missing:
                actions.append(
                    PlanAction(
                        capability=capability.id,
                        title=capability.title,
                        kind=ACTION_SATISFIED,
                        packages=tuple(ref.name for ref in refs),
                        reason="already installed",
                    )
                )
                continue

            if not fresh:
                # Another capability already installs these exact packages.
                # That is not the same as them being present, and saying so
                # would hide whether the earlier action ever ran.
                actions.append(
                    PlanAction(
                        capability=capability.id,
                        title=capability.title,
                        kind=ACTION_PLANNED,
                        packages=tuple(ref.name for ref in missing),
                        reason="covered by an earlier action: " + ", ".join(sorted(covered_by)),
                        depends_on=tuple(sorted(covered_by)),
                        requires_authorization=capability.requires_authorization,
                    )
                )
                continue

            actions.append(
                PlanAction(
                    capability=capability.id,
                    title=capability.title,
                    kind=ACTION_INSTALL,
                    packages=tuple(ref.name for ref in fresh),
                    commands=adapter.install_commands(fresh),
                    requires_root=True,
                    requires_authorization=capability.requires_authorization,
                    reason=capability.consequence,
                    depends_on=tuple(sorted(covered_by)),
                )
            )

    # Repository metadata may be stale or absent (a fresh container has no
    # package lists at all). Refresh it once, immediately before the first
    # install, and never when nothing needs installing.
    authorized_installs = [
        action
        for action in actions
        if action.kind == ACTION_INSTALL
        and (not action.requires_authorization or action.capability in options.allow_authorization)
    ]
    if adapter is not None and authorized_installs and sync:
        actions.insert(
            0,
            PlanAction(
                capability=f"{adapter.family}.sync",
                title="Refresh package metadata",
                kind=ACTION_SYNC,
                commands=sync,
                requires_root=True,
                reason="make repository metadata current before installing",
            ),
        )

    profile_ids = tuple(profile.id for profile in profiles)
    plan_id = compute_plan_id(profile_ids, inventory.family, actions, advisories)
    return Plan(
        profile_ids=profile_ids,
        distro_family=inventory.family,
        distro_label=_distro_label(inventory),
        actions=tuple(actions),
        advisories=tuple(advisories),
        created_at=now or _now(),
        plan_id=plan_id,
    )


def _filter_available(
    capability: Capability,
    refs: Iterable[PackageRef],
    adapter: PackageManagerAdapter,
    advisories: list[str],
    *,
    probe_native: bool = True,
) -> list[PackageRef]:
    """Keep only packages the adapter can actually obtain.

    ``None`` from the adapter means availability is unknown, in which case the
    packages are kept and the plan stays honest about not having verified them.
    """

    refs = list(refs)
    native = [ref for ref in refs if ref.source == adapter.native_source]
    foreign = [ref for ref in refs if ref.source != adapter.native_source]
    if foreign:
        advisories.append(f"{capability.id}: non-native package availability could not be verified")
    if not native or not probe_native:
        return refs
    available = adapter.available_packages([ref.name for ref in native])
    if available is None:
        advisories.append(
            f"{capability.id}: package availability could not be verified on this host"
        )
        return refs

    kept = [ref for ref in refs if ref.source != adapter.native_source or ref.name in available]
    missing = [ref.name for ref in native if ref.name not in available]
    if missing:
        advisories.append(
            f"{capability.id}: not available from configured repositories: {', '.join(missing)}"
        )
    return kept


def _distro_label(inventory: Inventory) -> str:
    if inventory.distro_id:
        return f"{inventory.distro_id} {inventory.version}".strip()
    return "unknown"
