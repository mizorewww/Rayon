#!/usr/bin/python3
"""Fail on what AGENTS.md rules out and a compiler does not see:

- `@unchecked Sendable`, `nonisolated(unsafe)` and `usleep`, and `Thread.sleep`
  outside the tests;
- a `Type+macOS.swift` / `Type+iOS.swift` not wholly inside its `#if os(...)`;
- comments in Chinese (quoted text aside);
- a dependency pinned at different revisions by two Package.resolved files.
"""

import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
UNSAFE = re.compile(r"@unchecked Sendable|nonisolated\(unsafe\)|\busleep\(")
CHINESE_COMMENT = re.compile(r'//[^"“]*[\u4e00-\u9fff]')


def tracked(pattern):
    listed = subprocess.run(["git", "ls-files", pattern], cwd=ROOT, check=True, capture_output=True, text=True)
    return listed.stdout.splitlines()


def swift_problems(path):
    lines = (ROOT / path).read_text().splitlines()
    for number, line in enumerate(lines, 1):
        if UNSAFE.search(line) or ("Thread.sleep" in line and "/Tests/" not in path):
            yield f"{path}:{number}: {line.strip()}"
        if CHINESE_COMMENT.search(line):
            yield f"{path}:{number}: a comment not in English"
    if platform := re.search(r"\+(macOS|iOS)\.swift$", path):
        code = [line for line in lines if line.strip() and not line.startswith("//")]
        depth = 0
        for index, line in enumerate(code):
            depth += line.lstrip().startswith("#if") - line.lstrip().startswith("#endif")
            if depth == 0 and index < len(code) - 1:
                break
        else:
            index = None
        if index is not None or not code[0].startswith(f"#if os({platform[1]})"):
            yield f"{path}: not wholly inside #if os({platform[1]})"


def pin_problems():
    pins = {}
    for path in tracked("*Package.resolved"):
        for pin in json.loads((ROOT / path).read_text())["pins"]:
            pins.setdefault(pin["identity"], {}).setdefault(pin["state"]["revision"], []).append(path)
    for identity, revisions in sorted(pins.items()):
        if len(revisions) > 1:
            yield f"{identity} is pinned at " + "; ".join(f"{r[:8]} in {', '.join(p)}" for r, p in revisions.items())


problems = [p for path in tracked("*.swift") for p in swift_problems(path)] + list(pin_problems())
print("\n".join(problems) or "No problems.")
sys.exit(bool(problems))
