#!/usr/bin/env python3
"""Reconcile the approved GitHub Release into the OxwaldBuffer Deployment."""

import hashlib
import json
from pathlib import Path
import re
import ssl
import sys
import time
from urllib.error import HTTPError, URLError
from urllib.parse import urlsplit
from urllib.request import HTTPRedirectHandler, HTTPSHandler, Request, build_opener


REPOSITORY = "DesCaldnd/OxwaldBuffer"
IMAGE = "ghcr.io/descaldnd/oxwaldbuffer"
API = f"https://api.github.com/repos/{REPOSITORY}"
DEPLOYMENT = "https://kubernetes.default.svc/apis/apps/v1/namespaces/oxwaldbuffer/deployments/oxwaldbuffer"
KUBE_AUTH = Path("/run/oxwald-release/kube")
VERSION = "oxwald.ru/release-version"
REVISION = "oxwald.ru/release-revision"
DIGEST = "oxwald.ru/release-image-digest"
FAILED = "oxwald.ru/failed-release-image-digest"
ASSETS = ("server-image.json", "SOURCE_COMMIT", "SHA256SUMS")
STABLE = re.compile(r"v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)")
COMMIT = re.compile(r"[0-9a-f]{40}")
IMAGE_DIGEST = re.compile(r"sha256:[0-9a-f]{64}")


class PrivateRedirect(HTTPRedirectHandler):
    def redirect_request(self, request, fp, code, message, headers, new_url):
        return None


class GitHubAssetRedirect(HTTPRedirectHandler):
    allowed = {"github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com"}

    def redirect_request(self, request, fp, code, message, headers, new_url):
        target = urlsplit(new_url)
        if target.scheme != "https" or target.hostname not in self.allowed or target.username:
            return None
        return super().redirect_request(request, fp, code, message, headers, new_url)


def read(opener, request, *, limit=1024 * 1024):
    with opener.open(request, timeout=12) as response:
        body = response.read(limit + 1)
        if len(body) > limit:
            raise ValueError("the response exceeded its size limit")
        return body


def github_json(path):
    headers = {"Accept": "application/vnd.github+json", "User-Agent": "OxwaldBuffer-Release-Reconciler"}
    return json.loads(read(build_opener(PrivateRedirect()), Request(f"{API}/{path}", headers=headers)))


def download_assets(release):
    tag = release["tag_name"]
    expected = f"https://github.com/{REPOSITORY}/releases/download/{tag}"
    opener = build_opener(GitHubAssetRedirect())
    assets = {}
    for name in ASSETS:
        [asset] = [asset for asset in release["assets"] if asset["name"] == name and asset["state"] == "uploaded"]
        url = f"{expected}/{name}"
        if asset["browser_download_url"] != url or asset["size"] > 8192:
            raise ValueError(f"{name} has unexpected GitHub metadata")
        body = read(opener, Request(url), limit=8192)
        if len(body) != asset["size"] or asset.get("digest") != "sha256:" + hashlib.sha256(body).hexdigest():
            raise ValueError(f"{name} does not match the GitHub asset digest")
        assets[name] = body
    return assets


def verify_release(tag, tagged_commit, assets):
    if not STABLE.fullmatch(tag) or not COMMIT.fullmatch(tagged_commit):
        raise ValueError("the release does not have a stable tag and commit")
    if assets["SOURCE_COMMIT"].decode("ascii").strip() != tagged_commit:
        raise ValueError("source revision does not match the release tag")
    checksums = assets["SHA256SUMS"].decode("ascii").splitlines()
    for name in ASSETS[:2]:
        digest = hashlib.sha256(assets[name]).hexdigest()
        if [line for line in checksums if line.endswith("  " + name)] != [f"{digest}  {name}"]:
            raise ValueError(f"{name} does not match SHA256SUMS")
    manifest = json.loads(assets["server-image.json"])
    if (manifest["version"], manifest["revision"], manifest["image"]) != (tag[1:], tagged_commit, IMAGE):
        raise ValueError("the image manifest belongs to a different release")
    if not IMAGE_DIGEST.fullmatch(manifest["digest"]):
        raise ValueError("the server digest is invalid")
    return manifest


class Kubernetes:
    def __init__(self):
        context = ssl.create_default_context(cafile=str(KUBE_AUTH / "ca.crt"))
        self.opener = build_opener(PrivateRedirect(), HTTPSHandler(context=context))
        token = (KUBE_AUTH / "token").read_text(encoding="ascii").strip()
        self.headers = {"Authorization": f"Bearer {token}", "Accept": "application/json"}

    def current(self):
        return json.loads(read(self.opener, Request(DEPLOYMENT, headers=self.headers)))

    def apply(self, deployment, image, annotations, failed):
        index, _ = server_container(deployment)
        metadata = {**(deployment["metadata"].get("annotations") or {})}
        if failed:
            metadata[FAILED] = failed
        else:
            metadata.pop(FAILED, None)
        patch = [
            {"op": "test", "path": "/metadata/resourceVersion", "value": deployment["metadata"]["resourceVersion"]},
            {"op": "add", "path": "/metadata/annotations", "value": metadata},
            {"op": "add", "path": "/spec/template/metadata/annotations", "value": annotations},
            {"op": "replace", "path": f"/spec/template/spec/containers/{index}/image", "value": image},
        ]
        headers = {**self.headers, "Content-Type": "application/json-patch+json"}
        return json.loads(read(self.opener, Request(DEPLOYMENT, method="PATCH", headers=headers, data=json.dumps(patch).encode())))


def server_container(deployment):
    [server] = [(index, container) for index, container in enumerate(deployment["spec"]["template"]["spec"]["containers"])
                if container["name"] == "server"]
    return server


def ready(deployment, image):
    _, server = server_container(deployment)
    desired = deployment["spec"].get("replicas", 1)
    status = deployment.get("status", {})
    return (
        server["image"] == image
        and status.get("observedGeneration") == deployment["metadata"]["generation"]
        and status.get("replicas") == desired
        and status.get("updatedReplicas") == desired
        and status.get("readyReplicas") == desired
        and status.get("availableReplicas") == desired
    )


def wait_ready(kube, image):
    deadline = time.monotonic() + 180
    while time.monotonic() < deadline:
        current = kube.current()
        if ready(current, image):
            return True
        if server_container(current)[1]["image"] != image:
            break
        time.sleep(5)
    return False


def reconcile():
    release = github_json("releases/latest")
    tag = release["tag_name"]
    match = STABLE.fullmatch(tag)
    if not match or release["draft"] or release["prerelease"]:
        print("No stable deployment release available")
        return

    kube = Kubernetes()
    previous = kube.current()
    _, old_server = server_container(previous)
    old_image = old_server["image"]
    old_annotations = previous["spec"]["template"]["metadata"].get("annotations") or {}
    old_version = STABLE.fullmatch("v" + old_annotations.get(VERSION, ""))
    if old_version and tuple(map(int, old_version.groups())) > tuple(map(int, match.groups())):
        raise ValueError("GitHub latest is older than the deployed version")
    old_digest = old_annotations.get(DIGEST, "")
    if old_annotations.get(VERSION) == tag[1:] and IMAGE_DIGEST.fullmatch(old_digest):
        if ready(previous, f"{IMAGE}@{old_digest}"):
            print(f"{tag} already deployed")
            return

    commit = github_json(f"commits/{tag}")["sha"]
    manifest = verify_release(tag, commit, download_assets(release))
    digest = manifest["digest"]
    if (previous["metadata"].get("annotations") or {}).get(FAILED) == digest:
        raise ValueError("the approved image previously failed readiness")
    image = f"{IMAGE}@{digest}"
    desired = {**old_annotations, VERSION: manifest["version"], REVISION: commit, DIGEST: digest}
    if old_image != image or old_annotations != desired:
        kube.apply(previous, image, desired, None)
    if wait_ready(kube, image):
        print(f"Deployed OxwaldBuffer {tag} {commit} ({digest})")
        return

    current = kube.current()
    annotations = current["spec"]["template"]["metadata"].get("annotations") or {}
    if server_container(current)[1]["image"] == image and annotations.get(DIGEST) == digest:
        if old_image != image and old_image.startswith(f"{IMAGE}@") and IMAGE_DIGEST.fullmatch(old_image.split("@")[1]):
            kube.apply(current, old_image, old_annotations, digest)
        else:
            kube.apply(current, image, annotations, digest)
    raise ValueError("the approved image failed readiness")


if __name__ == "__main__":
    try:
        reconcile()
    except HTTPError as error:
        print(f"Release API returned HTTP {error.code}", file=sys.stderr)
        sys.exit(1)
    except (KeyError, OSError, TypeError, URLError, ValueError) as error:
        print(f"Release reconciliation failed: {error}", file=sys.stderr)
        sys.exit(1)
