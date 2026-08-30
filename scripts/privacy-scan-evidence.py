#!/usr/bin/env python3
"""Bounded privacy scan for release evidence.

Fail-closed on traversal and encoding problems. Never prints secret
content or absolute paths. Does not claim Release Ready.
"""
from __future__ import annotations

import errno
import gzip
import html
import os
import re
import stat
import sys
from collections import defaultdict
from pathlib import Path

KINDS = (
    "escape",
    "dangling",
    "loop",
    "unreadable",
    "encoding",
    "unknown-type",
    "missing",
    "path",
    "email",
    "token",
    "cookie",
    "uuid",
    "certificate-subject",
    "team-id",
    "keychain",
    "notary-credential",
)

PATH_RES = [
    re.compile(r"/Users/"),
    re.compile(r"/private/tmp/"),
    re.compile(r"/var/folders/"),
    re.compile(r"/tmp/"),
    re.compile(r"/home/"),
    re.compile(r"~/.codex"),
    re.compile(r"(?<![A-Za-z0-9.])/var/"),
    re.compile(r"~/"),
    re.compile(r"\$HOME"),
    re.compile(r"codexHome"),
]
EMAIL_RE = re.compile(r"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}")
TOKEN_RES = [
    re.compile(r"Authorization:", re.I),
    re.compile(r"Bearer "),
    re.compile(r"github_pat_"),
    re.compile(r"ghp_[A-Za-z0-9]{20,}"),
    re.compile(r"\b[A-Fa-f0-9]{32}\b"),
]
COOKIE_RES = [
    re.compile(r"Set-Cookie:", re.I),
    re.compile(r"(?<![A-Za-z])Cookie:", re.I),
]
UUID_RE = re.compile(
    r"\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b"
)
CERT_SUBJECT_RES = [
    re.compile(r"Developer ID Application:\s+\S"),
    re.compile(r"Authority=Developer ID Application:"),
    re.compile(r"\bCN=Developer ID Application:"),
    re.compile(r"certificate subject\s*[=:]\s+\S", re.I),
]
TEAM_ID_RES = [
    re.compile(r"\bTeamIdentifier\s*[=:]\s*[A-Z0-9]{10}\b"),
    re.compile(r"\bTeam(?:\s+ID|ID)\s*[=:]\s*[A-Z0-9]{10}\b"),
    re.compile(r"(?i)(?<![A-Za-z])team\s*[=:]\s*[A-Z0-9]{10}\b"),
    re.compile(r"Developer ID Application:[^\n]*\([A-Z0-9]{10}\)"),
    re.compile(r"--team(?:-id)?\s+[A-Z0-9]{10}\b", re.I),
]
KEYCHAIN_RES = [
    re.compile(r"Library/Keychains/"),
    re.compile(r"(?i)\.keychain(?:-db)?\b"),
    re.compile(r"(?<![\w-])--keychain(?!-profile)\s+\S"),
    re.compile(r"keychain path\s*[=:]\s+\S", re.I),
]
NOTARY_RES = [
    re.compile(r"--apple-id\s+\S", re.I),
    re.compile(r"--password\s+\S", re.I),
    re.compile(r"NOTARIZATION_PASSWORD\s*[=:]\s*\S"),
    re.compile(r"USAGEINK_NOTARY_(?:PASSWORD|KEY|ISSUER)\s*[=:]\s*\S"),
    re.compile(r"AuthKey_[A-Za-z0-9]+\.p8"),
    re.compile(r"notarization credential[s]?\s*[=:]\s+\S", re.I),
]


class Scan:
    def __init__(self) -> None:
        self.hits: dict[str, set[str]] = defaultdict(set)
        self.redacted = 0

    def add(self, kind: str, rel: str) -> None:
        self.hits[kind].add(self.sanitize(rel))

    def sanitize(self, rel: str) -> str:
        text = rel.replace("\\", "/")
        if text in ("", "."):
            return "root"
        if (
            EMAIL_RE.search(text)
            or any(p.search(text) for p in PATH_RES)
            or any(p.search(text) for p in TOKEN_RES)
            or UUID_RE.search(text)
            or any(p.search(text) for p in CERT_SUBJECT_RES)
            or any(p.search(text) for p in TEAM_ID_RES)
            or any(p.search(text) for p in KEYCHAIN_RES)
            or any(p.search(text) for p in NOTARY_RES)
            or text.startswith("/")
        ):
            self.redacted += 1
            return f"redacted-{self.redacted}"
        return text


def parse_args(argv: list[str]) -> list[str]:
    args = argv[1:]
    if args[:1] == ["--"]:
        args = args[1:]
    elif args[:1] == ["-h"] or args[:1] == ["--help"]:
        sys.stderr.write("usage: privacy-scan-evidence.py -- <path>...\n")
        raise SystemExit(2)
    for arg in args:
        if arg.startswith("-"):
            sys.stderr.write("usage: privacy-scan-evidence.py -- <path>...\n")
            raise SystemExit(2)
    return args


def contained(path: Path, root: Path) -> bool:
    try:
        path.relative_to(root)
        return True
    except ValueError:
        return False


def decode_text(data: bytes) -> tuple[str | None, str]:
    if not data:
        return "", "empty"
    if data.startswith(b"\x1f\x8b"):
        try:
            inner = gzip.decompress(data)
        except OSError:
            return None, "gzip"
        return decode_text(inner)
    if data.startswith(b"\xff\xfe"):
        try:
            return data.decode("utf-16-le"), "utf-16-le-bom"
        except UnicodeDecodeError:
            return None, "utf-16-le"
    if data.startswith(b"\xfe\xff"):
        try:
            return data.decode("utf-16-be"), "utf-16-be-bom"
        except UnicodeDecodeError:
            return None, "utf-16-be"
    if data.startswith(b"\xef\xbb\xbf"):
        try:
            return data[3:].decode("utf-8"), "utf-8-bom"
        except UnicodeDecodeError:
            return None, "utf-8"
    nul_ratio = data.count(0) / max(1, len(data))
    if len(data) % 2 == 0 and nul_ratio >= 0.1:
        even_nuls = sum(1 for i in range(0, len(data), 2) if data[i] == 0)
        odd_nuls = sum(1 for i in range(1, len(data), 2) if data[i] == 0)
        pairs = len(data) // 2
        try:
            if odd_nuls >= pairs * 0.3:
                return data.decode("utf-16-le"), "utf-16-le"
            if even_nuls >= pairs * 0.3:
                return data.decode("utf-16-be"), "utf-16-be"
        except UnicodeDecodeError:
            return None, "utf-16"
    try:
        return data.decode("utf-8"), "utf-8"
    except UnicodeDecodeError:
        return None, "binary"


def classify_text(text: str) -> set[str]:
    kinds: set[str] = set()
    variants = {text, html.unescape(text)}
    stripped = []
    for item in list(variants):
        stripped.append(re.sub(r"[\s\u2028\u2029]+", "", item))
    variants.update(stripped)
    for item in variants:
        if EMAIL_RE.search(item):
            kinds.add("email")
        if any(p.search(item) for p in PATH_RES):
            kinds.add("path")
        if any(p.search(item) for p in TOKEN_RES):
            kinds.add("token")
        if any(p.search(item) for p in COOKIE_RES):
            kinds.add("cookie")
        if UUID_RE.search(item):
            kinds.add("uuid")
        if any(p.search(item) for p in CERT_SUBJECT_RES):
            kinds.add("certificate-subject")
        if any(p.search(item) for p in TEAM_ID_RES):
            kinds.add("team-id")
        if any(p.search(item) for p in KEYCHAIN_RES):
            kinds.add("keychain")
        if any(p.search(item) for p in NOTARY_RES):
            kinds.add("notary-credential")
    return kinds


def scan_file(scan: Scan, path: Path, rel: str) -> None:
    try:
        data = path.read_bytes()
    except OSError:
        scan.add("unreadable", rel)
        return
    text, encoding = decode_text(data)
    if text is None:
        scan.add("encoding", rel)
        return
    for kind in classify_text(text):
        scan.add(kind, rel)


def visit(scan: Scan, logical: Path, root: Path, rel: str, stack: set[tuple[int, int]]) -> None:
    try:
        st = logical.lstat()
    except OSError:
        scan.add("unreadable", rel)
        return
    if stat.S_ISLNK(st.st_mode):
        try:
            target = os.readlink(logical)
        except OSError:
            scan.add("unreadable", rel)
            return
        joined = (logical.parent / target)
        try:
            resolved = joined.resolve(strict=True)
        except FileNotFoundError:
            try:
                guessed = joined.resolve(strict=False)
            except RuntimeError:
                scan.add("loop", rel)
                return
            if not contained(guessed, root):
                scan.add("escape", rel)
            else:
                scan.add("dangling", rel)
            return
        except RuntimeError:
            scan.add("loop", rel)
            return
        except OSError as exc:
            if getattr(exc, "errno", None) == errno.ELOOP:
                scan.add("loop", rel)
            else:
                scan.add("unreadable", rel)
            return
        if not contained(resolved, root):
            scan.add("escape", rel)
            return
        try:
            rst = resolved.lstat()
        except OSError:
            scan.add("unreadable", rel)
            return
        if stat.S_ISDIR(rst.st_mode):
            visit_dir(scan, resolved, root, rel, stack)
        elif stat.S_ISREG(rst.st_mode):
            scan_file(scan, resolved, rel)
        else:
            scan.add("unknown-type", rel)
        return
    if stat.S_ISDIR(st.st_mode):
        visit_dir(scan, logical, root, rel, stack)
        return
    if stat.S_ISREG(st.st_mode):
        scan_file(scan, logical, rel)
        return
    scan.add("unknown-type", rel)


def visit_dir(scan: Scan, directory: Path, root: Path, rel: str, stack: set[tuple[int, int]]) -> None:
    try:
        st = directory.stat()
    except OSError:
        scan.add("unreadable", rel)
        return
    key = (st.st_dev, st.st_ino)
    if key in stack:
        scan.add("loop", rel)
        return
    stack.add(key)
    try:
        try:
            entries = sorted(os.scandir(directory), key=lambda item: item.name)
        except OSError:
            scan.add("unreadable", rel)
            return
        for entry in entries:
            child_rel = f"{rel}/{entry.name}" if rel else entry.name
            visit(scan, Path(entry.path), root, child_rel, stack)
    finally:
        stack.remove(key)


def scan_root(scan: Scan, raw: str) -> None:
    path = Path(raw)
    if not os.path.lexists(path):
        scan.add("missing", Path(raw).name or "root")
        return
    try:
        st = path.lstat()
    except OSError:
        scan.add("unreadable", Path(raw).name or "root")
        return
    if stat.S_ISLNK(st.st_mode):
        # A root argument that is a symlink still must not escape the
        # caller-supplied parent. Treat the parent directory as the boundary.
        parent = path.parent.resolve(strict=False)
        visit(scan, path, parent, path.name, set())
        return
    try:
        root = path.resolve(strict=True)
    except OSError:
        scan.add("unreadable", Path(raw).name or "root")
        return
    visit(scan, root, root, "", set())


def emit(scan: Scan) -> int:
    if not scan.hits:
        sys.stdout.write("privacy-scan: pass\nRelease Ready: no\n")
        return 0
    sys.stdout.write("privacy-scan: fail\n")
    for kind in KINDS:
        names = scan.hits.get(kind)
        if not names:
            continue
        ordered = ",".join(sorted(names))
        sys.stdout.write(f"blocked: {kind} count={len(names)} files={ordered}\n")
    extra = sorted(k for k in scan.hits if k not in KINDS)
    for kind in extra:
        names = scan.hits[kind]
        ordered = ",".join(sorted(names))
        sys.stdout.write(f"blocked: {kind} count={len(names)} files={ordered}\n")
    sys.stdout.write("Release Ready: no\n")
    return 1


def main() -> None:
    args = parse_args(sys.argv)
    if not args:
        sys.stderr.write("usage: privacy-scan-evidence.py -- <path>...\n")
        raise SystemExit(2)
    scan = Scan()
    try:
        for raw in args:
            scan_root(scan, raw)
    except Exception:
        scan.add("unreadable", "root")
    raise SystemExit(emit(scan))


if __name__ == "__main__":
    main()
