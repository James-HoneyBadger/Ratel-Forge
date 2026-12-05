"""Capability catalog loading and validation."""

from __future__ import annotations

import json
import re
from pathlib import Path
from typing import Any, Mapping

from .errors import DataError
from .models import SUPPORTED_FAMILIES, Capability, PackageRef

_KNOWN_SOURCES = ("repo", "aur", "snap", "flatpak")
_DEFAULT_CATALOG = Path(__file__).parent / "data" / "capabilities.json"


def _package_refs(capability_id: str, family: str, raw: Any) -> tuple[PackageRef, ...]:
    if not isinstance(raw, list):
        raise DataError(f"{capability_id}.{family}: expected a list of packages")
    refs: list[PackageRef] = []
    seen: set[tuple[str, str]] = set()
    for entry in raw:
        if isinstance(entry, str):
            name, source, options = entry, "repo", ()
        elif isinstance(entry, Mapping):
            name = entry.get("name")
            source = entry.get("source", "repo")
            raw_options = entry.get("options", [])
            if not isinstance(raw_options, list) or not all(isinstance(o, str) for o in raw_options):
                raise DataError(f"{capability_id}.{family}: options must be a list of strings")
            options = tuple(raw_options)
        else:
            raise DataError(f"{capability_id}.{family}: invalid package entry {entry!r}")

        # Only package identifiers, never local file paths or command options.
        pattern = r"[A-Za-z0-9][A-Za-z0-9+._-]*"
        if family == "gentoo" and source == "repo":
            pattern += r"(?:/[A-Za-z0-9][A-Za-z0-9+._-]*)?"
        if not isinstance(name, str) or not re.fullmatch(pattern, name):
            raise DataError(f"{capability_id}.{family}: invalid package name {name!r}")
        if source not in _KNOWN_SOURCES:
            raise DataError(f"{capability_id}.{family}: unknown package source {source!r}")
        key = (source, name)
        if key in seen:
            raise DataError(f"{capability_id}.{family}: duplicate package {source}:{name}")
        seen.add(key)
        refs.append(PackageRef(name=name, source=source, options=options))
    if not refs:
        raise DataError(f"{capability_id}.{family}: at least one package is required")
    return tuple(refs)


def load_catalog(path: Path | None = None) -> dict[str, Capability]:
    """Load the bundled capability catalog.

    Raises DataError with the offending entry when the file is malformed, so a
    bad edit fails loudly instead of producing a partial plan.
    """

    catalog_path = Path(path) if path else _DEFAULT_CATALOG
    try:
        raw = json.loads(catalog_path.read_text(encoding="utf-8"))
    except FileNotFoundError as exc:
        raise DataError(f"Capability catalog not found: {catalog_path}") from exc
    except json.JSONDecodeError as exc:
        raise DataError(f"Capability catalog is not valid JSON: {exc}") from exc

    if not isinstance(raw, Mapping) or raw.get("schema") != 1:
        raise DataError("Capability catalog must declare \"schema\": 1")
    entries = raw.get("capabilities")
    if not isinstance(entries, list) or not entries:
        raise DataError("Capability catalog must contain a non-empty \"capabilities\" list")

    catalog: dict[str, Capability] = {}
    for entry in entries:
        if not isinstance(entry, Mapping):
            raise DataError(f"Invalid capability entry: {entry!r}")
        capability_id = entry.get("id")
        title = entry.get("title")
        if not isinstance(capability_id, str) or not capability_id.strip():
            raise DataError("Every capability needs a non-empty id")
        if capability_id in catalog:
            raise DataError(f"Duplicate capability id: {capability_id}")
        if not isinstance(title, str) or not title.strip():
            raise DataError(f"{capability_id}: a non-empty title is required")

        packages_raw = entry.get("packages")
        if not isinstance(packages_raw, Mapping) or not packages_raw:
            raise DataError(f"{capability_id}: \"packages\" must map families to package lists")

        packages: dict[str, tuple[PackageRef, ...]] = {}
        for family, refs in packages_raw.items():
            if family not in SUPPORTED_FAMILIES:
                raise DataError(f"{capability_id}: unsupported family {family!r}")
            packages[family] = _package_refs(capability_id, family, refs)

        consequence = entry.get("consequence", "")
        if not isinstance(consequence, str):
            raise DataError(f"{capability_id}: consequence must be a string")
        requires_authorization = entry.get("requires_authorization", False)
        if not isinstance(requires_authorization, bool):
            raise DataError(f"{capability_id}: requires_authorization must be a boolean")

        catalog[capability_id] = Capability(
            id=capability_id,
            title=title.strip(),
            packages=packages,
            description=str(entry.get("description", "")),
            consequence=consequence,
            requires_authorization=requires_authorization,
        )

    return catalog
