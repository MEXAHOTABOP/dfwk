#!/usr/bin/env python3
"""Bump MediaWiki core and extension pins in this repo.

Usage:
    nix run .#update-wiki [--dry-run] [--build]
or directly (PATH needs nix, nix-prefetch-git, git):
    python3 pkgs/mediawiki/update-wiki.py [options]

MediaWiki core (pkgs/mediawiki/default.nix): patch releases only, within the
pinned 1.4x branch. An LTS bump is manual: edit `version`, run this script,
it follows to the new REL1_4x branch.

Extensions (containers/wiki.nix): every `Name = pkgs.fetchgit { … }` block is
classified by its own contents — no list to keep in sync here:
  url …gerrit.wikimedia.org…  -> REL<majorMinor> branch HEAD
  url …github.com… + `update: release` comment -> newest non-prerelease tag,
    applied only within the pinned major.minor (bigger bumps are reported)
  url …github.com… without that comment -> default-branch HEAD
Bundled extensions (`= null`) ride the core tarball. fetchzip pins cannot be
hash-checked by this tool and are reported instead.

A pin is rewritten only after its replacement hash was prefetched; a source
that fails keeps its old pin. Nothing is committed or deployed.
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

import requests
from packaging.version import InvalidVersion, Version
from requests.adapters import HTTPAdapter
from urllib3.util.retry import Retry

PKG_FILE_NAME = Path("pkgs") / "mediawiki" / "default.nix"
WIKI_FILE_NAME = Path("containers") / "wiki.nix"
CONTAINER_BUILD = ".#dfwkSystem.config.containers.wiki.config.system.build.toplevel"

GERRIT = "https://gerrit.wikimedia.org/r"
MW_RELEASES = "https://releases.wikimedia.org/mediawiki"

# `Name = pkgs.fetchgit { … };` / fetchzip blocks, as written in containers/wiki.nix.
BLOCK_RE = re.compile(r"^[ \t]*(\w+) = pkgs\.(fetchgit|fetchzip) \{.*?\n[ \t]*\};", re.M | re.S)


class UpdateError(Exception):
    """A pin could not be updated; the old pin stays untouched."""


def run(cmd: list[str]) -> str:
    """Run a tool, return stdout; the last stderr line on failure."""
    try:
        p = subprocess.run(cmd, check=True, capture_output=True, text=True)
    except FileNotFoundError as e:
        raise UpdateError(f"missing tool: {e.filename or e}") from e
    except subprocess.CalledProcessError as e:
        tail = [l for l in (e.stderr or e.stdout or "").splitlines() if l.strip()]
        raise UpdateError(f"`{' '.join(cmd[:3])}…`: {tail[-1][:200] if tail else 'no output'}") from e
    return p.stdout.strip()


def loads_json(s: str) -> dict:
    i = s.find("{")
    if i < 0:
        raise UpdateError("no JSON in tool output")
    return json.loads(s[i:])


def get_field(block: str, name: str) -> str:
    m = re.search(rf'{re.escape(name)}\s*=\s*"([^"]*)"', block)
    if not m:
        raise UpdateError(f"`{name} = …` missing in block")
    return m.group(1)


def set_field(block: str, name: str, value: str) -> str:
    new, n = re.subn(
        rf'({re.escape(name)}\s*=\s*)"[^"]*"',
        lambda m: f'{m.group(1)}"{value}"',
        block,
        count=1,
    )
    if n != 1:
        raise UpdateError(f"`{name} = …` missing in block")
    return new


def make_session() -> requests.Session:
    s = requests.Session()
    # releases.wikimedia.org 403s generic bot UAs; Wikimedia wants a descriptive one.
    s.headers["User-Agent"] = (
        "dfwk-nixos-update-wiki/1.0 "
    )
    retry = Retry(total=3, backoff_factor=1.0, status_forcelist=(429, 500, 502, 503, 504))
    s.mount("https://", HTTPAdapter(max_retries=retry))
    return s


def prefetch_url_hash(url: str) -> str:
    """SRI sha256 of a plain download (pkgs.fetchurl parity — NOT fetchzip)."""
    out = loads_json(run(["nix", "store", "prefetch-file", "--json", url]))
    if not out.get("hash"):
        raise UpdateError(f"unexpected `nix store prefetch-file` output for {url}")
    return out["hash"]


def prefetch_git_hash(url: str, rev: str, submodules: bool = False) -> str:
    """SRI sha256 of a pkgs.fetchgit checkout."""
    cmd = ["nix-prefetch-git", "--url", url, "--rev", rev]
    if submodules:
        cmd.append("--fetch-submodules")
    out = loads_json(run(cmd))
    if not out.get("hash"):
        raise UpdateError(f"unexpected `nix-prefetch-git` output for {url}")
    return out["hash"]


def gerrit_head(session: requests.Session, url: str, branch: str) -> str:
    """HEAD sha of a WMF extension branch: Gerrit REST, ls-remote fallback."""
    name = re.search(r"mediawiki/extensions/([^/.]+)\.git", url)
    if not name:
        raise UpdateError(f"cannot parse extension name from {url}")
    try:
        r = session.get(
            f"{GERRIT}/projects/mediawiki%2Fextensions%2F{name[1]}/branches/{branch}",
            timeout=30,
        )
        r.raise_for_status()
        text = r.text
        if text.startswith(")]}'"):  # Gerrit anti-XSSI prefix
            text = text.split("\n", 1)[1]
        return json.loads(text)["revision"]
    except (requests.RequestException, ValueError, KeyError):
        out = run(["git", "ls-remote", url, f"refs/heads/{branch}"])
        if not out:
            raise UpdateError(f"ls-remote returned nothing for {url}")
        return out.split()[0]


def git_head(url: str) -> str:
    """HEAD sha of the default branch."""
    out = run(["git", "ls-remote", url, "HEAD"])
    if not out:
        raise UpdateError(f"ls-remote returned nothing for {url}")
    return out.split()[0]


def release_target(url: str, old_rev: str):
    """From the repo's git tags: (version of the current pin, newest
    non-prerelease version, its commit). Annotated tags counted by the
    commit they point at, `v` prefixes ignored, RC/beta tags skipped."""
    old_v = None
    best: dict[Version, str] = {}
    for line in run(["git", "ls-remote", "--tags", url]).splitlines():
        sha, ref = line.split("\t")
        deref = ref.endswith("^{}")
        tag = ref.removeprefix("refs/tags/").removesuffix("^{}")
        try:
            v = Version(tag.lstrip("v"))
        except InvalidVersion:
            continue
        if sha == old_rev:
            old_v = v
        if v.is_prerelease:
            continue
        if deref or v not in best:
            best[v] = sha
    if not best:
        return old_v, None, None
    newest = max(best)
    return old_v, newest, best[newest]


def update_core(session: requests.Session, text: str, report: list[str], errors: list[str]):
    """Patch-only core bump; returns (text, majorMinor, changed)."""
    m = re.search(r'(?m)^([ \t]*)version\s*=\s*"([0-9.]+)"', text)
    if not m:
        errors.append("mediawiki: `version = …` not found in pkgs/mediawiki/default.nix")
        return text, None, False
    version = m.group(2)
    major_minor = ".".join(version.split(".")[:2])
    try:
        listing = session.get(f"{MW_RELEASES}/{major_minor}/", timeout=30)
        listing.raise_for_status()
        patches = re.findall(rf"mediawiki-{re.escape(major_minor)}\.(\d+)\.tar\.gz", listing.text)
        if not patches:
            raise UpdateError(f"no tarballs listed at {MW_RELEASES}/{major_minor}/")
        newest = Version(f"{major_minor}.{max(int(p) for p in patches)}")
        if newest <= Version(version):
            report.append(f"mediawiki {version}: up to date")
            return text, major_minor, False
        sha = prefetch_url_hash(f"{MW_RELEASES}/{major_minor}/mediawiki-{newest}.tar.gz")
        text = set_field(text, "version", str(newest))
        text = set_field(text, "sha256", sha)
        report.append(f"mediawiki {version} -> {newest}")
        return text, major_minor, True
    except (requests.RequestException, UpdateError) as e:
        errors.append(f"mediawiki: {e}")
        return text, major_minor, False


def update_extensions(
    session: requests.Session,
    blocks: list[re.Match],
    text: str,
    branch: str,
    report: list[str],
    warnings: list[str],
    errors: list[str],
) -> str:
    """Rewrite every fetchgit extension pin; splices are applied afterwards."""
    updates = []
    for m in blocks:
        key, fetcher, block = m.group(1), m.group(2), m.group(0)
        try:
            url = get_field(block, "url")
            if fetcher == "fetchzip":
                warnings.append(f"{key}: fetchzip pin is not updatable — migrate it to fetchgit")
                continue
            old_rev = get_field(block, "rev")
            if "gerrit.wikimedia.org" in url:
                new_rev = gerrit_head(session, url, branch)
            elif "update: release" in block and "github.com" in url:
                old_v, new_v, new_rev = release_target(url, old_rev)
                if old_v is None:
                    warnings.append(f"{key}: pin {old_rev[:7]} matches no release tag — bump it by hand")
                    continue
                if new_v is None:
                    errors.append(f"{key}: no parseable release tags in {url}")
                    continue
                if (new_v.major, new_v.minor) != (old_v.major, old_v.minor):
                    warnings.append(
                        f"{key}: {new_v} is a major bump from {old_v} — "
                        "check MediaWiki compat, then pin it by hand"
                    )
                    continue
            elif "github.com" in url:
                new_rev = git_head(url)
            else:
                warnings.append(f"{key}: unknown source {url} — not updated")
                continue
            if new_rev == old_rev:
                report.append(f"{key}: up to date ({old_rev[:7]})")
                continue
            submodules = re.search(r"fetchSubmodules\s*=\s*true", block) is not None
            sha = prefetch_git_hash(url, new_rev, submodules)
            block = set_field(block, "rev", new_rev)
            block = set_field(block, "sha256", sha)
            updates.append((m.start(), m.end(), block))
            report.append(f"{key}: {old_rev[:7]} -> {new_rev[:7]}")
        except UpdateError as e:
            errors.append(f"{key}: {e}")
    for s, e, nb in reversed(updates):
        text = text[:s] + nb + text[e:]
    return text


def find_root() -> Path:
    """Repo root: walk up from cwd, then from the script's own location."""
    cwd = Path.cwd().resolve()
    here = Path(__file__).resolve()
    for c in [cwd, *cwd.parents, here.parent, *here.parents]:
        if (c / PKG_FILE_NAME).is_file() and (c / WIKI_FILE_NAME).is_file():
            return c
    sys.exit("cannot locate the repo: run from inside the checkout (the flake app does this)")


def main() -> int:
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument("--dry-run", action="store_true", help="report updates, write nothing")
    ap.add_argument("--build", action="store_true", help=f"after updating, build {CONTAINER_BUILD}")
    args = ap.parse_args()

    root = find_root()
    pkg_file, wiki_file = root / PKG_FILE_NAME, root / WIKI_FILE_NAME
    session = make_session()
    pkg_text = pkg_file.read_text()
    wiki_text = wiki_file.read_text()
    report: list[str] = []
    warnings: list[str] = []
    errors: list[str] = []

    pkg_text, major_minor, pkg_changed = update_core(session, pkg_text, report, errors)

    blocks = list(BLOCK_RE.finditer(wiki_text))
    if major_minor:
        wiki_text = update_extensions(
            session, blocks, wiki_text, "REL" + major_minor.replace(".", "_"), report, warnings, errors
        )
    else:
        errors.append("extensions skipped: core version unknown")
    if not any(m.group(2) == "fetchgit" for m in blocks):
        errors.append("no fetchgit extension blocks in containers/wiki.nix — layout changed?")

    wiki_changed = wiki_text != wiki_file.read_text()
    changed = pkg_changed or wiki_changed

    for line in report:
        print(line)
    for w in warnings:
        print(f"note: {w}")
    for e in errors:
        print(f"ERROR {e}", file=sys.stderr)

    if changed:
        print()
        if args.dry_run:
            print("dry run: nothing written")
        else:
            if pkg_changed:
                pkg_file.write_text(pkg_text)
            if wiki_changed:
                wiki_file.write_text(wiki_text)
            updated = " and ".join(
                str(p)
                for p, c in (
                    (pkg_file.relative_to(root), pkg_changed),
                    (wiki_file.relative_to(root), wiki_changed),
                )
                if c
            )
            print(f"updated: {updated}")
            print("review with `git diff`, then commit per file, e.g.:")
            if pkg_changed:
                print(f"  {pkg_file.relative_to(root)}: update mediawiki")
            if wiki_changed:
                print(f"  {wiki_file.relative_to(root)}: update wiki extensions")
            print('after deploy: purge the nginx page cache — nginx_cache.md, "After a MediaWiki update"')
    elif not errors:
        print("everything is up to date")

    if args.build and changed and not args.dry_run:
        print(f"\nbuilding {CONTAINER_BUILD}")
        rc = subprocess.run(["nix", "build", "--no-link", CONTAINER_BUILD], cwd=root).returncode
        if rc != 0:
            errors.append("container build failed")

    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
