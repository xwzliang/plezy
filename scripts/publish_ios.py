"""Publish the universal IPA built by release_local.sh for a pushed commit."""

import hashlib
import json
import plistlib
import re
import subprocess
import sys
import urllib.request
import zipfile
from pathlib import Path

from pubspec_version import parse_pubspec_version


IPA = Path("build/ios/ipa/plezy-ios.ipa")


def git(*args, **kwargs):
    return subprocess.run(
        ["git", *args], check=True, text=True, stdout=subprocess.PIPE, **kwargs
    ).stdout.strip()


def validate_ipa(path, version):
    root = "Payload/Plezy.app/"
    with zipfile.ZipFile(path) as archive:
        info = plistlib.loads(archive.read(root + "Info.plist"))
        if (
            info["CFBundleIdentifier"] != "com.edde746.plezy"
            or set(info["UIDeviceFamily"]) != {1, 2}
            or f'{info["CFBundleShortVersionString"]}+{info["CFBundleVersion"]}' != version
        ):
            raise ValueError("Expected the current universal Plezy iPhone and iPad build")
        for binary in ("Plezy", "Frameworks/App.framework/App"):
            if not archive.getinfo(root + binary).file_size:
                raise ValueError(f"Empty IPA executable: {binary}")
        if archive.testzip() is not None:
            raise ValueError("Corrupt IPA")


def resolve_tag(requested, version, commit, refs):
    # Prefer the peeled commit for annotated tags. A retry after a failed
    # upload should finish the existing release, not consume another number.
    prefix = f"v{version.split('+')[0]}-infuse."
    if requested == "auto":
        numbers = [
            int(name[len(prefix) :])
            for name in refs
            if name.startswith(prefix) and name[len(prefix) :].isdigit()
        ]
        latest = max(numbers, default=0)
        previous = f"{prefix}{latest}"
        if refs.get(previous + "^{}", refs.get(previous)) == commit:
            return previous
        return f"{prefix}{latest + 1}"
    if requested in refs and refs.get(requested + "^{}", refs[requested]) != commit:
        raise ValueError(f"Tag {requested} already belongs to another commit")
    return requested


def github_api(repo):
    credentials = git("credential", "fill", input="protocol=https\nhost=github.com\n\n")
    token = next(
        (s.split("=", 1)[1] for s in credentials.splitlines() if s.startswith("password=")), None
    )
    if not token:
        raise RuntimeError("No GitHub credential available")

    def request(method, path, data=None):
        upload = isinstance(data, bytes)
        host = "uploads.github.com" if upload else "api.github.com"
        if data is not None and not upload:
            data = json.dumps(data).encode()
        req = urllib.request.Request(
            f"https://{host}/repos/{repo}/releases{path}",
            method=method,
            data=data,
            headers={
                "Authorization": f"Bearer {token}",
                "Accept": "application/vnd.github+json",
                "User-Agent": "plezy-release-local",
                "X-GitHub-Api-Version": "2022-11-28",
                "Content-Type": "application/octet-stream" if upload else "application/json",
            },
        )
        with urllib.request.urlopen(req, timeout=300 if upload else 60) as response:
            return json.load(response)

    return request


def publish(request, tag, commit, notes, ipa):
    releases = request("GET", "?per_page=100")
    release = next((r for r in releases if r["tag_name"] == tag), None)
    if release is None:
        release = request(
            "POST",
            "",
            {
                "tag_name": tag,
                "target_commitish": commit,
                "name": f"Plezy {tag}",
                "body": notes,
                "draft": True,
                "prerelease": False,
            },
        )

    path = f'/{release["id"]}'
    asset = next((a for a in release["assets"] if a["name"] == IPA.name), None)
    if asset is None:
        if not release["draft"]:
            raise ValueError("Refusing to change an existing public release")
        asset = request("POST", f"{path}/assets?name={IPA.name}", ipa)

    digest = "sha256:" + hashlib.sha256(ipa).hexdigest()
    if asset["state"] != "uploaded" or asset["size"] != len(ipa) or asset.get("digest") != digest:
        raise ValueError(f"GitHub asset does not match the local IPA for {tag}")

    if release["draft"]:
        release = request("PATCH", path, {"draft": False, "make_latest": "true"})
    if release["draft"] or release["tag_name"] != tag:
        raise ValueError("GitHub did not publish the expected tag")
    asset = next(a for a in release["assets"] if a["name"] == IPA.name)
    if asset.get("digest") != digest or asset["size"] != len(ipa):
        raise ValueError("Published asset does not match the verified upload")
    print("RELEASE_URL:", release["html_url"])
    print("DOWNLOAD_URL:", asset["browser_download_url"])
    print("DIGEST:", digest)


def main(requested, commit, notes):
    if git("rev-parse", "HEAD") != commit or git("status", "--porcelain"):
        raise ValueError("Project changed during build, refusing to publish")
    repo_url = git("remote", "get-url", "origin")
    match = re.fullmatch(
        r"(?:https://github\.com/|git@github\.com:)([\w.-]+/[\w.-]+?)(?:\.git)?", repo_url
    )
    if not match:
        raise ValueError("Expected a GitHub origin")
    version, _ = parse_pubspec_version(Path("pubspec.yaml").read_text())
    validate_ipa(IPA, version)
    branch = git("symbolic-ref", "--short", "HEAD")
    remote = git("ls-remote", "origin", f"refs/heads/{branch}", "refs/tags/*")
    refs = {ref: sha for sha, ref in (line.split() for line in remote.splitlines())}
    if refs.get(f"refs/heads/{branch}") != commit:
        raise ValueError("Push the final commit to the matching origin branch before publishing")
    tags = {
        ref.removeprefix("refs/tags/"): sha for ref, sha in refs.items() if ref.startswith("refs/tags/")
    }
    tag = resolve_tag(requested, version, commit, tags)
    git("check-ref-format", f"refs/tags/{tag}")
    if tag not in tags:
        ref = f"refs/tags/{tag}"
        if not git("tag", "--list", "--", tag):
            git("tag", "-a", "-m", f"Plezy {tag}", "--", tag, commit)
        if git("rev-parse", ref + "^{}") != commit:
            raise ValueError(f"Local tag {tag} points to a different commit")
        git("push", "origin", f"{ref}:{ref}")

    if not notes.strip():
        recent = git("log", "-n", "5", "--pretty=format:- %s (%h)", commit)
        notes = "### Recent commits\n" + recent
    body = f"Universal unsigned iPhone and iPad IPA (`{IPA.name}`).\n\n{notes}"
    publish(github_api(match.group(1)), tag, commit, body, IPA.read_bytes())


if __name__ == "__main__":
    main(*sys.argv[1:])
