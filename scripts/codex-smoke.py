#!/usr/bin/env python3
"""Bounded Codex smoke helper. Never prints payload, path, email, or values."""
from __future__ import annotations

import json
import os
import select
import subprocess
import sys
import time
from typing import Any

METHODS = ("initialize", "initialized", "account/read", "account/rateLimits/read")
INIT_TIMEOUT = 5.0
READ_TIMEOUT = 10.0


def fail(classification: str, result: str, extra: dict[str, Any] | None = None, code: int = 1) -> None:
    emit(result=result, classification=classification, extra=extra)
    raise SystemExit(code)


def emit(*, result: str, classification: str, extra: dict[str, Any] | None = None) -> None:
    extra = extra or {}
    lines = [
        "# UsageInk real Codex smoke",
        "Status: PREPARED",
        "Release Ready: no",
        f"result: {result}",
        f"classification: {classification}",
        f"source: {os.environ.get('USAGEINK_SMOKE_SOURCE', 'unknown')}",
        f"codex_version: {extra.get('codex_version', 'unverified')}",
        f"probe: {extra.get('probe', 'unverified')}",
        f"schema: {extra.get('schema', 'unverified')}",
        "methods:",
    ]
    methods = extra.get("methods") or {name: "absent" for name in METHODS}
    for name in METHODS:
        lines.append(f"- {name}: {methods.get(name, 'absent')}")
    lines.append("fields:")
    fields = extra.get("fields") or {}
    for key in (
        "initialize.result",
        "account.account",
        "account.requiresOpenaiAuth",
        "rateLimits.rateLimitsByLimitId",
        "rateLimits.rateLimitsByLimitId.codex",
        "rateLimits.rateLimits",
        "windows.primary",
        "windows.secondary",
    ):
        lines.append(f"- {key}: {fields.get(key, 'absent')}")
    sys.stdout.write("\n".join(lines) + "\n")
    sys.stdout.flush()


def parse_version(raw: str) -> str | None:
    tokens = raw.strip().split()
    if not tokens:
        return None
    candidate = tokens[1] if len(tokens) >= 2 and tokens[0] == "codex-cli" else tokens[0]
    core = candidate.split("-", 1)[0]
    parts = core.split(".")
    if len(parts) < 3:
        return None
    try:
        major, minor, patch = (int(parts[0]), int(parts[1]), int(parts[2]))
    except ValueError:
        return None
    return f"{major}.{minor}.{patch}"


def version_too_old(version: str) -> bool:
    major, minor, patch = (int(part) for part in version.split("."))
    return (major, minor, patch) < (0, 147, 0)


def is_object(value: Any) -> bool:
    return isinstance(value, dict)


def is_null(value: Any) -> bool:
    return value is None


def classify_account(result: Any) -> tuple[str, dict[str, str]]:
    fields = {
        "account.account": "absent",
        "account.requiresOpenaiAuth": "absent",
    }
    if not is_object(result):
        return "schemaInvalid", fields
    if "requiresOpenaiAuth" in result:
        fields["account.requiresOpenaiAuth"] = (
            "present" if isinstance(result.get("requiresOpenaiAuth"), bool) else "invalid"
        )
        if fields["account.requiresOpenaiAuth"] == "invalid":
            return "schemaInvalid", fields
    if "account" not in result:
        return "authRequired", fields
    account = result.get("account")
    if is_null(account):
        fields["account.account"] = "null"
        return "authRequired", fields
    if not is_object(account):
        fields["account.account"] = "invalid"
        return "schemaInvalid", fields
    fields["account.account"] = "present"
    return "pass", fields


def classify_window(raw: Any) -> str:
    if raw is None:
        return "null"
    if not is_object(raw):
        return "invalid"
    used = raw.get("usedPercent")
    duration = raw.get("windowDurationMins")
    resets = raw.get("resetsAt")
    if isinstance(used, bool) or not isinstance(used, (int, float)):
        return "invalid"
    if not (0 <= float(used) <= 100):
        return "invalid"
    if isinstance(duration, bool) or not isinstance(duration, int) or duration <= 0:
        return "invalid"
    if isinstance(resets, bool) or not isinstance(resets, int):
        return "invalid"
    from datetime import datetime, timezone
    try:
        year = datetime.fromtimestamp(resets, tz=timezone.utc).year
    except (OverflowError, OSError, ValueError):
        return "invalid"
    if year < 1 or year > 9999:
        return "invalid"
    return "present"


def classify_windows(result: Any) -> tuple[str, dict[str, str]]:
    fields = {
        "rateLimits.rateLimitsByLimitId": "absent",
        "rateLimits.rateLimitsByLimitId.codex": "absent",
        "rateLimits.rateLimits": "absent",
        "windows.primary": "absent",
        "windows.secondary": "absent",
    }
    if not is_object(result):
        return "schemaInvalid", fields
    snapshot = None
    if "rateLimitsByLimitId" in result:
        mapped = result.get("rateLimitsByLimitId")
        if is_null(mapped):
            fields["rateLimits.rateLimitsByLimitId"] = "null"
        elif not is_object(mapped):
            fields["rateLimits.rateLimitsByLimitId"] = "invalid"
            return "schemaInvalid", fields
        else:
            fields["rateLimits.rateLimitsByLimitId"] = "present"
            if "codex" in mapped:
                value = mapped.get("codex")
                if is_null(value):
                    fields["rateLimits.rateLimitsByLimitId.codex"] = "null"
                    return "schemaInvalid", fields
                if not is_object(value):
                    fields["rateLimits.rateLimitsByLimitId.codex"] = "invalid"
                    return "schemaInvalid", fields
                fields["rateLimits.rateLimitsByLimitId.codex"] = "present"
                snapshot = value
    if snapshot is None:
        if "rateLimits" not in result:
            return "schemaInvalid", fields
        top = result.get("rateLimits")
        if is_null(top):
            fields["rateLimits.rateLimits"] = "null"
            return "schemaInvalid", fields
        if not is_object(top):
            fields["rateLimits.rateLimits"] = "invalid"
            return "schemaInvalid", fields
        fields["rateLimits.rateLimits"] = "present"
        snapshot = top
    if "limitId" in snapshot and snapshot.get("limitId") is not None:
        if snapshot.get("limitId") != "codex":
            return "schemaInvalid", fields
    fields["windows.primary"] = classify_window(snapshot.get("primary")) if "primary" in snapshot else "absent"
    fields["windows.secondary"] = (
        classify_window(snapshot.get("secondary")) if "secondary" in snapshot else "absent"
    )
    if fields["windows.primary"] == "invalid" or fields["windows.secondary"] == "invalid":
        return "schemaInvalid", fields
    return "pass", fields


def send(proc: subprocess.Popen[bytes], payload: dict[str, Any]) -> None:
    assert proc.stdin is not None
    proc.stdin.write(json.dumps(payload, separators=(",", ":")).encode() + b"\n")
    proc.stdin.flush()


def read_message(proc: subprocess.Popen[bytes], timeout: float) -> dict[str, Any] | None:
    assert proc.stdout is not None
    deadline = time.monotonic() + timeout
    buf = b""
    while time.monotonic() < deadline:
        remaining = max(0.0, deadline - time.monotonic())
        ready, _, _ = select.select([proc.stdout.fileno()], [], [], remaining)
        if not ready:
            return None
        chunk = os.read(proc.stdout.fileno(), 1)
        if chunk == b"":
            return None
        buf += chunk
        if chunk == b"\n":
            line = buf.strip()
            buf = b""
            if not line:
                continue
            try:
                message = json.loads(line.decode())
            except (json.JSONDecodeError, UnicodeDecodeError):
                return {"_invalid": True}
            if not isinstance(message, dict):
                return {"_invalid": True}
            if "id" not in message:
                continue
            return message
    return None


def run(executable: str) -> None:
    extra: dict[str, Any] = {
        "methods": {name: "absent" for name in METHODS},
        "fields": {},
        "probe": "unverified",
        "schema": "unverified",
    }
    try:
        version_proc = subprocess.run(
            [executable, "--version"],
            check=False,
            capture_output=True,
            text=True,
            timeout=5,
        )
    except OSError:
        fail("transportStart", "failed", extra, 1)
    except subprocess.TimeoutExpired:
        fail("timeout", "failed", extra, 1)
    version = parse_version(version_proc.stdout or "")
    if version is None:
        fail("versionTooOld", "failed", extra, 1)
    extra["codex_version"] = version
    if version_too_old(version):
        fail("versionTooOld", "failed", extra, 1)

    try:
        proc = subprocess.Popen(
            [executable, "app-server", "--stdio"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            bufsize=0,
        )
    except OSError:
        fail("transportStart", "failed", extra, 1)
    assert proc.stdin is not None
    assert proc.stdout is not None
    try:
        extra["methods"]["initialize"] = "sent"
        send(
            proc,
            {
                "method": "initialize",
                "id": 1,
                "params": {
                    "clientInfo": {
                        "name": "usageink",
                        "title": "UsageInk",
                        "version": os.environ.get("USAGEINK_APP_VERSION", "0.1.0"),
                    }
                },
            },
        )
        message = read_message(proc, INIT_TIMEOUT)
        if message is None:
            fail("timeout", "failed", extra, 1)
        if message.get("_invalid"):
            fail("invalidJSON", "failed", extra, 1)
        if message.get("id") != 1 or "result" not in message:
            extra["probe"] = "fail"
            extra["schema"] = "fail"
            fail("schemaInvalid", "failed", extra, 1)
        if not is_object(message.get("result")):
            extra["fields"]["initialize.result"] = "invalid"
            extra["probe"] = "fail"
            extra["schema"] = "fail"
            fail("schemaInvalid", "failed", extra, 1)
        extra["methods"]["initialize"] = "present"
        extra["fields"]["initialize.result"] = "present"
        extra["probe"] = "pass"

        extra["methods"]["initialized"] = "sent"
        send(proc, {"method": "initialized", "params": {}})
        extra["methods"]["account/read"] = "sent"
        send(proc, {"method": "account/read", "id": 2, "params": {"refreshToken": False}})
        extra["methods"]["account/rateLimits/read"] = "sent"
        send(proc, {"method": "account/rateLimits/read", "id": 3})

        account = None
        rate_limits = None
        deadline = time.monotonic() + READ_TIMEOUT
        while time.monotonic() < deadline and (account is None or rate_limits is None):
            remaining = max(0.05, deadline - time.monotonic())
            message = read_message(proc, remaining)
            if message is None:
                break
            if message.get("_invalid"):
                extra["schema"] = "fail"
                fail("invalidJSON", "failed", extra, 1)
            if message.get("id") == 2:
                extra["methods"]["account/read"] = "present"
                account = message.get("result")
            elif message.get("id") == 3:
                extra["methods"]["account/rateLimits/read"] = "present"
                rate_limits = message.get("result")
        if account is None or rate_limits is None:
            extra["schema"] = "fail"
            fail("timeout", "failed", extra, 1)

        account_class, account_fields = classify_account(account)
        extra["fields"].update(account_fields)
        if account_class == "authRequired":
            extra["schema"] = "pass"
            fail("authRequired", "blocked", extra, 3)
        if account_class != "pass":
            extra["schema"] = "fail"
            fail(account_class, "failed", extra, 1)

        window_class, window_fields = classify_windows(rate_limits)
        extra["fields"].update(window_fields)
        if window_class != "pass":
            extra["schema"] = "fail"
            fail(window_class, "failed", extra, 1)
        extra["schema"] = "pass"
        extra["methods"]["initialized"] = "sent"
        emit(result="pass", classification="pass", extra=extra)
    finally:
        try:
            proc.kill()
        except OSError:
            pass
        try:
            proc.wait(timeout=1)
        except Exception:
            pass


def main() -> None:
    if len(sys.argv) != 2:
        sys.stderr.write("usage: codex-smoke.py <executable>\n")
        raise SystemExit(2)
    run(sys.argv[1])


if __name__ == "__main__":
    try:
        main()
    except SystemExit:
        raise
    except Exception:
        emit(result="failed", classification="unknown")
        raise SystemExit(1)
