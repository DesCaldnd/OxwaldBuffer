import hashlib
import json
import unittest
from unittest.mock import patch

import reconcile_release as reconcile


class ReconcileReleaseTest(unittest.TestCase):
    tag = "v1.6.0"
    commit = "a" * 40
    digest = "sha256:" + "b" * 64

    def assets(self):
        manifest = {"version": self.tag[1:], "revision": self.commit, "digest": self.digest, "image": reconcile.IMAGE}
        assets = {"server-image.json": json.dumps(manifest).encode(), "SOURCE_COMMIT": self.commit.encode() + b"\n"}
        assets["SHA256SUMS"] = "".join(
            f"{hashlib.sha256(body).hexdigest()}  {name}\n" for name, body in assets.items()
        ).encode()
        return assets

    def test_release_requires_matching_checksum_and_source_tag(self):
        assets = self.assets()
        self.assertEqual(reconcile.verify_release(self.tag, self.commit, assets)["digest"], self.digest)
        with self.assertRaisesRegex(ValueError, "source revision"):
            reconcile.verify_release(self.tag, "c" * 40, assets)
        assets["server-image.json"] += b" "
        with self.assertRaisesRegex(ValueError, "SHA256SUMS"):
            reconcile.verify_release(self.tag, self.commit, assets)

    def test_github_asset_digest_is_separately_required(self):
        name, body = "server-image.json", self.assets()["server-image.json"]
        release = {"tag_name": self.tag, "assets": [{
            "name": name, "state": "uploaded", "size": len(body), "digest": self.digest,
            "browser_download_url": f"https://github.com/{reconcile.REPOSITORY}/releases/download/{self.tag}/{name}",
        }]}
        with patch.object(reconcile, "read", return_value=body):
            with self.assertRaisesRegex(ValueError, "GitHub asset digest"):
                reconcile.download_assets(release)

    def test_legacy_uppercase_release_never_touches_kubernetes(self):
        with (
            patch.object(reconcile, "github_json", return_value={"tag_name": "V1.2.0"}),
            patch.object(reconcile, "Kubernetes") as kube,
            patch("builtins.print"),
        ):
            reconcile.reconcile()
        kube.assert_not_called()

    def test_rollout_requires_new_generation_and_exact_digest(self):
        image = f"{reconcile.IMAGE}@{self.digest}"
        deployment = {
            "metadata": {"generation": 2},
            "spec": {"replicas": 1, "template": {"spec": {"containers": [{"name": "server", "image": image}]}}},
            "status": {"observedGeneration": 1, "replicas": 1, "updatedReplicas": 1,
                       "readyReplicas": 1, "availableReplicas": 1},
        }
        self.assertFalse(reconcile.ready(deployment, image))
        deployment["status"]["observedGeneration"] = 2
        self.assertFalse(reconcile.ready(deployment, f"{reconcile.IMAGE}@sha256:" + "c" * 64))
        self.assertTrue(reconcile.ready(deployment, image))


if __name__ == "__main__":
    unittest.main()
