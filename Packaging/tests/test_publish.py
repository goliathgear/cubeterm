"""Offline release tests. Only temporary Git repositories receive pushes."""

import os
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest
from unittest.mock import Mock, patch

from Packaging import publish as p


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        self.release = p.Release("0.3.0")
        self.files = {self.release.dmg: b"signed disk image", "appcast.xml": b"signed feed"}
        self.project = {"full_name": p.PROJECT, "visibility": "public", "archived": False,
                        "default_branch": "main", "permissions": {"push": True}}
        self.github = self.enter(patch.object(p, "github", return_value=self.project))
        self.existing = self.enter(patch.object(self.release, "existing", return_value=None))

    def enter(self, context):
        self.addCleanup(context.stop)
        return context.start()

    def test_invalid_versions(self):
        for value in ("", "0.3", "1.2.-1", "0.03.0", "v1.0.0", "1.2.3\n"):
            with self.assertRaises(p.ReleaseError):
                p.parse_version(value)

    def test_backup_conflicting_package_is_never_overwritten(self):
        backup = p.GitLabBackup.__new__(p.GitLabBackup)
        backup.project = "group/project"
        backup.get = Mock(return_value={"path_with_namespace": backup.project, "visibility": "private"})
        backup.request = Mock(return_value=b"wrong")
        with self.assertRaisesRegex(p.ReleaseError, "Conflicting"):
            backup.upload("0.3.0", self.files)
        self.assertEqual(backup.request.call_count, 1)
        self.assertEqual(backup.request.call_args.args[0], "GET")

    @patch.object(p, "remote_sha", return_value="wrong")
    def test_tag_conflict_stops_release(self, _):
        with self.assertRaisesRegex(p.ReleaseError, "Conflicting"):
            self.release.upload("abc", self.files)

    @patch.object(p.time, "sleep")
    @patch.object(p, "run")
    def test_delayed_draft_and_asset_visibility_only_retries_reads(self, run, sleep):
        draft = {"draft": True, "target_commitish": "abc", "assets": []}
        uploaded = {**draft, "assets": [{"name": name} for name in self.files]}
        self.existing.side_effect = [None, draft, draft, uploaded, {**draft, "target_commitish": "other"}]
        self.assertEqual(self.release.wait_for_draft("abc"), draft)
        self.assertEqual(self.release.wait_for_draft("abc", self.files), uploaded)
        self.assertEqual(sleep.call_count, 2)
        with self.assertRaisesRegex(p.ReleaseError, "Unexpected release target"):
            self.release.wait_for_draft("abc")
        run.assert_not_called()

    @patch.object(p, "remote_sha", return_value=None)
    @patch.object(p, "run")
    @patch.object(p.subprocess, "check_output", return_value=b"other data")
    def test_conflicting_draft_is_not_published(self, _, run, remote):
        self.existing.return_value = {"draft": True, "target_commitish": "abc",
            "assets": [{"name": name, "id": i} for i, name in enumerate(self.files)]}
        with self.assertRaisesRegex(p.ReleaseError, "Conflicting upload"):
            self.release.upload("abc", self.files)
        run.assert_not_called()

    @patch.object(p, "download", return_value=b"wrong")
    def test_public_verification_rejects_changed_bytes(self, _):
        with self.assertRaisesRegex(p.ReleaseError, "does not match"):
            p.verify_public("https://example.invalid/download", b"expected", attempts=1)

    @patch.object(p.http.client, "HTTPSConnection")
    def test_redirect_cannot_forward_credentials_off_host(self, connection):
        client = p.GitLabBackup.__new__(p.GitLabBackup)
        client.host = "git.example.invalid"
        client.api = "/api/v4/projects/1"
        client.token = "test-only"
        response = Mock(status=302)
        response.getheader.return_value = "https://other.invalid/endpoint"
        connection.return_value.getresponse.return_value = response
        with self.assertRaisesRegex(p.ReleaseError, "redirect"):
            client.request("GET", "/releases/v1.0.0/downloads/appcast.xml")
        self.assertEqual(connection.call_count, 1)

    def sandbox(self):
        push_script = Path("Packaging/push.sh").read_bytes()
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.addCleanup(os.chdir, Path.cwd())
        os.chdir(folder.name)
        env = patch.dict(os.environ, {
            "PATH": os.environ["PATH"], "HOME": folder.name, "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_AUTHOR_NAME": "Test", "GIT_COMMITTER_NAME": "Test",
            "GIT_AUTHOR_EMAIL": "test@example.invalid", "GIT_COMMITTER_EMAIL": "test@example.invalid"
        }, clear=True)
        env.start()
        self.addCleanup(env.stop)
        remote = str(Path.cwd() / "origin.git")
        override = patch.object(p, "REMOTE", remote)
        override.start()
        self.addCleanup(override.stop)
        # Keep the simulated commit and push out of real pre-push output.
        quiet = patch.object(p, "run", lambda *args: subprocess.run(args, check=True, capture_output=True))
        quiet.start()
        self.addCleanup(quiet.stop)
        p.git("init", "-q", "--bare", "-b", "main", remote)
        Path("work").mkdir()
        os.chdir("work")
        p.git("init", "-q", "-b", "main")
        p.git("remote", "add", "origin", remote)
        p.INFO.write_bytes(plistlib.dumps({"CFBundleVersion": "3", "CFBundleShortVersionString": "0.2.1"}))
        Path(".gitignore").write_text("dist/\n")
        Path("Packaging").mkdir()
        Path("docs").mkdir()
        Path("Packaging/push.sh").write_bytes(push_script)
        Path("Packaging/release.sh").write_text(
            'set -e\ntest "$1" = --sign\ntest ! -e dist/fail\nmkdir -p dist\n'
            f'printf "signed disk image" > dist/{self.release.dmg}\n')
        Path("Packaging/notarize.sh").write_text('printf "signed feed" > dist/appcast.xml\n')
        p.git("add", ".gitignore", "Info.plist", "Packaging")
        p.git("commit", "-qm", "Base")
        p.git("push", "-qu", "origin", "main")
        backup = str(Path.cwd().parent / "backup.git")
        p.git("init", "-q", "--bare", "-b", "main", backup)
        p.git("remote", "add", "mirror", backup)
        p.git("config", "--local", "cubeterm.backupRemote", "mirror")
        return p.check_checkout()


    @patch.object(p, "verify_public")
    def test_preview_version_commit_resume_and_verify(self, verify):
        base = self.sandbox()
        state = self.release.preflight(base, False)
        self.assertEqual(state["build"], "4")
        self.assertEqual(p.check_checkout(), base)
        self.release.prepare(state)
        self.assertEqual(p.git("diff", "--name-only", base, "HEAD"), "Info.plist")
        self.release.upload = Mock(side_effect=[p.ReleaseError("Interrupted"), None, None])
        with self.assertRaisesRegex(p.ReleaseError, "Interrupted"):
            self.release.publish(state)
        self.assertFalse(Path("docs/appcast.xml").exists())
        state = self.release.preflight(p.check_checkout(), True)
        self.release.publish(state)
        self.assertEqual(Path("docs/appcast.xml").read_bytes(), b"signed feed")
        head = p.check_checkout()
        self.assertEqual(head, p.git("rev-parse", "origin/main"))
        self.assertEqual(head, p.git("rev-parse", "mirror/github-main"))
        self.assertEqual(state["commit"], p.git("ls-remote", "mirror", "refs/tags/v0.3.0").split()[0])
        saved = self.release.preflight(head, True)
        self.release.publish(saved)
        self.assertEqual(head, p.check_checkout())
        verify.assert_called_with(p.PAGES + "appcast.xml", b"signed feed", attempts=150)
        (p.DIST / "appcast.xml").write_bytes(b"modified")
        with self.assertRaisesRegex(p.ReleaseError, "artifacts changed"):
            self.release.publish(saved)

    def test_failed_build_restores_version_and_prevents_publication(self):
        base = self.sandbox()
        state = self.release.preflight(base, False)
        before = p.INFO.read_bytes()
        p.DIST.mkdir()
        (p.DIST / "fail").touch()
        with self.assertRaises(subprocess.CalledProcessError):
            self.release.prepare(state)
        self.assertEqual(before, p.INFO.read_bytes())
        self.assertEqual(base, p.check_checkout())


    @patch.object(p.Release, "existing", return_value=None)
    def test_initial_guards(self, _):
        base = self.sandbox()
        for value in ("0.1.0", "0.2.1"):
            with self.assertRaisesRegex(p.ReleaseError, "newer"):
                p.Release(value).preflight(base, False)
        self.project["visibility"] = "private"
        with self.assertRaisesRegex(p.ReleaseError, "public"):
            self.release.preflight(base, False)
        Path("unrelated").touch()
        with self.assertRaisesRegex(p.ReleaseError, "local changes"):
            p.check_checkout()
