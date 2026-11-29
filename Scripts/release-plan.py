#!/usr/bin/env python3
"""Decides the next release from the commits since the last one.

Daydream's commits follow Conventional Commits (https://www.conventionalcommits.org):

    feat: ask whom to call in the island        → a minor release (0.1.0 → 0.2.0)
    fix(server): answer when the app restarts   → a patch release (0.1.0 → 0.1.1)
    perf: render the close look once            → a patch release
    feat!: …   or a "BREAKING CHANGE:" footer   → a major release (0.1.0 → 1.0.0)

Other types (docs, refactor, test, chore, ci, build, style) are listed in the notes of the
release they end up in, but do not cause one. Commits that don't follow the convention are
left out of the notes.

Usage:
    Scripts/release-plan.py                 prints "version=…" and writes the notes
    Scripts/release-plan.py --notes FILE    where to write the notes (default: release-notes.md)
    Scripts/release-plan.py --self-test     checks the rules above against examples

Prints "version=" (empty) when nothing since the last release calls for a new one.
"""
import re
import subprocess
import sys

HEADER = re.compile(r"^(?P<type>[a-z]+)(\((?P<scope>[^)]+)\))?(?P<breaking>!)?: (?P<subject>.+)$")
SECTIONS = [
    ("feat", "New"),
    ("fix", "Fixed"),
    ("perf", "Faster"),
    ("refactor", "Under the hood"),
    ("docs", "Documentation"),
    ("test", "Tests"),
    ("build", "Build"),
    ("ci", "Build"),
    ("chore", "Housekeeping"),
    ("style", "Housekeeping"),
]
FIRST_VERSION = (0, 1, 0)


def parse(message):
    """A commit message as (type, scope, subject, breaking), or None if it isn't conventional."""
    lines = message.strip().splitlines()
    match = HEADER.match(lines[0]) if lines else None
    if not match:
        return None
    breaking = bool(match["breaking"]) or any(
        line.startswith(("BREAKING CHANGE:", "BREAKING-CHANGE:")) for line in lines[1:]
    )
    return match["type"], match["scope"], match["subject"], breaking


def bump(commits):
    """'major', 'minor', 'patch' or None for a list of parsed commits."""
    level = None
    for kind, _, _, breaking in commits:
        if breaking:
            return "major"
        if kind == "feat":
            level = "minor"
        elif kind in ("fix", "perf") and level is None:
            level = "patch"
    return level


def next_version(last, level):
    major, minor, patch = last
    if level == "major":
        return (major + 1, 0, 0)
    if level == "minor":
        return (major, minor + 1, 0)
    return (major, minor, patch + 1)


def notes(commits, hashes):
    """Markdown: breaking changes first, then one section per kind of change."""
    out = []
    breaking = [(c, h) for c, h in zip(commits, hashes) if c[3]]
    if breaking:
        out += ["## Breaking changes", ""] + [entry(c, h) for c, h in breaking] + [""]
    seen = []
    for kind, title in SECTIONS:
        if title in seen:
            continue
        kinds = [k for k, t in SECTIONS if t == title]
        rows = [entry(c, h) for c, h in zip(commits, hashes) if c[0] in kinds]
        if rows:
            seen.append(title)
            out += [f"## {title}", ""] + rows + [""]
    return "\n".join(out).strip() + "\n"


def entry(commit, short_hash):
    _, scope, subject, _ = commit
    text = subject[0].upper() + subject[1:]
    return f"- {f'**{scope}:** ' if scope else ''}{text} ({short_hash})"


def git(*arguments):
    return subprocess.run(["git", *arguments], check=True, capture_output=True, text=True).stdout


def main():
    notes_file = "release-notes.md"
    if "--notes" in sys.argv:
        notes_file = sys.argv[sys.argv.index("--notes") + 1]

    tags = [t for t in git("tag", "--list", "v*", "--sort=-v:refname").split() if re.fullmatch(r"v\d+\.\d+\.\d+", t)]
    last = tags[0] if tags else None
    log = git("log", "--format=%h%x1f%B%x1e", f"{last}..HEAD" if last else "HEAD")
    parsed, hashes = [], []
    for record in filter(None, (r.strip() for r in log.split("\x1e"))):
        short_hash, message = record.split("\x1f", 1)
        commit = parse(message)
        if commit:
            parsed.append(commit)
            hashes.append(short_hash)

    if last is None:
        # The first release is the version the project already carries, whatever is in it.
        version = FIRST_VERSION
        body = notes(parsed, hashes) if parsed else "The first release of Daydream.\n"
    else:
        level = bump(parsed)
        if level is None:
            print("version=")
            return
        version = next_version(tuple(int(n) for n in last[1:].split(".")), level)
        body = notes(parsed, hashes)

    with open(notes_file, "w") as file:
        file.write(body)
    print("version=" + ".".join(str(n) for n in version))


def self_test():
    assert parse("feat: ask whom to call") == ("feat", None, "ask whom to call", False)
    assert parse("fix(server): answer after a restart") == ("fix", "server", "answer after a restart", False)
    assert parse("feat!: new address format")[3] is True
    assert parse("refactor: split the island\n\nBREAKING CHANGE: settings moved")[3] is True
    assert parse("Review fixes, an access secret") is None
    assert parse("Fix: capitalised type") is None
    assert parse("") is None

    feat, fix, docs = parse("feat: a"), parse("fix: b"), parse("docs: c")
    assert bump([docs]) is None
    assert bump([docs, fix]) == "patch"
    assert bump([fix, feat, docs]) == "minor"
    assert bump([feat, parse("perf!: d")]) == "major"
    assert bump([]) is None

    assert next_version((0, 1, 0), "patch") == (0, 1, 1)
    assert next_version((0, 1, 4), "minor") == (0, 2, 0)
    assert next_version((0, 9, 4), "major") == (1, 0, 0)

    text = notes([feat, fix, parse("fix(voice)!: e"), parse("ci: f"), parse("build: g")], ["a1", "b2", "c3", "d4", "e5"])
    assert text.index("## Breaking changes") < text.index("## New") < text.index("## Fixed") < text.index("## Build")
    assert "- A (a1)" in text and "- **voice:** E (c3)" in text
    assert text.count("## Build") == 1 and "- F (d4)" in text and "- G (e5)" in text
    print("release-plan: all checks passed")


if __name__ == "__main__":
    self_test() if "--self-test" in sys.argv else main()
