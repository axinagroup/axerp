# Copyright (c) 2026 Axina Group Inc. Created by Daniel Brody. All rights reserved.
"""Helpers for scripts/sync_upstream.sh.

Subcommands:
  brand-only <base-rev> <file>...   Exit 0 only if every file's AXERP side
                                    (HEAD) equals the base with the rebrand
                                    applied, i.e. the fork changed nothing but
                                    branding. Prints the files that fail.
  bump-dockerfile <upstream-tag>    Point docker/Dockerfile at the new base tag.
  changelog <upstream-tag> <date> <conflicts-file>
                                    Prepend a changelog entry after the header.
  verify                            Integrations-module safety checks.
"""

import argparse
import os
import re
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)

import smart_rename  # noqa: E402  (scripts/smart_rename.py, same directory)

DOCKERFILE = os.path.join(ROOT, "docker", "Dockerfile")
CHANGELOG = os.path.join(ROOT, "AXERP_CHANGELOG.md")
MODULES_TXT = os.path.join(ROOT, "erpnext", "modules.txt")
INTEGRATIONS_DIR = os.path.join(ROOT, "erpnext", "erpnext_integrations")
AUTHOR = "Daniel Brody"


def git_show(rev, path):
    r = subprocess.run(
        ["git", "-C", ROOT, "show", f"{rev}:{path}"], capture_output=True
    )
    return r.stdout if r.returncode == 0 else None


def format_python_for_brand_check(text, path):
    uvx = shutil.which("uvx")
    if not uvx:
        return text
    result = subprocess.run(
        [uvx, "ruff@0.2.0", "format", "--stdin-filename", path, "-"],
        input=text,
        capture_output=True,
        text=True,
    )
    if result.returncode:
        raise RuntimeError(f"ruff format failed for {path}: {result.stderr.strip()}")
    return result.stdout


def cmd_brand_only(args):
    base_rev, files = args.base_rev, args.files
    failed = []
    for path in files:
        base = git_show(base_rev, path)
        ours = git_show("HEAD", path)
        if base is None or ours is None:
            failed.append(path)
            continue
        try:
            base_text = base.decode("utf-8")
            ours_text = ours.decode("utf-8")
        except UnicodeDecodeError:
            failed.append(path)
            continue
        expected = smart_rename.smart_replace(base_text, os.path.basename(path))
        if expected != ours_text and path.endswith(".py"):
            expected = format_python_for_brand_check(expected, path)
            ours_text = format_python_for_brand_check(ours_text, path)
        if expected != ours_text:
            failed.append(path)
    for path in failed:
        print(path)
    return 0 if not failed else 1


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def write(path, text):
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


def cmd_bump_dockerfile(args):
    tag = args.upstream_tag
    text = read(DOCKERFILE)
    old = re.search(r"^ARG ERPNEXT_VERSION=(v16\.\d+\.\d+)$", text, re.M)
    if not old:
        sys.exit("ARG ERPNEXT_VERSION=v16.X.Y not found in docker/Dockerfile")
    old_tag = old.group(1)
    text = re.sub(
        r"^ARG ERPNEXT_VERSION=v16\.\d+\.\d+$",
        f"ARG ERPNEXT_VERSION={tag}",
        text,
        flags=re.M,
    )
    text = re.sub(r"axerp:v16\.\d+\.\d+-axerp", f"axerp:{tag}-axerp", text)
    text = re.sub(r"(the )v16\.\d+\.\d+( base image)", rf"\g<1>{tag}\g<2>", text)
    write(DOCKERFILE, text)
    print(f"Dockerfile ERPNEXT_VERSION {old_tag} -> {tag}")
    return 0


def cmd_changelog(args):
    tag, date, conflicts_file = args.upstream_tag, args.date, args.conflicts_file
    old_tag = args.old_tag
    with open(conflicts_file, encoding="utf-8") as f:
        conflicts = [line.strip() for line in f if line.strip()]

    lines = [
        f"## [{tag}-axerp] — upstream: {tag} | {date} | {AUTHOR}",
        "",
        f"### Upgraded — upstream ERPNext {tag}",
        "",
        f"Merged upstream ERPNext {tag} into version-16 branch with AXERP branding applied.",
        "",
    ]
    if conflicts:
        lines += [
            f"**Merge conflict resolutions ({len(conflicts)} files):**",
            "- On the AXERP side, each file equalled the previous upstream base with the rebrand applied, so the upstream side was accepted and the rebrand re-applied.",
        ]
        lines += [f"- `{path}`" for path in conflicts]
        lines.append("")
    else:
        lines += ["**Merge conflict resolutions:** none.", ""]
    lines += [
        "**Dockerfile:**",
        f"- `ERPNEXT_VERSION` bumped `{old_tag}` → `{tag}`",
        f"- Build tag: `axerp:{tag}-axerp`",
        "",
        "---",
        "",
    ]
    entry = "\n".join(lines) + "\n"

    text = read(CHANGELOG)
    marker = "\n---\n"
    idx = text.find(marker)
    if idx == -1:
        sys.exit("changelog header separator '---' not found")
    insert_at = idx + len(marker)
    write(CHANGELOG, text[:insert_at] + "\n" + entry + text[insert_at:].lstrip("\n"))
    print(f"Changelog entry {tag}-axerp written")
    return 0


def cmd_verify(_args):
    problems = []
    with open(MODULES_TXT, encoding="utf-8") as f:
        if "ERPNext Integrations" not in f.read():
            problems.append("erpnext/modules.txt no longer lists 'ERPNext Integrations'")
    for dirpath, _dirs, names in os.walk(INTEGRATIONS_DIR):
        for name in names:
            if not name.endswith(".json"):
                continue
            path = os.path.join(dirpath, name)
            if '"module": "AXERP Integrations"' in read(path):
                problems.append(f"{os.path.relpath(path, ROOT)} has module 'AXERP Integrations'")
    for problem in problems:
        print(f"FAIL: {problem}")
    if not problems:
        print("OK: integrations module naming intact")
    return 0 if not problems else 1


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="cmd", required=True)

    p = sub.add_parser("brand-only")
    p.add_argument("base_rev")
    p.add_argument("files", nargs="+")
    p.set_defaults(func=cmd_brand_only)

    p = sub.add_parser("bump-dockerfile")
    p.add_argument("upstream_tag")
    p.set_defaults(func=cmd_bump_dockerfile)

    p = sub.add_parser("changelog")
    p.add_argument("upstream_tag")
    p.add_argument("date")
    p.add_argument("conflicts_file")
    p.add_argument("old_tag")
    p.set_defaults(func=cmd_changelog)

    p = sub.add_parser("verify")
    p.set_defaults(func=cmd_verify)

    args = parser.parse_args()
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
