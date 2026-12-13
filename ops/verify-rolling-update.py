#!/usr/bin/env python3
"""Measure HTTP requests while a GitHub Actions deployment rolls out."""

import json
import subprocess
import sys
import threading
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from datetime import UTC, datetime
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.parse import urlsplit
from urllib.request import urlopen


def deployed_version(base_url: str) -> tuple[str, str]:
    with urlopen(f"{base_url}/info", timeout=10) as response:  # noqa: S310
        info = json.load(response)
        return info["git_sha"], info["version"]


def sample_requests(url: str, stop: threading.Event) -> Counter[str]:
    counts: Counter[str] = Counter()
    while not stop.is_set():
        try:
            with urlopen(url, timeout=5) as response:  # noqa: S310
                response.read()
                counts[f"HTTP {response.status}"] += 1
        except HTTPError as error:
            counts[f"HTTP {error.code}"] += 1
            error.close()
        except (URLError, TimeoutError, OSError) as error:
            counts[f"transport: {type(error).__name__}"] += 1
        stop.wait(1)
    return counts


def main() -> int:
    if len(sys.argv) != 5:
        print("Usage: verify-rolling-update.py BASE_URL DIGEST COMMIT VERSION", file=sys.stderr)
        return 2

    base_url = sys.argv[1].rstrip("/")
    address = urlsplit(base_url)
    if address.scheme not in {"http", "https"} or not address.hostname:
        print("BASE_URL must be an HTTP or HTTPS URL.", file=sys.stderr)
        return 2

    try:
        before = deployed_version(base_url)
    except (URLError, TimeoutError, OSError) as error:
        print(f"Deployment preflight failed: {error}", file=sys.stderr)
        return 1
    print(f"Starting load at {datetime.now(UTC).isoformat()}", flush=True)
    stop = threading.Event()
    with ThreadPoolExecutor(max_workers=2) as workers:
        samples = [workers.submit(sample_requests, f"{base_url}/api/items", stop) for _ in range(2)]
        try:
            stop.wait(5)
            script = Path(__file__).resolve().with_name("rollout-ssm.sh")
            deployment = subprocess.run(  # noqa: S603
                ["/bin/bash", str(script), "deploy", *sys.argv[2:]], check=False
            )
            stop.wait(5)
        finally:
            stop.set()
        counts: Counter[str] = Counter()
        for sample in samples:
            counts.update(sample.result())

    total = counts.total()
    failed = total - counts["HTTP 200"]
    print(
        json.dumps(
            {"ended_at": datetime.now(UTC).isoformat(), "total": total, "failed": failed, "results": counts},
            sort_keys=True,
        )
    )
    if deployment.returncode:
        return deployment.returncode
    after = deployed_version(base_url)
    print(f"Before: {before[0]} {before[1]}\nAfter:  {after[0]} {after[1]}")
    if not total or failed:
        return 1
    if before == after:
        print("The deployment did not change the live version.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
