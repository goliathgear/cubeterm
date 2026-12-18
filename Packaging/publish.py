#!/usr/bin/env python3
"""Prepare and publish an explicitly requested CubeTerm release from the signing Mac."""

import argparse
import hashlib
import http.client
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import time
from urllib.parse import urljoin, urlsplit


PROJECT = "goliathgear/cubeterm"
REMOTE = f"git@github.com:{PROJECT}.git"
WEB = f"https://github.com/{PROJECT}"
PAGES = "https://goliathgear.github.io/cubeterm/"
INFO = Path("Info.plist")
DIST = Path("dist")


class ReleaseError(Exception):
    pass


def require(condition, message):
    if not condition:
        raise ReleaseError(message)


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


def run(*args):
    subprocess.run(args, check=True)


def parse_version(value):
    require(re.fullmatch(r"(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)", value),
            "Use a three-part release version such as 0.3.0.")
    return tuple(map(int, value.split(".")))


def digest(data):
    return hashlib.sha256(data).hexdigest()


def check_checkout():
    require(git("branch", "--show-current") == "main" and
            git("rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}") == "origin/main",
            "Use main tracking origin/main.")
    require(git("remote", "get-url", "origin") == REMOTE and
            git("remote", "get-url", "--push", "--all", "origin") == REMOTE,
            "Unexpected GitHub destination.")
    require(not git("status", "--porcelain"), "Finish or set aside local changes first.")
    return git("rev-parse", "HEAD")


def local_setting(name):
    result = subprocess.run(["git", "config", "--local", "--get", "cubeterm." + name],
                            capture_output=True, text=True)
    return result.stdout.strip()


def remote_sha(ref):
    result = git("ls-remote", "origin", ref)
    return result.split()[0] if result else None


def github(path):
    return json.loads(subprocess.check_output(["gh", "api", "repos/" + PROJECT + path]))


def download(url):
    return subprocess.check_output(["curl", "-fsSL", "--max-time", "90", "--retry", "2",
                                    "--proto", "=https", "--proto-redir", "=https", url])


def verify_public(url, expected, attempts=5):
    for i in range(attempts):
        try:
            if download(url) == expected:
                return
        except subprocess.CalledProcessError:
            pass
        if i + 1 < attempts:
            time.sleep(5)
    raise ReleaseError(f"Public download does not match the signed file: {url}")


class GitLabBackup:
    """Use the signing Mac's optional private remote, never an address from the source tree."""
    def __init__(self, remote, project):
        url = git("remote", "get-url", "--push", "--all", remote)
        target = urlsplit(url)
        require(target.scheme == "https" and target.hostname == target.netloc and
                not target.query and not target.fragment and project.isdecimal(), "Invalid backup destination.")
        self.host = target.netloc
        self.api = f"/api/v4/projects/{project}"
        self.project = target.path.strip("/").removesuffix(".git")
        # Reuse the configured Git helper. The token never enters a URL or command line.
        result = subprocess.run(
            ["git", "credential", "fill"], input=f"url={url}\n\n", text=True,
            capture_output=True, env={**os.environ, "GIT_TERMINAL_PROMPT": "0"})
        fields = dict(line.split("=", 1) for line in result.stdout.splitlines() if "=" in line)
        require(result.returncode == 0 and fields.get("password"),
                "Configure a Git credential with GitLab API and repository write access.")
        self.token = fields["password"]

    def request(self, method, path, data=None, *, optional=False):
        url = f"https://{self.host}{self.api}{path}"
        headers = {"PRIVATE-TOKEN": self.token}
        if isinstance(data, dict):
            headers["Content-Type"] = "application/json"
            data = json.dumps(data).encode()
        elif data is not None:
            headers["Content-Type"] = "application/octet-stream"
        for _ in range(4):
            target = urlsplit(url)
            require(target.scheme == "https" and target.netloc == self.host and
                    (target.path == self.api or target.path.startswith(self.api + "/")),
                    "Refusing a redirect outside the CubeTerm GitLab API.")
            connection = http.client.HTTPSConnection(self.host, timeout=90)
            try:
                endpoint = target.path + ("?" + target.query if target.query else "")
                connection.request(method, endpoint, data, headers)
                response = connection.getresponse()
                if method == "GET" and response.status in (301, 302, 303, 307, 308):
                    url = urljoin(url, response.getheader("Location", ""))
                    continue
                if optional and response.status == 404:
                    return None
                require(200 <= response.status < 300,
                        f"GitLab {method} {path} returned HTTP {response.status}.")
                return response.read()
            finally:
                connection.close()
        raise ReleaseError("Too many GitLab redirects.")

    def get(self, path, *, optional=False):
        body = self.request("GET", path, optional=optional)
        return json.loads(body) if body is not None else None


    def upload(self, version, files):
        project = self.get("")
        require(project["visibility"] == "private" and project["path_with_namespace"] == self.project,
                "Unexpected GitLab backup project.")
        for name, data in files.items():
            path = f"/packages/generic/cubeterm/{version}/{name}"
            existing = self.request("GET", path, optional=True)
            if existing is None:
                self.request("PUT", path, data)
                existing = self.request("GET", path)
            require(existing == data, f"Conflicting backup file: {name}")


class Release:
    def __init__(self, version):
        parse_version(version)
        self.version = version
        self.tag = "v" + version
        self.dmg = f"CubeTerm-{version}-macOS-Apple-Silicon.dmg"
        self.files = (self.dmg, "appcast.xml")
        self.receipt = DIST / f".publish-{version}.json"

    def existing(self):
        # Include drafts so an interrupted upload can be resumed.
        pages = json.loads(subprocess.check_output([
            "gh", "api", "--paginate", "--slurp", f"repos/{PROJECT}/releases?per_page=100"]))
        return next((r for page in pages for r in page if r["tag_name"] == self.tag), None)

    def wait_for_draft(self, commit, expected=()):
        # The releases endpoint can lag a successful write. Retry reads only.
        for delay in (0, 1, 2, 4, 8, 15):
            if delay:
                time.sleep(delay)
            draft = self.existing()
            if draft is None:
                continue
            require(draft["draft"] and draft["target_commitish"] == commit, "Unexpected release target.")
            if set(expected).issubset(a["name"] for a in draft["assets"]):
                return draft
        raise ReleaseError("GitHub has not listed the expected draft and assets yet.")

    def preflight(self, head, resume):
        project = github("")
        require(project["full_name"].lower() == PROJECT and project["visibility"] == "public" and
                project["default_branch"] == "main" and not project["archived"] and project["permissions"]["push"],
                "Expected write access to the public CubeTerm project on main.")
        remote = remote_sha("refs/heads/main")
        tag = remote_sha("refs/tags/" + self.tag)
        release = self.existing()
        info = plistlib.loads(INFO.read_bytes())
        current = info["CFBundleShortVersionString"]
        if resume:
            require(self.receipt.is_file(), "No saved release to resume.")
            state = json.loads(self.receipt.read_text())
            commit = state["commit"]
            require(current == self.version and (head == commit or self.is_feed_commit(head, state))
                    and remote in (state["parent"], commit, head), "Checkout changed. Inspect main before retrying.")
            require(tag in (None, commit), "GitHub tag points elsewhere.")
            return state
        require(remote == head, "Local and GitHub main must match before starting a release.")
        require(parse_version(self.version) > parse_version(current), f"Choose a version newer than {current}.")
        require(not tag and not release, f"{self.tag} already exists on GitHub.")
        require(not self.receipt.exists() and not (DIST / self.dmg).exists(),
                "Existing local release files. Inspect them or use --resume.")
        return {"parent": head, "build": str(int(info["CFBundleVersion"]) + 1)}

    def is_feed_commit(self, head, state):
        return (git("rev-parse", head + "^") == state["commit"] and
                git("diff", "--name-only", state["commit"], head) == "docs/appcast.xml" and
                digest(Path("docs/appcast.xml").read_bytes()) == state["sha256"]["appcast.xml"])

    def save(self, state):
        temp = self.receipt.with_suffix(".tmp")
        temp.write_text(json.dumps(state, indent=2) + "\n")
        temp.replace(self.receipt)

    def prepare(self, state):
        before = INFO.read_bytes()
        info = plistlib.loads(before)
        info.update(CFBundleShortVersionString=self.version, CFBundleVersion=state["build"])
        updated = plistlib.dumps(info, sort_keys=False)
        INFO.write_bytes(updated)
        try:
            # The signing script runs the test suite before using Developer ID.
            run("bash", "Packaging/release.sh", "--sign")
            require(git("rev-parse", "HEAD") == state["parent"] and
                    git("status", "--porcelain") == "M Info.plist" and INFO.read_bytes() == updated,
                    "Unexpected source changes while building. Inspect the checkout.")
        except BaseException:
            if INFO.read_bytes() == updated:
                INFO.write_bytes(before)
            raise
        run("git", "add", "--", str(INFO))
        run("git", "diff", "--cached", "--check")
        run("git", "commit", "--only", "-m", f"Release CubeTerm {self.version}", "--", str(INFO))
        state["commit"] = git("rev-parse", "HEAD")
        self.save(state)

    def publish(self, state):
        if "sha256" not in state:
            run("bash", "Packaging/notarize.sh")
            state["sha256"] = {name: digest((DIST / name).read_bytes()) for name in self.files}
            self.save(state)
        files = {name: (DIST / name).read_bytes() for name in self.files}
        require({name: digest(data) for name, data in files.items()} == state["sha256"],
                "Local artifacts changed after notarization.")
        commit = state["commit"]
        head = check_checkout()
        require(git("rev-parse", commit + "^") == state["parent"] and
                git("diff", "--name-only", state["parent"], commit) == str(INFO), "Unexpected release changes.")
        require(head == commit or self.is_feed_commit(head, state), "Unexpected checkout.")
        run("bash", "Packaging/push.sh", head)
        self.upload(commit, files)
        # Only advertise the update after the public DMG is downloadable and byte-verified.
        if head == commit:
            path = Path("docs/appcast.xml")
            path.write_bytes(files["appcast.xml"])
            run("git", "add", "--", str(path))
            run("git", "diff", "--cached", "--check")
            run("git", "commit", "--only", "-m", f"Publish signed update feed for {self.tag}", "--", str(path))
            head = check_checkout()
            require(self.is_feed_commit(head, state), "Unexpected feed changes.")
            run("bash", "Packaging/push.sh", head)
        backup = local_setting("backupRemote")
        if backup:
            run("git", "push", backup, f"{commit}:refs/tags/{self.tag}")
            project = local_setting("backupProject")
            if project:
                GitLabBackup(backup, project).upload(self.version, files)
        print("Waiting for GitHub Pages to serve the signed feed…", flush=True)
        verify_public(PAGES + "appcast.xml", files["appcast.xml"], attempts=150)

    def upload(self, commit, files):
        require(remote_sha("refs/tags/" + self.tag) in (None, commit), "Conflicting GitHub tag.")
        release = self.existing()
        cmd = ["gh", "release"]
        if release is None:
            summary = Path("Packaging/notes") / (self.version + ".md")
            changes = summary.read_text().strip() if summary.is_file() else ""
            notes = (f"Apple silicon · macOS 14 or later\n\n{changes}\n\n"
                     f"[Installation and shortcuts]({PAGES}) · [GPLv3 source]({WEB}/tree/{self.tag})\n\n"
                     f"DMG SHA-256 `{digest(files[self.dmg])}`")
            run(*cmd, "create", self.tag, "-R", PROJECT, "--draft", "--target", commit,
                "--title", "CubeTerm " + self.version, "--notes", notes)
            release = self.wait_for_draft(commit)
        if release["draft"]:
            require(release["target_commitish"] == commit, "Draft targets another commit.")
            existing = {a["name"]: a for a in release["assets"]}
            for name, data in files.items():
                if name not in existing:
                    run(*cmd, "upload", self.tag, str(DIST / name), "-R", PROJECT)
            draft = self.wait_for_draft(commit, files)
            require({a["name"] for a in draft["assets"]} == set(files), "Unexpected draft assets.")
            for asset in draft["assets"]:
                content = subprocess.check_output(["gh", "api", "-H", "Accept: application/octet-stream",
                    f"repos/{PROJECT}/releases/assets/{asset['id']}"])
                require(content == files[asset["name"]], f"Conflicting upload: {asset['name']}")
            run(*cmd, "edit", self.tag, "-R", PROJECT, "--draft=false", "--latest")
        require(remote_sha("refs/tags/" + self.tag) == commit, "Release tag does not match signed source.")
        require(github("/releases/latest")["tag_name"] == self.tag, "Check GitHub's latest release.")
        for name, data in files.items():
            verify_public(f"{WEB}/releases/download/{self.tag}/{name}", data)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("version", help="New release version, e.g. 0.3.0")
    action = parser.add_mutually_exclusive_group()
    action.add_argument("--publish", action="store_true", help="Sign, notarize and publish this version")
    action.add_argument("--resume", action="store_true", help="Resume a previously started publication")
    args = parser.parse_args()
    parse_version(args.version)
    os.chdir(Path(__file__).resolve().parent.parent)
    head = check_checkout()
    release = Release(args.version)
    state = release.preflight(head, args.resume)
    print(f"CubeTerm {release.tag}, build {state['build']} → github.com/{PROJECT}", flush=True)
    if not (args.publish or args.resume):
        print("Preview only. No build, submission, tag, upload or release was made.")
        return
    if args.publish:
        release.prepare(state)
    try:
        release.publish(state)
    except (Exception, KeyboardInterrupt):
        print(f"Release incomplete. After resolving the issue, run "
              f"python3 Packaging/publish.py {args.version} --resume", file=sys.stderr)
        raise
    print(f"Verified {WEB}/releases/tag/{release.tag} at {state['commit']}")
    print(f"Public feed: {PAGES}appcast.xml")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, ReleaseError, subprocess.CalledProcessError,
            http.client.HTTPException) as error:
        sys.exit(f"Release stopped: {error}")
