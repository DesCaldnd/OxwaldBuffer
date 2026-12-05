import contextlib
import io
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import release


class ReleaseTest(unittest.TestCase):
    def test_android_properties_escape_password_without_altering_it(self):
        output = io.StringIO()
        with patch.dict(os.environ, {"KEYSTORE_PASSWORD": " p:=\\ñ", "KEY_ALIAS": "signed"}):
            with contextlib.redirect_stdout(output):
                release.android_properties("/tmp/android.p12")
        self.assertIn("storePassword=\\u0020p\\:\\=\\\\\\u00f1\n", output.getvalue())

    def test_published_bundle_requires_exact_assets_and_source(self):
        commit = "a" * 40
        image = {"image": release.IMAGE, "digest": "sha256:" + "b" * 64, "version": "2.0.0", "revision": commit}
        with tempfile.TemporaryDirectory() as directory:
            dist = Path(directory)
            for name in release.ARTIFACTS.values():
                (dist / name).write_bytes(name.encode())
            (dist / "server-image.json").write_text(json.dumps(image))
            (dist / "SOURCE_COMMIT").write_text(commit)
            checksums = release.bundle_checksums(dist)
            (dist / "SHA256SUMS").write_text("".join(
                f"{digest}  {name}\n" for name, digest in checksums.items()
            ))
            self.assertEqual(release.verify_bundle(dist, "2.0.0", commit)[1], f"{release.IMAGE}@{image['digest']}")
            with self.assertRaisesRegex(ValueError, "another commit"):
                release.verify_bundle(dist, "2.0.0", "c" * 40)
            (dist / release.ARTIFACTS["LINUX"]).write_bytes(b"corrupt")
            with self.assertRaisesRegex(ValueError, "do not match SHA256SUMS"):
                release.verify_bundle(dist, "2.0.0", commit)

    def test_release_source_resumes_only_existing_published_tag(self):
        commit = "a" * 40
        with patch.object(release, "approved_commit", return_value=commit):
            with patch.object(release, "version", return_value=("2.0.0", "9")):
                with patch.object(release, "tag_commit", return_value=commit):
                    with patch.object(release, "github_release", return_value={"draft": False}):
                        output = io.StringIO()
                        with contextlib.redirect_stdout(output):
                            release.plan()
                        self.assertEqual(output.getvalue(), "version=2.0.0\nbuild=9\nmode=resume\n")
                with patch.object(release, "tag_commit", return_value="b" * 40):
                    with patch.object(release, "github_release", return_value={"draft": False}):
                        with self.assertRaisesRegex(ValueError, "different commit"):
                            release.plan()

    def test_oidc_probe_accepts_bodyless_success(self):
        with patch.object(release.HTTPS, "open") as opener:
            opener.return_value.__enter__.return_value.status = 204
            response = release.request_json(release.PASS_RELEASE + "/verify", bearer="test", label="verify")
        self.assertIsNone(response)


if __name__ == "__main__":
    unittest.main()
