#!/usr/bin/env python3
"""Convert APISIX OpenAPI route export into declarative route JSON files."""

from __future__ import annotations

import argparse
import json
import re
from collections import defaultdict
from copy import deepcopy
from pathlib import Path
from typing import Any

HTTP_METHODS = frozenset({"get", "post", "put", "delete", "patch", "head", "options"})
METHOD_SUFFIX_RE = re.compile(r"(GET|POST|PUT|DELETE|PATCH|HEAD|OPTIONS)$")
REPEAT_URI_RE = re.compile(r"-APISIX-REPEAT-URI-\d+$")
JWT_PLUGINS = frozenset({"jwt-auth", "jwt-header-injector"})
SERVICES_WITH_JWT = frozenset(
    {
        "auth-private-mobile-service",
        "auth-private-web-service",
        "user-account-private-service",
        "user-contacts-private-service",
        "user-blocked-private-service",
        "user-blocked-private-grpc-service",
        "user-notification-private-service",
        "user-notification-private-grpc-service",
        "file-manager-private-service",
        "story-private-service",
        "geo-location-private-service",
        "signal-private-service",
        "app-version-client-service",
        "group-private-service",
    }
)

# Recovered URIs for OpenAPI REPEAT / collapsed {params} paths.
URI_OVERRIDES: dict[str, str] = {
    "file-manager-downloads-route": "/api/file-manager/v1/files/*/download",
    "file-manager-upload-preview-route": "/api/file-manager/v1/files/*/preview/upload-url",
    "file-manager-upload-preview-confirm-route": "/api/file-manager/v1/files/*/preview/confirm",
    "file-manager-download-preview-route": "/api/file-manager/v1/files/*/preview/download",
    "file-manager-upload-completed-route": "/api/file-manager/v1/uploads/*/complete",
    "file-manager-upload-cancel-route": "/api/file-manager/v1/uploads/*",
    "file-manager-uploads-refresh-url-route": "/api/file-manager/v1/uploads/*/parts/*/url",
    "file-manager-upload-status-route": "/api/file-manager/v1/uploads/*",
    "story-like-route": "/api/stories/v1/*/like",
    "story-view-route": "/api/stories/v1/*/view",
    "story-stats-route": "/api/stories/v1/*/stats",
    "story-viewers-route": "/api/stories/v1/*/viewers",
    "story-delete-route": "/api/stories/v1/*",
    "user-account-get-profile-displayname-byid-route": "/api/user-account/v1/profile/*/display-name",
    "app-version-inactivate-admin-releases-route": "/api/app-version/v1/releases/*/inactivate",
    "app-version-byid-admin-releases-route": "/api/app-version/v1/releases/*",
    "app-version-releases-route": "/api/app-version/v1/releases",
    "user-account-update-privacy-settings-route": "/api/user-account/v1/privacy",
    "user-account-update-notification-service-route": "/api/user-account/v1/notifications",
    "socket-gateway-websocket-route": "/socket.io/*",
}


def clean_uri(path_key: str) -> str:
    uri = REPEAT_URI_RE.sub("", path_key)
    uri = uri.replace("{params}", "*")
    uri = re.sub(r"\{[^}]+\}", "*", uri)
    return uri


def route_name_from_operation_id(operation_id: str) -> str:
    name = METHOD_SUFFIX_RE.sub("", operation_id)
    if name.endswith("-grpc"):
        return name
    # Normalize odd grpc suffix: "...-route-grpc" stays; "...-route-grpcPOST" already stripped
    if name.endswith("-grpc"):
        pass
    # Fix: user-push-notification-update-route-grpc (suffix was POST after grpc)
    return name.rstrip("-") if name.endswith("-") else name


def folder_for(name: str, uri: str, service_id: str | None) -> str:
    if name.startswith("socket") or uri.startswith("/socket.io"):
        return "socket"
    if name.startswith("app-version") or uri.startswith("/api/app-version"):
        return "app-version"
    if name.startswith("auth-") or uri.startswith("/api/auth"):
        return "auth"
    if name.startswith("user-account") or uri.startswith("/api/user-account"):
        return "user-account"
    if name.startswith("user-contacts") or uri.startswith("/api/contacts"):
        return "user-contacts"
    if "blocked" in name or "user-report" in name or uri.startswith("/api/blocked") or uri.startswith(
        "/api/reports"
    ) or uri.startswith("/blocked."):
        return "user-blocked"
    if "notification" in name or uri.startswith("/api/notifications") or uri.startswith("/notification."):
        return "notification"
    if name.startswith("file-manager") or uri.startswith("/api/file-manager"):
        return "file-manager"
    if name.startswith("story") or uri.startswith("/api/stories"):
        return "story"
    if "geo" in name or uri.startswith("/api/geo"):
        return "geo"
    if name.startswith("signal") or uri.startswith("/api/signal"):
        return "signal"
    if name.startswith("group") or uri.startswith("/group."):
        return "group"
    if service_id and service_id.startswith("auth-"):
        return "auth"
    return "misc"


def resolve_service_id(name: str, uri: str, plugins: dict[str, Any], upstream_name: str) -> str | None:
    if uri.startswith("/socket.io") or name.startswith("socket") or name == "websocket-route":
        return None  # upstream_id only

    if uri.startswith("/api/app-version") or name.startswith("app-version"):
        if "jwt-auth" in plugins or "client" in name:
            return "app-version-client-service"
        return "app-version-admin-service"

    if uri.startswith("/api/auth") or name.startswith("auth-"):
        is_public = name.startswith("auth-public") or "jwt-auth" not in plugins
        is_web = "-web-" in name or name.endswith("-web-route") or "/web/" in uri
        is_mobile = "-mobile-" in name
        if is_public:
            if is_web:
                return "auth-public-web-service"
            if is_mobile:
                return "auth-public-mobile-service"
            # refresh-token and other public without platform hint
            return "auth-public-mobile-service"
        if is_web:
            return "auth-private-web-service"
        return "auth-private-mobile-service"

    if uri.startswith("/api/user-account") or name.startswith("user-account"):
        return "user-account-private-service"
    if uri.startswith("/api/contacts") or name.startswith("user-contacts"):
        return "user-contacts-private-service"
    if uri.startswith("/api/file-manager") or name.startswith("file-manager"):
        return "file-manager-private-service"
    if uri.startswith("/api/stories") or name.startswith("story"):
        return "story-private-service"
    if uri.startswith("/api/geo") or "geo" in name:
        return "geo-location-private-service"
    if uri.startswith("/api/signal") or name.startswith("signal"):
        return "signal-private-service"
    if uri.startswith("/group.") or name.startswith("group"):
        return "group-private-service"

    if uri.startswith("/notification.") or (
        "notification" in name and "grpc" in name
    ):
        return "user-notification-private-grpc-service"
    if uri.startswith("/api/notifications") or name.startswith("user-push-notification"):
        return "user-notification-private-service"

    if uri.startswith("/blocked.") or (
        ("blocked" in name or "user-report" in name or "user-unblock" in name) and "grpc" in name
    ):
        return "user-blocked-private-grpc-service"
    if (
        uri.startswith("/api/blocked")
        or uri.startswith("/api/reports")
        or "blocked" in name
        or "user-report" in name
        or "user-unblock" in name
    ):
        return "user-blocked-private-service"

    # fallback by upstream name
    mapping = {
        "auth-service-upstream": "auth-public-mobile-service",
        "user-account-service-upstream": "user-account-private-service",
        "user-contacts-service-upstream": "user-contacts-private-service",
        "user-blocked-service-upstream": "user-blocked-private-service",
        "user-blocked-service-grpc-upstream": "user-blocked-private-grpc-service",
        "user-notification-service-upstream": "user-notification-private-service",
        "user-notification-service-upstream(GRPC)": "user-notification-private-grpc-service",
        "file-manager-service-upstream": "file-manager-private-service",
        "story-service-upstream": "story-private-service",
        "geo-location-service-upstream": "geo-location-private-service",
        "signal-service-upstream": "signal-private-service",
        "app-version-service-upstream": "app-version-admin-service",
        "group-messaging-service": "group-private-service",
    }
    return mapping.get(upstream_name)


def normalize_plugins(plugins: dict[str, Any], service_id: str | None) -> dict[str, Any]:
    out: dict[str, Any] = deepcopy(plugins or {})

    # consumer-restriction whitelist rename
    cr = out.get("consumer-restriction")
    if isinstance(cr, dict):
        wl = cr.get("whitelist")
        if isinstance(wl, list):
            cr["whitelist"] = ["jwtAnon" if x == "anonJwtToken" else x for x in wl]

    # QR anon routes need jwt-auth on the route (public service has none)
    if isinstance(cr, dict) and "jwt-auth" not in out:
        out["jwt-auth"] = {}

    # redis host / password → env refs; drop export noise
    for _pname, conf in list(out.items()):
        if not isinstance(conf, dict):
            continue
        if conf.get("redis_host") and not str(conf["redis_host"]).startswith("$ENV://"):
            conf["redis_host"] = "$ENV://REDIS_HOST"
        if "redis_password" in conf and conf["redis_password"] is not None:
            if not str(conf["redis_password"]).startswith("$ENV://"):
                conf["redis_password"] = "$ENV://REDIS_PASSWORD"
        conf.pop("_meta", None)

    if service_id in SERVICES_WITH_JWT:
        for key in JWT_PLUGINS:
            out.pop(key, None)

    # response-rewrite is owned by app-version-admin-service
    if service_id == "app-version-admin-service":
        out.pop("response-rewrite", None)

    return out


def build_route(
    path_key: str,
    method: str,
    op: dict[str, Any],
) -> dict[str, Any]:
    operation_id = op.get("operationId") or f"unnamed-{method}"
    name = route_name_from_operation_id(operation_id)
    # Special-case socket naming
    if name == "websocket-route":
        name = "socket-gateway-websocket-route"

    plugins_raw = op.get("x-apisix-plugins") or {}
    upstream = op.get("x-apisix-upstream") or {}
    upstream_name = upstream.get("name") or ""

    uri = URI_OVERRIDES.get(name) or clean_uri(path_key)
    service_id = resolve_service_id(name, uri, plugins_raw, upstream_name)
    plugins = normalize_plugins(plugins_raw, service_id)

    route: dict[str, Any] = {
        "uri": uri,
        "name": name,
        "desc": (op.get("summary") or name).strip(),
        "methods": [method.upper()],
    }

    if uri.startswith("/socket.io") or name.startswith("socket"):
        route["plugins"] = {
            "jwt-auth": {
                "cookie": "accessToken",
                "store_in_ctx": True,
            },
            "jwt-header-injector": {},
        }
        route["upstream_id"] = "socket-gateway-service-upstream"
        route["enable_websocket"] = True
        route["status"] = int(op.get("x-apisix-status") or 1)
        return route

    if plugins:
        route["plugins"] = plugins

    if service_id:
        route["service_id"] = service_id

    if op.get("x-apisix-enable_websocket") is True:
        route["enable_websocket"] = True

    route["status"] = int(op.get("x-apisix-status") or 1)
    return route


def merge_socket_routes(routes: list[dict[str, Any]]) -> list[dict[str, Any]]:
    socket = [r for r in routes if r.get("name") == "socket-gateway-websocket-route"]
    others = [r for r in routes if r.get("name") != "socket-gateway-websocket-route"]
    if not socket:
        return routes
    methods: list[str] = []
    for r in socket:
        for m in r.get("methods") or []:
            if m not in methods:
                methods.append(m)
    merged = dict(socket[0])
    merged["methods"] = methods or ["GET", "POST"]
    merged["uri"] = "/socket.io/*"
    merged["enable_websocket"] = True
    merged["upstream_id"] = "socket-gateway-service-upstream"
    merged.pop("service_id", None)
    merged["plugins"] = {
        "jwt-auth": {
            "cookie": "accessToken",
            "store_in_ctx": True,
        },
        "jwt-header-injector": {},
    }
    merged["desc"] = "WebSocket route for socket-gateway service"
    merged["status"] = 1
    return others + [merged]


def merge_same_name_routes(routes: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """Merge GET+POST (etc.) that share the same route name into one methods list."""
    by_name: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for r in routes:
        by_name[r["name"]].append(r)

    out: list[dict[str, Any]] = []
    for name, group in by_name.items():
        if len(group) == 1:
            out.append(group[0])
            continue
        methods: list[str] = []
        for r in group:
            for m in r.get("methods") or []:
                if m not in methods:
                    methods.append(m)
        merged = dict(group[0])
        merged["methods"] = methods
        # Prefer identical URI; keep first if somehow different
        out.append(merged)
    return out


def disambiguate_names(routes: list[dict[str, Any]]) -> list[dict[str, Any]]:
    counts: dict[str, int] = defaultdict(int)
    for r in routes:
        counts[r["name"]] += 1
    collisions = {n for n, c in counts.items() if c > 1}
    if not collisions:
        return routes

    seen: dict[str, int] = defaultdict(int)
    out = []
    for r in routes:
        name = r["name"]
        if name in collisions:
            method = (r.get("methods") or ["GET"])[0].lower()
            new_name = f"{name}-{method}"
            r = dict(r)
            r["name"] = new_name
        out.append(r)
        seen[r["name"]] += 1
    return out


def convert(openapi: dict[str, Any]) -> list[dict[str, Any]]:
    routes: list[dict[str, Any]] = []
    for path_key, item in (openapi.get("paths") or {}).items():
        if not isinstance(item, dict):
            continue
        for method, op in item.items():
            if method.lower() not in HTTP_METHODS or not isinstance(op, dict):
                continue
            routes.append(build_route(path_key, method, op))
    routes = merge_socket_routes(routes)
    routes = merge_same_name_routes(routes)
    routes = disambiguate_names(routes)
    return routes


def write_routes(routes: list[dict[str, Any]], routes_root: Path) -> dict[str, int]:
    counts: dict[str, int] = defaultdict(int)
    for route in routes:
        folder = folder_for(route["name"], route["uri"], route.get("service_id"))
        dest_dir = routes_root / folder
        dest_dir.mkdir(parents=True, exist_ok=True)
        dest = dest_dir / f"{route['name']}.json"
        # Ensure name matches filename stem
        payload = {k: route[k] for k in route}
        dest.write_text(json.dumps(payload, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
        counts[folder] += 1
    return dict(sorted(counts.items()))


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--openapi",
        type=Path,
        default=Path("apisix-config/_import/routes-export.openapi.json"),
    )
    parser.add_argument(
        "--routes-root",
        type=Path,
        default=Path("apisix-config/routes"),
    )
    args = parser.parse_args()
    openapi = json.loads(args.openapi.read_text(encoding="utf-8"))
    routes = convert(openapi)
    counts = write_routes(routes, args.routes_root)
    total = sum(counts.values())
    print(f"Wrote {total} routes:")
    for folder, count in counts.items():
        print(f"  {folder}: {count}")


if __name__ == "__main__":
    main()
