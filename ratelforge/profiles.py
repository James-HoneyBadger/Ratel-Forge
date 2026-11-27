"""Profile loading and composition."""

from __future__ import annotations

import json
from pathlib import Path
from typing import Iterable, Mapping

from .errors import DataError, ProfileError
from .models import Capability, Profile

_DEFAULT_PROFILE_DIR = Path(__file__).parent / "data" / "profiles"


def _parse_profile(path: Path) -> Profile:
    try:
        raw = json.loads(path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        raise DataError(f"{path.name}: invalid JSON: {exc}") from exc
    if not isinstance(raw, Mapping):
        raise DataError(f"{path.name}: profile must be an object")

    profile_id = raw.get("id")
    title = raw.get("title")
    capabilities = raw.get("capabilities", [])
    requires = raw.get("requires", [])

    if not isinstance(profile_id, str) or not profile_id.strip():
        raise DataError(f"{path.name}: profile id must be a non-empty string")
    if not isinstance(title, str) or not title.strip():
        raise DataError(f"{path.name}: profile title must be a non-empty string")
    for field_name, value in (("capabilities", capabilities), ("requires", requires)):
        if not isinstance(value, list) or not all(isinstance(item, str) for item in value):
            raise DataError(f"{path.name}: {field_name} must be a list of strings")
    if not capabilities and not requires:
        raise DataError(
            f"{path.name}: a profile must declare at least one capability or requirement"
        )

    return Profile(
        id=profile_id,
        title=title,
        description=str(raw.get("description", "")),
        capabilities=tuple(capabilities),
        requires=tuple(requires),
    )


def load_profiles(directory: Path | None = None) -> dict[str, Profile]:
    """Load every profile from the profile directory."""

    profile_dir = Path(directory) if directory else _DEFAULT_PROFILE_DIR
    if not profile_dir.is_dir():
        raise DataError(f"Profile directory not found: {profile_dir}")

    profiles: dict[str, Profile] = {}
    for path in sorted(profile_dir.glob("*.json")):
        profile = _parse_profile(path)
        if profile.id in profiles:
            raise DataError(f"Duplicate profile id: {profile.id}")
        profiles[profile.id] = profile

    if not profiles:
        raise DataError(f"No profiles found in {profile_dir}")
    return profiles


def resolve_profiles(
    profiles: Mapping[str, Profile],
    requested: Iterable[str],
    catalog: Mapping[str, Capability],
) -> list[Profile]:
    """Return the requested profiles plus their dependencies, in a safe order.

    Detects unknown profile and capability references, and dependency cycles.
    """

    requested = list(requested)
    if not requested:
        raise ProfileError("At least one profile must be selected")

    ordered: list[Profile] = []
    state: dict[str, str] = {}

    def visit(profile_id: str, trail: tuple[str, ...]) -> None:
        if profile_id in state:
            if state[profile_id] == "visiting":
                cycle = " -> ".join(trail + (profile_id,))
                raise ProfileError(f"Profile dependency cycle: {cycle}")
            return
        profile = profiles.get(profile_id)
        if profile is None:
            known = ", ".join(sorted(profiles))
            raise ProfileError(f"Unknown profile '{profile_id}' (known: {known})")

        state[profile_id] = "visiting"
        for dependency in profile.requires:
            visit(dependency, trail + (profile_id,))
        state[profile_id] = "done"

        for capability_id in profile.capabilities:
            if capability_id not in catalog:
                raise ProfileError(
                    f"Profile '{profile_id}' references unknown capability '{capability_id}'"
                )
        ordered.append(profile)

    for profile_id in requested:
        visit(profile_id, ())

    return ordered
