#!/usr/bin/env python3
"""Publish a reviewed OxwaldBuffer commit and register its public release assets."""

import base64
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
from urllib.error import HTTPError, URLError
from urllib.parse import parse_qsl, urlencode, urlsplit, urlunsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener


ROOT = Path(__file__).resolve().parents[1]
REPOSITORY = "DesCaldnd/OxwaldBuffer"
IMAGE = "ghcr.io/descaldnd/oxwaldbuffer"
PASS_RELEASE = "https://oxwald.ru/pass/releases/oxwald.buffer"
ARTIFACTS = {
    "ANDROID": "OxwaldBuffer-android.apk",
    "WINDOWS": "OxwaldBuffer-windows-x64.exe",
    "LINUX": "OxwaldBuffer-linux-x64.tar.gz",
    "MACOS": "OxwaldBuffer-macos-arm64.zip",
}
CHECKED = (*ARTIFACTS.values(), "server-image.json", "SOURCE_COMMIT")
PUBLISHED = (*CHECKED, "SHA256SUMS")
STABLE = r"(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)"


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, request, fp, code, message, headers, new_url):
        return None


HTTPS = build_opener(NoRedirect())


def version():
    pubspec = (ROOT / "client/app/pubspec.yaml").read_text(encoding="utf-8")
    [line] = re.findall(r"^version:\s*(\S+)[ \t]*$", pubspec, re.MULTILINE)
    if not (match := re.fullmatch(rf"({STABLE})\+([1-9][0-9]*)", line)):
        raise ValueError("Expected a stable pubspec version and positive build number")
    release, build = match.groups()
    if (ROOT / "server/VERSION").read_text(encoding="utf-8").strip() != release:
        raise ValueError("Flutter and server release versions differ")
    if int(build) > 2_100_000_000:
        raise ValueError("Build number exceeds Android's maximum")
    return release, build


def approved_commit():
    if os.environ.get("GITHUB_REPOSITORY") != REPOSITORY:
        raise ValueError("Expected the OxwaldBuffer repository")
    if os.environ.get("GITHUB_REF") != "refs/heads/main":
        raise ValueError("Release requires main")
    sha = os.environ["GITHUB_SHA"]
    if not re.fullmatch(r"[a-f0-9]{40}", sha):
        raise ValueError("Invalid source revision")
    actual = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
    if actual != sha:
        raise ValueError("The checked-out commit differs from the release source")
    return sha


def gh(*arguments, missing=False):
    result = subprocess.run(
        ["gh", *arguments], cwd=ROOT, text=True, capture_output=True, check=False,
    )
    if result.returncode:
        if missing and "HTTP 404" in result.stderr:
            return None
        message = result.stderr.strip()
        raise RuntimeError(f"GitHub CLI failed ({result.returncode}): {message}")
    return result.stdout.strip()


def tag_commit(tag):
    if gh("api", f"repos/{REPOSITORY}/git/ref/tags/{tag}", missing=True) is None:
        return None
    return gh("api", f"repos/{REPOSITORY}/commits/{tag}", "--jq", ".sha")


def github_release(tag):
    result = gh("api", f"repos/{REPOSITORY}/releases/tags/{tag}", missing=True)
    if result is not None:
        return json.loads(result)
    # Looking up by tag can omit a draft. The write-token job also examines
    # the release collection so an interrupted upload can resume.
    result = gh("api", "--paginate", "--slurp", f"repos/{REPOSITORY}/releases?per_page=100")
    return next(
        (release for page in json.loads(result) for release in page if release["tag_name"] == tag),
        None,
    )


def plan():
    commit = approved_commit()
    release, build = version()
    tag = "v" + release
    tagged = tag_commit(tag)
    existing = github_release(tag)
    if tagged is not None and tagged != commit:
        raise ValueError(f"{tag} already points to a different commit")
    if existing is not None and tagged != commit:
        raise ValueError(f"GitHub release {tag} has no matching source tag")
    mode = "resume" if existing is not None and not existing["draft"] else "build"
    print(f"version={release}\nbuild={build}\nmode={mode}")


def checksum(path):
    if not path.is_file() or path.stat().st_size == 0:
        raise ValueError(f"Missing or empty release artifact: {path.name}")
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def bundle_checksums(dist):
    return {name: checksum(dist / name) for name in CHECKED}


def verify_bundle(dist, release, commit):
    checksums = bundle_checksums(dist)
    expected = "".join(f"{digest}  {name}\n" for name, digest in checksums.items())
    if (dist / "SHA256SUMS").read_text(encoding="ascii") != expected:
        raise ValueError("Release assets do not match SHA256SUMS")
    if (dist / "SOURCE_COMMIT").read_text(encoding="ascii").strip() != commit:
        raise ValueError("Release assets were published from another commit")
    server = json.loads((dist / "server-image.json").read_text(encoding="ascii"))
    if (server["version"], server["revision"], server["image"]) != (release, commit, IMAGE):
        raise ValueError("Server image manifest points to a different release")
    if not re.fullmatch(r"sha256:[a-f0-9]{64}", server["digest"]):
        raise ValueError("Invalid server image digest")
    return checksums, f"{IMAGE}@{server['digest']}"


def github(dist):
    commit = approved_commit()
    release, _ = version()
    tag = "v" + release
    tagged = tag_commit(tag)
    existing = github_release(tag)
    if tagged is not None and tagged != commit:
        raise ValueError(f"{tag} already points to a different commit")

    if existing is not None and not existing["draft"]:
        with tempfile.TemporaryDirectory(prefix="oxwaldbuffer-published-") as scratch:
            downloaded = Path(scratch)
            for name in PUBLISHED:
                gh("release", "download", tag, "--repo", REPOSITORY, "--dir", scratch, "--pattern", name)
            _, image = verify_bundle(downloaded, release, commit)
            dist.mkdir(parents=True, exist_ok=True)
            for name in PUBLISHED:
                shutil.copyfile(downloaded / name, dist / name)
    else:
        if os.environ["RELEASE_MODE"] != "build":
            raise ValueError("The public source release disappeared")
        (dist / "SOURCE_COMMIT").write_text(f"{commit}\n", encoding="ascii")
        checksums = bundle_checksums(dist)
        content = "".join(f"{digest}  {name}\n" for name, digest in checksums.items())
        (dist / "SHA256SUMS").write_text(content, encoding="ascii")
        _, image = verify_bundle(dist, release, commit)
        if tagged is None:
            gh("api", f"repos/{REPOSITORY}/git/refs", "-f", f"ref=refs/tags/{tag}", "-f", f"sha={commit}")
        if existing is None:
            gh("release", "create", tag, "--repo", REPOSITORY, "--title", f"OxwaldBuffer {tag}",
               "--verify-tag", "--draft", "--generate-notes")
        gh("release", "upload", tag, "--repo", REPOSITORY, "--clobber", *(str(dist / name) for name in PUBLISHED))
        gh("release", "edit", tag, "--repo", REPOSITORY, "--draft=false", "--latest")
    print(f"image={image}")


def request_json(url, *, bearer, label, payload=None):
    if urlsplit(url).scheme != "https":
        raise ValueError(f"{label} requires HTTPS")
    request = Request(
        url,
        headers={"Authorization": f"Bearer {bearer}", "Accept": "application/json",
                 "Content-Type": "application/json"},
        data=None if payload is None else json.dumps(payload).encode(),
    )
    try:
        with HTTPS.open(request, timeout=30) as response:
            if response.status == 204:
                return None
            return json.load(response)
    except HTTPError as error:
        # Do not log the request, bearer token, or service response body.
        raise RuntimeError(f"{label} returned HTTP {error.code}") from None
    except URLError:
        raise RuntimeError(f"{label} could not be reached") from None


def oidc_token():
    url = urlsplit(os.environ["ACTIONS_ID_TOKEN_REQUEST_URL"])
    query = urlencode([*parse_qsl(url.query, keep_blank_values=True), ("audience", PASS_RELEASE)])
    result = request_json(
        urlunsplit(url._replace(query=query)),
        bearer=os.environ["ACTIONS_ID_TOKEN_REQUEST_TOKEN"],
        label="GitHub Actions OIDC",
    )
    return result["value"]


def sign_digest(digest, pem, temporary):
    hash_file = temporary / "hash.bin"
    hash_file.write_bytes(bytes.fromhex(digest))
    result = subprocess.run(
        ["openssl", "pkeyutl", "-sign", "-rawin", "-inkey", str(pem), "-in", str(hash_file)],
        check=True, stdout=subprocess.PIPE,
    )
    if len(result.stdout) != 64:
        raise ValueError("Expected an Ed25519 release signature")
    return base64.b64encode(result.stdout).decode("ascii")


def pass_release(dist):
    commit = approved_commit()
    release, build = version()
    if (release, build) != (os.environ["RELEASE_VERSION"], os.environ["RELEASE_BUILD"]):
        raise ValueError("Verified release metadata does not match the source")
    checksums, _ = verify_bundle(dist, release, commit)
    request_json(f"{PASS_RELEASE}/verify", bearer=oidc_token(),
                 payload={"sourceSha": commit}, label="OxwaldPass OIDC verification")
    key = os.environ.pop("OXWALDBUFFER_RELEASE_ED25519_PEM")
    if not key:
        raise ValueError("OxwaldPass release key is unavailable")
    with tempfile.TemporaryDirectory(prefix="oxwaldbuffer-release-key-") as scratch:
        temporary = Path(scratch)
        pem = temporary / "release.pem"
        with os.fdopen(os.open(pem, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as stream:
            stream.write(key)
        del key
        for platform, name in ARTIFACTS.items():
            digest = checksums[name]
            request_json(PASS_RELEASE, bearer=oidc_token(), label=f"OxwaldPass publication ({platform})", payload={
                "sourceSha": commit,
                "platform": platform,
                "version": release,
                "buildNumber": int(build),
                "sha256": digest,
                "downloadUrl": f"https://github.com/{REPOSITORY}/releases/download/v{release}/{name}",
                "signatureEd25519": sign_digest(digest, pem, temporary),
                "changelog": f"OxwaldBuffer v{release}",
            })
            print(f"OxwaldPass accepted {platform} v{release}")


def android_properties(keystore):
    values = {
        "storeFile": keystore, "storeType": "pkcs12",
        "storePassword": os.environ["KEYSTORE_PASSWORD"], "keyPassword": os.environ["KEYSTORE_PASSWORD"],
        "keyAlias": os.environ["KEY_ALIAS"],
    }
    for key, value in values.items():
        # Java Properties loads an InputStream as ISO-8859-1. Escape all
        # non-printable/non-ASCII UTF-16 code units and Properties syntax.
        units = value.encode("utf-16-be")
        escaped = ""
        for index in range(0, len(units), 2):
            point = int.from_bytes(units[index:index + 2], "big")
            if point < 33 or point > 126:
                escaped += f"\\u{point:04x}"
            else:
                char = chr(point)
                escaped += "\\" + char if char in "\\:=#!" else char
        print(f"{key}={escaped}")


def main(args):
    match args:
        case ["plan"]:
            plan()
        case ["github", dist]:
            github(Path(dist))
        case ["pass", dist]:
            pass_release(Path(dist))
        case ["android-properties", keystore]:
            android_properties(keystore)
        case _:
            raise ValueError("Usage: release.py plan | github DIST | pass DIST | android-properties KEYSTORE")


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except (KeyError, OSError, RuntimeError, ValueError, subprocess.SubprocessError) as error:
        print(f"Release failed: {error}", file=sys.stderr)
        sys.exit(1)
