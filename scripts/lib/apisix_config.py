#!/usr/bin/env python3
"""Apply APISIX declarative config (upstreams, services, routes, consumers + bootstrap deps)."""

from __future__ import annotations

import json
import os
import re
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any

RATE_LIMIT_PLUGINS = frozenset({"limit-conn", "limit-count", "limit-req"})
ENV_REF_RE = re.compile(r"^\$ENV://([A-Za-z_][A-Za-z0-9_]*)$")
ENV_NUMBER_REF_RE = re.compile(r"^\$ENV_NUMBER://([A-Za-z_][A-Za-z0-9_]*)$")


def env(name: str, default: str | None = None) -> str:
    value = os.environ.get(name, default)
    if value is None or value == "":
        raise SystemExit(f"{name} is required")
    return value


def env_number(name: str) -> int | float:
    raw = env(name)
    try:
        number = float(raw)
    except ValueError:
        raise SystemExit(f"{name} must be a number, got {raw!r}") from None
    return int(number) if number.is_integer() else number


def resolve_env_refs(value: Any) -> Any:
    """Resolve env references at migrate time (recursively).

    "$ENV://VAR"         -> string value of VAR
    "$ENV_NUMBER://VAR"  -> VAR parsed as a JSON number (for numeric fields)
    """
    if isinstance(value, str):
        match = ENV_REF_RE.fullmatch(value)
        if match:
            return env(match.group(1))
        match = ENV_NUMBER_REF_RE.fullmatch(value)
        if match:
            return env_number(match.group(1))
        return value
    if isinstance(value, list):
        return [resolve_env_refs(item) for item in value]
    if isinstance(value, dict):
        return {key: resolve_env_refs(item) for key, item in value.items()}
    return value


def admin_request(method: str, path: str, payload: dict[str, Any] | None = None) -> tuple[int, Any]:
    base = env("APISIX_ADMIN_URL", "http://127.0.0.1:9180").rstrip("/")
    key = env("APISIX_ADMIN_KEY")
    data = None if payload is None else json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(
        f"{base}{path}",
        data=data,
        method=method,
        headers={
            "X-API-KEY": key,
            "Content-Type": "application/json",
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=15) as resp:
            body = resp.read().decode("utf-8")
            return resp.status, json.loads(body) if body else None
    except urllib.error.HTTPError as exc:
        body = exc.read().decode("utf-8")
        try:
            parsed = json.loads(body) if body else None
        except json.JSONDecodeError:
            parsed = body
        return exc.code, parsed


def wait_for_admin(retries: int = 60, sleep_s: float = 2.0) -> None:
    print("Waiting for APISIX Admin API...")
    for _ in range(retries):
        try:
            code, _ = admin_request("GET", "/apisix/admin/routes")
            if code == 200:
                print("APISIX Admin API is ready")
                return
        except Exception:
            pass
        time.sleep(sleep_s)
    raise SystemExit("APISIX Admin API did not become ready in time")


def apply_global_rule(rule_file: Path) -> None:
    payload = resolve_env_refs(json.loads(rule_file.read_text(encoding="utf-8")))
    if not isinstance(payload, dict):
        raise SystemExit(f"invalid global rule file (expected object): {rule_file}")
    rule_id = payload.get("id") or rule_file.stem
    if not isinstance(rule_id, str) or not rule_id:
        raise SystemExit(f"global rule must include id string: {rule_file}")
    payload = dict(payload)
    payload["id"] = rule_id
    print(f"PUT global_rules/{rule_id}")
    code, body = admin_request("PUT", f"/apisix/admin/global_rules/{rule_id}", payload)
    if code not in (200, 201):
        raise SystemExit(f"failed global_rules/{rule_id}: HTTP {code} {body}")
    print(f"OK: global_rules/{rule_id}")


def apply_all_global_rules(root: Path) -> None:
    rules_dir = root / "apisix-config" / "global-rules"
    if not rules_dir.is_dir():
        print("No global-rules directory found")
        return
    files = sorted(rules_dir.glob("*.json"))
    if not files:
        print("No global rule files found")
        return
    for rule_file in files:
        apply_global_rule(rule_file)


def apply_plugin_metadata(metadata_file: Path) -> None:
    """PUT /apisix/admin/plugin_metadata/<plugin-name> (filename stem = plugin name)."""
    payload = resolve_env_refs(json.loads(metadata_file.read_text(encoding="utf-8")))
    if not isinstance(payload, dict):
        raise SystemExit(f"invalid plugin metadata file (expected object): {metadata_file}")
    plugin_name = metadata_file.stem
    print(f"PUT plugin_metadata/{plugin_name}")
    code, body = admin_request("PUT", f"/apisix/admin/plugin_metadata/{plugin_name}", payload)
    if code not in (200, 201):
        raise SystemExit(f"failed plugin_metadata/{plugin_name}: HTTP {code} {body}")
    print(f"OK: plugin_metadata/{plugin_name}")


def apply_all_plugin_metadata(root: Path) -> None:
    meta_dir = root / "apisix-config" / "plugin-metadata"
    if not meta_dir.is_dir():
        print("No plugin-metadata directory found")
        return
    files = sorted(meta_dir.glob("*.json"))
    if not files:
        print("No plugin metadata files found")
        return
    for metadata_file in files:
        apply_plugin_metadata(metadata_file)


def merge_upstream(base_file: Path, nodes_file: Path) -> dict[str, Any]:
    base = json.loads(base_file.read_text(encoding="utf-8"))
    overlay = json.loads(nodes_file.read_text(encoding="utf-8"))
    nodes = overlay.get("nodes")
    if not isinstance(nodes, list) or not nodes:
        raise SystemExit(f"overlay must contain a non-empty nodes array: {nodes_file}")
    merged = dict(base)
    merged["nodes"] = nodes
    return merged


def apply_upstream(upstream_id: str, root: Path, apisix_env: str) -> None:
    base_file = root / "apisix-config" / "upstreams" / f"{upstream_id}.json"
    nodes_file = (
        root / "apisix-config" / "overlays" / apisix_env / "upstreams" / f"{upstream_id}.nodes.json"
    )
    if not base_file.is_file():
        raise SystemExit(f"base upstream not found: {base_file}")
    if not nodes_file.is_file():
        raise SystemExit(f"nodes overlay not found for env={apisix_env}: {nodes_file}")

    payload = merge_upstream(base_file, nodes_file)
    print(f"PUT upstream/{upstream_id} (env={apisix_env})")
    code, body = admin_request("PUT", f"/apisix/admin/upstreams/{upstream_id}", payload)
    if code not in (200, 201):
        raise SystemExit(f"failed upstream/{upstream_id}: HTTP {code} {body}")
    print(f"OK: upstream/{upstream_id}")


def apply_all_upstreams(root: Path, apisix_env: str) -> None:
    upstream_dir = root / "apisix-config" / "upstreams"
    files = sorted(upstream_dir.glob("*.json"))
    if not files:
        print("No upstream files found")
        return
    for base_file in files:
        apply_upstream(base_file.stem, root, apisix_env)


def apply_service(service_id: str, root: Path) -> None:
    service_file = root / "apisix-config" / "services" / f"{service_id}.json"
    if not service_file.is_file():
        raise SystemExit(f"service not found: {service_file}")
    payload = resolve_env_refs(json.loads(service_file.read_text(encoding="utf-8")))
    print(f"PUT service/{service_id}")
    code, body = admin_request("PUT", f"/apisix/admin/services/{service_id}", payload)
    if code not in (200, 201):
        raise SystemExit(f"failed service/{service_id}: HTTP {code} {body}")
    print(f"OK: service/{service_id}")


def apply_all_services(root: Path) -> None:
    service_dir = root / "apisix-config" / "services"
    if not service_dir.is_dir():
        print("No services directory found")
        return
    files = sorted(service_dir.glob("*.json"))
    if not files:
        print("No service files found")
        return
    for service_file in files:
        apply_service(service_file.stem, root)


def find_route_file(root: Path, route_id: str) -> Path:
    route_dir = root / "apisix-config" / "routes"
    direct = route_dir / f"{route_id}.json"
    if direct.is_file():
        return direct
    matches = sorted(route_dir.glob(f"**/{route_id}.json"))
    if not matches:
        raise SystemExit(f"route not found: {route_id}")
    if len(matches) > 1:
        raise SystemExit(f"ambiguous route id {route_id}: {', '.join(str(m) for m in matches)}")
    return matches[0]


def load_service_flags(root: Path, service_id: str, apisix_env: str) -> dict[str, Any]:
    """Load per-service flags from apisix-config/flags/<env>/<service-id>.json."""
    flags_file = root / "apisix-config" / "flags" / apisix_env / f"{service_id}.json"
    if not flags_file.is_file():
        return {"rate_limit_enabled": True}
    flags = json.loads(flags_file.read_text(encoding="utf-8"))
    if not isinstance(flags, dict):
        raise SystemExit(f"invalid flags file (expected object): {flags_file}")
    return flags


def rate_limit_enabled_for_service(root: Path, service_id: str, apisix_env: str) -> bool:
    flags = load_service_flags(root, service_id, apisix_env)
    enabled = flags.get("rate_limit_enabled", True)
    if not isinstance(enabled, bool):
        raise SystemExit(
            f"flags/{apisix_env}/{service_id}.json: "
            f"rate_limit_enabled must be boolean, got {enabled!r}"
        )
    return enabled


def apply_route_plugins_flags(
    payload: dict[str, Any],
    root: Path,
    route_id: str,
    apisix_env: str,
) -> dict[str, Any]:
    """Drop rate-limit plugins when the owning service has rate_limit_enabled=false."""
    service_id = payload.get("service_id")
    if not service_id or not isinstance(service_id, str):
        return payload

    enabled = rate_limit_enabled_for_service(root, service_id, apisix_env)
    plugins = payload.get("plugins")
    if not isinstance(plugins, dict):
        return payload

    if enabled:
        print(f"  rate_limit_enabled=true (env={apisix_env}, service={service_id})")
        return payload

    stripped = {name: conf for name, conf in plugins.items() if name not in RATE_LIMIT_PLUGINS}
    removed = sorted(RATE_LIMIT_PLUGINS.intersection(plugins))
    if removed:
        print(
            f"  rate_limit_enabled=false (env={apisix_env}, service={service_id}); "
            f"stripping {', '.join(removed)} from route/{route_id}"
        )
    # Always send plugins (even {}) so Admin PUT clears rate-limit-only routes.
    # Omitting the key leaves previous plugins in etcd unchanged.
    payload = dict(payload)
    payload["plugins"] = stripped
    return payload


def apply_route(
    route_id: str,
    root: Path,
    apisix_env: str,
    route_file: Path | None = None,
) -> None:
    path = route_file if route_file is not None else find_route_file(root, route_id)
    payload = json.loads(path.read_text(encoding="utf-8"))
    payload = apply_route_plugins_flags(payload, root, route_id, apisix_env)
    print(f"PUT route/{route_id}")
    code, body = admin_request("PUT", f"/apisix/admin/routes/{route_id}", payload)
    if code not in (200, 201):
        raise SystemExit(f"failed route/{route_id}: HTTP {code} {body}")
    print(f"OK: route/{route_id}")


def apply_all_routes(root: Path, apisix_env: str) -> None:
    route_dir = root / "apisix-config" / "routes"
    if not route_dir.is_dir():
        print("No routes directory found")
        return
    files = sorted(route_dir.glob("**/*.json"))
    if not files:
        print("No route files found")
        return
    for route_file in files:
        apply_route(route_file.stem, root, apisix_env, route_file=route_file)


def apply_consumer(consumer_file: Path) -> None:
    payload = resolve_env_refs(json.loads(consumer_file.read_text(encoding="utf-8")))
    username = payload.get("username")
    if not username or not isinstance(username, str):
        raise SystemExit(f"consumer file must include username string: {consumer_file}")
    print(f"PUT consumer/{username}")
    code, body = admin_request("PUT", f"/apisix/admin/consumers/{username}", payload)
    if code not in (200, 201):
        raise SystemExit(f"failed consumer/{username}: HTTP {code} {body}")
    print(f"OK: consumer/{username}")


def apply_all_consumers(root: Path) -> None:
    consumer_dir = root / "apisix-config" / "consumers"
    if not consumer_dir.is_dir():
        print("No consumers directory found")
        return
    files = sorted(consumer_dir.glob("*.json"))
    if not files:
        print("No consumer files found")
        return
    for consumer_file in files:
        apply_consumer(consumer_file)


# --------------------------------------------------------------------------
# Validation (offline): catch broken config before anything is sent to APISIX
# --------------------------------------------------------------------------

def load_json(path: Path, errors: list[str]) -> Any:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        errors.append(f"{path}: {exc}")
        return None


def enabled_plugins(root: Path) -> set[str] | None:
    """Plugin names enabled in conf/apisix/config.yaml (None if not available).

    The file is not mounted into the migrate container, so this check only
    runs from a repository checkout (developer machine / CI).
    """
    config = root / "conf" / "apisix" / "config.yaml"
    if not config.is_file():
        return None
    names: set[str] = set()
    in_block = False
    for line in config.read_text(encoding="utf-8").splitlines():
        if re.match(r"^plugins:\s*$", line):
            in_block = True
            continue
        if in_block:
            item = re.match(r"^\s+-\s+([A-Za-z0-9_-]+)", line)
            if item:
                names.add(item.group(1))
            elif line.strip() and not line.lstrip().startswith("#"):
                break
    return names or None


def desired_ids(root: Path) -> dict[str, set[str]]:
    """IDs this repository declares, per Admin API resource kind."""
    base = root / "apisix-config"
    consumers = set()
    for path in sorted((base / "consumers").glob("*.json")):
        try:
            consumers.add(json.loads(path.read_text(encoding="utf-8")).get("username") or "")
        except json.JSONDecodeError:
            pass
    rules = set()
    for path in sorted((base / "global-rules").glob("*.json")):
        try:
            rules.add(json.loads(path.read_text(encoding="utf-8")).get("id") or path.stem)
        except json.JSONDecodeError:
            rules.add(path.stem)
    return {
        "routes": {p.stem for p in (base / "routes").glob("**/*.json")},
        "services": {p.stem for p in (base / "services").glob("*.json")},
        "upstreams": {p.stem for p in (base / "upstreams").glob("*.json")},
        "consumers": consumers - {""},
        "global_rules": rules,
    }


def validate(root: Path, apisix_env: str) -> None:
    base = root / "apisix-config"
    errors: list[str] = []
    plugins_on = enabled_plugins(root)

    def check_plugins(owner: str, obj: Any) -> None:
        if plugins_on is None or not isinstance(obj, dict):
            return
        for name in (obj.get("plugins") or {}):
            if name not in plugins_on:
                errors.append(f"{owner}: plugin '{name}' is not enabled in conf/apisix/config.yaml")

    upstreams = {p.stem for p in (base / "upstreams").glob("*.json")}
    for uid in sorted(upstreams):
        load_json(base / "upstreams" / f"{uid}.json", errors)
        overlay = base / "overlays" / apisix_env / "upstreams" / f"{uid}.nodes.json"
        if not overlay.is_file():
            errors.append(f"upstream/{uid}: no nodes overlay for env={apisix_env} ({overlay})")
            continue
        nodes = (load_json(overlay, errors) or {}).get("nodes")
        if not isinstance(nodes, list) or not nodes:
            errors.append(f"{overlay}: 'nodes' must be a non-empty array")

    services = {p.stem for p in (base / "services").glob("*.json")}
    for sid in sorted(services):
        svc = load_json(base / "services" / f"{sid}.json", errors)
        if not isinstance(svc, dict):
            continue
        ref = svc.get("upstream_id")
        if ref and ref not in upstreams:
            errors.append(f"service/{sid}: unknown upstream_id '{ref}'")
        check_plugins(f"service/{sid}", svc)

    seen_ids: dict[str, Path] = {}
    seen_match: dict[tuple, str] = {}
    for path in sorted((base / "routes").glob("**/*.json")):
        rid = path.stem
        if rid in seen_ids:
            errors.append(f"route/{rid}: duplicate id in {path} and {seen_ids[rid]}")
        seen_ids[rid] = path
        route = load_json(path, errors)
        if not isinstance(route, dict):
            continue
        uris = route.get("uris") or ([route["uri"]] if route.get("uri") else [])
        if not uris:
            errors.append(f"route/{rid}: 'uri' or 'uris' is required")
        sid, uid = route.get("service_id"), route.get("upstream_id")
        if sid and sid not in services:
            errors.append(f"route/{rid}: unknown service_id '{sid}'")
        if uid and uid not in upstreams:
            errors.append(f"route/{rid}: unknown upstream_id '{uid}'")
        if not sid and not uid and "upstream" not in route:
            errors.append(f"route/{rid}: needs service_id, upstream_id or upstream")
        check_plugins(f"route/{rid}", route)
        # two routes matching the same request make routing order-dependent
        if not route.get("vars") and not route.get("priority"):
            hosts = tuple(sorted(route.get("hosts") or ([route["host"]] if route.get("host") else [])))
            for uri in uris:
                for method in route.get("methods") or ["*"]:
                    key = (uri, method, hosts)
                    if key in seen_match:
                        errors.append(
                            f"route/{rid}: {method} {uri} is already matched by route/{seen_match[key]}"
                        )
                    seen_match[key] = rid

    for path in sorted((base / "consumers").glob("*.json")):
        consumer = load_json(path, errors)
        if isinstance(consumer, dict) and not consumer.get("username"):
            errors.append(f"{path}: 'username' is required")
        check_plugins(f"consumer/{path.stem}", consumer)

    for path in sorted((base / "global-rules").glob("*.json")):
        check_plugins(f"global_rule/{path.stem}", load_json(path, errors))

    flags_dir = base / "flags" / apisix_env
    if flags_dir.is_dir():
        for path in sorted(flags_dir.glob("*.json")):
            load_json(path, errors)
            if path.stem not in services:
                errors.append(f"{path}: flags for unknown service '{path.stem}'")

    if errors:
        for item in errors:
            print(f"INVALID: {item}", file=sys.stderr)
        raise SystemExit(f"config validation failed ({len(errors)} problem(s)); nothing was applied")
    print(
        f"Config is valid (env={apisix_env}): {len(seen_ids)} routes, "
        f"{len(services)} services, {len(upstreams)} upstreams"
    )


# --------------------------------------------------------------------------
# Prune: resources that exist in APISIX but no longer in this repository
# --------------------------------------------------------------------------

# Dependents first: a service/upstream cannot be deleted while still referenced.
PRUNE_ORDER = ("routes", "services", "upstreams", "consumers", "global_rules")


def list_remote_ids(kind: str) -> set[str]:
    code, body = admin_request("GET", f"/apisix/admin/{kind}")
    if code != 200 or not isinstance(body, dict):
        raise SystemExit(f"failed to list {kind}: HTTP {code} {body}")
    ids = set()
    for item in body.get("list") or []:
        key = item.get("key") if isinstance(item, dict) else None
        if isinstance(key, str) and key:
            ids.add(key.rstrip("/").rsplit("/", 1)[-1])
    return ids


def prune(root: Path, mode: str) -> None:
    """Handle resources left in etcd after their file was removed from git.

    PUT-only migrations never remove anything, so a route deleted from the
    repository would otherwise stay live forever.

    mode: "off"    - skip
          "report" - list orphans, change nothing (default)
          "delete" - delete orphans
    """
    if mode == "off":
        return
    if mode not in ("report", "delete"):
        raise SystemExit(f"MIGRATE_PRUNE must be off|report|delete, got {mode!r}")

    wanted = desired_ids(root)
    orphans = {kind: sorted(list_remote_ids(kind) - wanted[kind]) for kind in PRUNE_ORDER}
    total = sum(len(v) for v in orphans.values())
    if not total:
        print("Prune: APISIX has no resources outside this repository")
        return

    for kind in PRUNE_ORDER:
        for rid in orphans[kind]:
            if mode == "report":
                print(f"ORPHAN {kind}/{rid} (not in repository; MIGRATE_PRUNE=delete removes it)")
                continue
            print(f"DELETE {kind}/{rid}")
            code, body = admin_request("DELETE", f"/apisix/admin/{kind}/{rid}")
            if code not in (200, 404):
                raise SystemExit(f"failed to delete {kind}/{rid}: HTTP {code} {body}")
    verb = "deleted" if mode == "delete" else "found"
    print(f"Prune: {total} orphaned resource(s) {verb}")


def migrate(root: Path) -> None:
    apisix_env = env("APISIX_ENV", "local")
    print(f"Starting migrations (APISIX_ENV={apisix_env})")
    validate(root, apisix_env)
    wait_for_admin()
    apply_all_plugin_metadata(root)
    apply_all_global_rules(root)
    apply_all_upstreams(root, apisix_env)
    apply_all_consumers(root)
    apply_all_services(root)
    apply_all_routes(root, apisix_env)
    prune(root, os.environ.get("MIGRATE_PRUNE") or "report")
    print("Migrations finished")


def main(argv: list[str]) -> None:
    root = Path(__file__).resolve().parents[2]
    if len(argv) == 1 or argv[1] == "migrate":
        migrate(root)
        return
    if argv[1] == "validate":
        validate(root, env("APISIX_ENV", "local"))
        return
    if argv[1] == "prune":
        wait_for_admin(retries=5, sleep_s=1)
        prune(root, argv[2] if len(argv) > 2 else (os.environ.get("MIGRATE_PRUNE") or "report"))
        return
    if argv[1] == "apply-upstream":
        if len(argv) < 3:
            raise SystemExit("usage: apisix_config.py apply-upstream <id>")
        wait_for_admin(retries=5, sleep_s=1)
        apply_upstream(argv[2], root, env("APISIX_ENV", "local"))
        return
    if argv[1] == "apply-service":
        if len(argv) < 3:
            raise SystemExit("usage: apisix_config.py apply-service <id>")
        wait_for_admin(retries=5, sleep_s=1)
        apply_service(argv[2], root)
        return
    if argv[1] == "apply-route":
        if len(argv) < 3:
            raise SystemExit("usage: apisix_config.py apply-route <id>")
        wait_for_admin(retries=5, sleep_s=1)
        apply_route(argv[2], root, env("APISIX_ENV", "local"))
        return
    if argv[1] == "apply-consumer":
        if len(argv) < 3:
            raise SystemExit("usage: apisix_config.py apply-consumer <file-stem>")
        wait_for_admin(retries=5, sleep_s=1)
        consumer_file = root / "apisix-config" / "consumers" / f"{argv[2]}.json"
        if not consumer_file.is_file():
            raise SystemExit(f"consumer not found: {consumer_file}")
        apply_consumer(consumer_file)
        return
    if argv[1] == "apply-global-rule":
        if len(argv) < 3:
            raise SystemExit("usage: apisix_config.py apply-global-rule <file-stem>")
        wait_for_admin(retries=5, sleep_s=1)
        rule_file = root / "apisix-config" / "global-rules" / f"{argv[2]}.json"
        if not rule_file.is_file():
            raise SystemExit(f"global rule not found: {rule_file}")
        apply_global_rule(rule_file)
        return
    raise SystemExit(f"unknown command: {argv[1]}")


if __name__ == "__main__":
    main(sys.argv)
