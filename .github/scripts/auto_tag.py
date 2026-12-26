import re
import subprocess
from pathlib import Path
from urllib.error import HTTPError
from urllib.parse import quote
from urllib.request import urlopen

# Checked one after another: a skip or a failure of one never stops the other.
PACKAGES = ("requests_inspector_plus", "requests_inspector_viewer")
PUB = "https://pub.dev"


def main():
    subprocess.run(
        ["git", "merge-base", "--is-ancestor", "HEAD", "origin/main"], check=True
    )
    failures = []
    for package in PACKAGES:
        try:
            release(package)
        except Exception as error:
            print(f"::error::{package}: {error!r}", flush=True)
            failures.append(error)
    if failures:
        raise failures[0]


def release(package):
    folder = Path("packages") / package
    pubspec = (folder / "pubspec.yaml").read_text()
    version = re.search(r"^version:\s*(\S+)\s*$", pubspec, re.MULTILINE)
    if not version or not re.fullmatch(
        r"\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?",
        version[1],
    ):
        raise ValueError(f"Expected a semantic version in {folder}/pubspec.yaml")
    version = version[1]
    if is_on_pub(f"{package}/versions/{quote(version, safe='')}"):
        print(f"{package} {version} is already published; skipping.", flush=True)
        return
    # Automated publishing can only be turned on for a package that exists.
    if not is_on_pub(package):
        print(
            f"::warning::{package} is not on pub.dev yet; publish its first version"
            " by hand and turn on automated publishing. Skipping.",
            flush=True,
        )
        return

    subprocess.run(
        ["flutter", "pub", "publish", "--dry-run"], cwd=folder, check=True
    )
    tag = f"{package}-v{version}"
    exists = subprocess.run(["git", "show-ref", "--verify", "--quiet", f"refs/tags/{tag}"])
    if exists.returncode == 0:
        tagged_commit = subprocess.check_output(
            ["git", "rev-list", "-n", "1", tag], text=True
        ).strip()
        head = subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip()
        if tagged_commit != head:
            earlier = subprocess.run(
                ["git", "merge-base", "--is-ancestor", tagged_commit, head]
            )
            if earlier.returncode != 0:
                raise RuntimeError(f"{tag} already points to a different commit")
            print(
                f"::warning::{tag} is an earlier commit and not on pub.dev yet. If its"
                " publish workflow failed, rerun that. Skipping.",
                flush=True,
            )
            return
        print(f"{tag} already exists; retry its publish workflow if necessary.", flush=True)
        return
    if exists.returncode != 1:
        raise RuntimeError("Could not check existing release tags")

    subprocess.run(["git", "tag", tag], check=True)
    subprocess.run(["git", "push", "origin", f"refs/tags/{tag}"], check=True)


def is_on_pub(path):
    """Whether pub.dev has `path` under /api/packages/. Any answer but 200 or 404 raises."""
    try:
        with urlopen(f"{PUB}/api/packages/{path}", timeout=30):
            return True
    except HTTPError as error:
        if error.code != 404:
            raise
        return False


if __name__ == "__main__":
    main()
