# Publishing CubeTerm

The official release runs locally on the signing Mac. Confirm that the code and website on `main` are ready for public distribution and that GitHub Pages publishes `main /docs`. Use Python 3.9+, GitHub CLI authenticated to github.com, Git over SSH, Xcode, and uv. Check that `origin` is `git@github.com:goliathgear/cubeterm.git`.

Keep a valid Developer ID Application identity and the original Sparkle private key under the Keychain account `local.cubeterm.app`. The app trusts the corresponding public key. Set up the notarization profile once with `xcrun notarytool store-credentials CubeTerm`. Never add credentials or private signing material to the repository.

## Source and backups

Use `bash Packaging/push.sh` after reviewing and testing a commit on main. It verifies the primary branch before syncing an optional backup. The signing checkout can set `cubeterm.backupRemote` locally to a trusted private GitLab remote name. That remote stores the public history on `github-main` alongside any pre-existing private history. Set `cubeterm.backupProject` locally to the numeric project ID to also back up versioned files in the generic package registry. The host and project are checked against the configured remote, and authentication uses the Git credential helper.

## Publish a version

Add optional release notes to `Packaging/notes/X.Y.Z.md` before committing the feature changes. Run these commands from a clean, synchronized main branch, substituting the chosen version.

```sh
python3 Packaging/publish.py X.Y.Z
python3 Packaging/publish.py X.Y.Z --publish
```

The first command is read-only. The second updates the version and build number, tests the source, signs the app and disk image, submits the DMG for Apple notarization, staples the ticket, checks Gatekeeper, and signs the public appcast. It verifies the release assets as a draft before publication. After checking the public downloads, it publishes the signed feed in a separate commit under `docs/`. The release tag identifies the exact source used for the build. The website reads its version from the feed.

If a release stops after the version commit, keep `dist/` and `.build/notary/` intact. Resolve the issue, then use `python3 Packaging/publish.py X.Y.Z --resume`. A retry checks the saved revision, uploads, and artifact checksums. Do not replace an existing release or modify a signed feed by hand.

For a local installer preview use `bash Packaging/release.sh --local`, which applies an ad hoc signature. See [Apple’s distribution guide](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution) and [Sparkle’s publishing guide](https://sparkle-project.org/documentation/publishing/).
