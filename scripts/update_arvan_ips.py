#!/usr/bin/env python3
"""Keep the ArvanCloud edge ranges in conf/apisix/config.yaml up to date.

APISIX only trusts the `ar-real-ip` header from the CIDRs listed under
`nginx_config.http.real_ip_from`. When ArvanCloud adds edge ranges that are
missing there, every user behind those edges is seen with the edge IP, and
IP-keyed rate limits (OTP, login) start blocking unrelated users.

Usage:
    python3 scripts/update_arvan_ips.py            # rewrite config.yaml
    python3 scripts/update_arvan_ips.py --check    # exit 1 if out of date (CI / cron)
    python3 scripts/update_arvan_ips.py --source ips.txt

After a change, reload the gateway:
    docker compose exec apisix apisix reload
"""

from __future__ import annotations

import argparse
import ipaddress
import sys
import urllib.request
from pathlib import Path

DEFAULT_SOURCE = "https://www.arvancloud.ir/en/ips.txt"
BEGIN = "# BEGIN ARVANCLOUD IPS"
END = "# END ARVANCLOUD IPS"
# A broken or hijacked list must not silently widen or empty the trust list.
MIN_ENTRIES = 5
MIN_PREFIX_V4 = 16


def fetch(source: str) -> str:
    if source.startswith(("http://", "https://")):
        if not source.startswith("https://"):
            raise SystemExit("refusing to fetch the trust list over plain http")
        with urllib.request.urlopen(source, timeout=20) as resp:
            return resp.read().decode("utf-8")
    return Path(source).read_text(encoding="utf-8")


def parse(text: str) -> list[str]:
    networks = []
    for raw in text.splitlines():
        line = raw.split("#", 1)[0].strip()
        if not line:
            continue
        try:
            net = ipaddress.ip_network(line, strict=True)
        except ValueError as exc:
            raise SystemExit(f"invalid CIDR in source: {line!r} ({exc})") from None
        if net.version == 6:
            # enable_ipv6 is false in config.yaml
            continue
        if net.prefixlen < MIN_PREFIX_V4 or not net.is_global:
            raise SystemExit(f"refusing suspicious range from source: {net}")
        networks.append(net)
    if len(networks) < MIN_ENTRIES:
        raise SystemExit(
            f"source returned only {len(networks)} ranges (< {MIN_ENTRIES}); refusing to apply"
        )
    unique = sorted(set(networks), key=lambda n: (int(n.network_address), n.prefixlen))
    return [str(n) for n in unique]


def split_block(lines: list[str]) -> tuple[int, int, str]:
    begin = [i for i, line in enumerate(lines) if line.strip().startswith(BEGIN)]
    end = [i for i, line in enumerate(lines) if line.strip().startswith(END)]
    if len(begin) != 1 or len(end) != 1 or begin[0] >= end[0]:
        raise SystemExit(f"markers '{BEGIN}' / '{END}' not found exactly once in config")
    indent = lines[begin[0]][: len(lines[begin[0]]) - len(lines[begin[0]].lstrip())]
    return begin[0], end[0], indent


def current_entries(lines: list[str], begin: int, end: int) -> list[str]:
    entries = []
    for line in lines[begin + 1 : end]:
        item = line.strip()
        if item.startswith("- "):
            entries.append(item[2:].strip().strip("\"'"))
    return entries


def main() -> int:
    root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--source", default=DEFAULT_SOURCE, help="URL or file with one CIDR per line")
    parser.add_argument("--config", default=str(root / "conf" / "apisix" / "config.yaml"))
    parser.add_argument("--check", action="store_true", help="do not write; exit 1 when out of date")
    args = parser.parse_args()

    wanted = parse(fetch(args.source))

    config = Path(args.config)
    lines = config.read_text(encoding="utf-8").splitlines(keepends=True)
    begin, end, indent = split_block(lines)
    have = current_entries(lines, begin, end)

    added = sorted(set(wanted) - set(have))
    removed = sorted(set(have) - set(wanted))
    if not added and not removed:
        print(f"ArvanCloud ranges are up to date ({len(have)} entries)")
        return 0

    for cidr in added:
        print(f"+ {cidr}")
    for cidr in removed:
        print(f"- {cidr}")

    if args.check:
        print("ArvanCloud ranges are OUT OF DATE; run scripts/update_arvan_ips.py", file=sys.stderr)
        return 1

    block = [f"{indent}- {cidr}\n" for cidr in wanted]
    config.write_text("".join(lines[: begin + 1] + block + lines[end:]), encoding="utf-8")
    print(f"updated {config} ({len(wanted)} entries); reload APISIX to apply")
    return 0


if __name__ == "__main__":
    sys.exit(main())
