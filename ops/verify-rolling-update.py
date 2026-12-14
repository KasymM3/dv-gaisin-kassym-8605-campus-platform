#!/usr/bin/env python3
"""Measure HTTP requests while a GitHub Actions deployment rolls out."""

import json
import subprocess
import sys
import threading
import time
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from datetime import UTC, datetime
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.parse import urlsplit
from urllib.request import urlopen

REQUEST_WORKERS = 5
MINIMUM_SAMPLE_SECONDS = 120


def deployed_version(base_url: str) -> tuple[str, str]:
    with urlopen(f"{base_url}/info", timeout=10) as response:  # noqa: S310
        info = json.load(response)
        return info["git_sha"], info["version"]


def sample_requests(url: str, stop: threading.Event) -> tuple[Counter[str], list[float]]:
    latencies: list[float] = []
    counts: Counter[str] = Counter()
    while not stop.is_set():
        started = time.monotonic()
        try:
            with urlopen(url, timeout=10) as response:  # noqa: S310
                response.read()
                counts[f"HTTP {response.status}"] += 1
                latencies.append((time.monotonic() - started) * 1000)
        except HTTPError as error:
            counts[f"HTTP {error.code}"] += 1
            error.close()
        except (URLError, TimeoutError, OSError) as error:
            counts[f"transport: {type(error).__name__}"] += 1
        stop.wait(1)
    return counts, latencies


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
    started = time.monotonic()
    with ThreadPoolExecutor(max_workers=REQUEST_WORKERS) as workers:
        samples = [workers.submit(sample_requests, f"{base_url}/api/items", stop) for _ in range(REQUEST_WORKERS)]
        try:
            stop.wait(5)
            script = Path(__file__).resolve().with_name("rollout-ssm.sh")
            deployment = subprocess.run(  # noqa: S603
                ["/bin/bash", str(script), "deploy", *sys.argv[2:]], check=False
            )
            stop.wait(max(5, MINIMUM_SAMPLE_SECONDS - (time.monotonic() - started)))
        finally:
            stop.set()
        counts: Counter[str] = Counter()
        latencies = []
        for sample in samples:
            sample_counts, sample_latencies = sample.result()
            counts.update(sample_counts)
            latencies.extend(sample_latencies)

    total = counts.total()
    failed = total - counts["HTTP 200"]
    latencies.sort()
    p95_ms = round(latencies[(len(latencies) * 95 + 99) // 100 - 1], 1) if latencies else None
    print(
        json.dumps(
            {
                "ended_at": datetime.now(UTC).isoformat(),
                "total": total,
                "duration_s": round(time.monotonic() - started, 1),
                "workers": REQUEST_WORKERS,
                "failed": failed,
                "results": counts,
                "p95_success_ms": p95_ms,
            },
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
