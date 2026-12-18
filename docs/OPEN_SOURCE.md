# Preparing DiveKey for a public repository

## Before the first push

- [x] **License.** MIT. The text is in the root [`LICENSE`](../LICENSE) and linked from the README.
- [x] **Sparkle.** The build downloads [Sparkle](https://github.com/sparkle-project/Sparkle) (MIT) at a pinned version and checksum and copies its license into the app as `Sparkle-LICENSE.txt`. The repository holds no Sparkle code.
- [ ] Check the origin of contributed code, artwork, documentation and diagnostic examples. Review third-party references in the app and stem probe for any reused material and include required notices. Keep the independent-project disclosure visible.
- [ ] **Review the actual public history.** Check tracked files, deleted files, tags and commit messages for personal details, credentials and captures. Include `AGENTS.md`, author and committer names, emails and co-author trailers. Run a local secret scan. Keep results private.
- [ ] Confirm which history and identity the owner wants public. A [GitHub noreply address](https://docs.github.com/en/account-and-profile/how-tos/email-preferences/setting-your-commit-email-address) changes future commits only. If earlier commits must stay private, prepare a separate reviewed source snapshot and retain the original repository privately. Preserve contributor credit.
- [ ] Run the [local checks](../CONTRIBUTING.md#check-a-change-locally) from the proposed public checkout. Confirm the owner, repository name, visibility and exact branch or tags before publishing.

## Review an export without local Git history

From a clean, reviewed commit, create a new staging directory and extract the tracked source tree into it. Run these commands at the repository root.

```sh
mkdir -p build/open-source
target=$(mktemp -d "$PWD/build/open-source/DiveKey.XXXXXX")
git archive --format=tar 'HEAD^{tree}' | tar -xf - -C "$target"
printf '%s\n' "$target"
```

The export contains no Git history, ignored build products or untracked files. Inspect the exported files and rerun the checks on a disposable copy. If you decide to publish a snapshot, preserve human credit and confirm the new repository's author address before its first commit. Keep the original checkout private.

## At launch

- [ ] Enable [private vulnerability reporting](https://docs.github.com/en/code-security/how-tos/report-and-fix-vulnerabilities/configure-vulnerability-reporting/configure-for-a-repository), confirm the reporting route in [SECURITY.md](../SECURITY.md) and verify the issue forms render.
- [ ] Check the first [CI run](../.github/workflows/ci.yml). It uses a [macOS 26 arm64 runner](https://docs.github.com/en/actions/reference/runners/github-hosted-runners#standard-github-hosted-runners-for-public-repositories) and pins [checkout](https://github.com/actions/checkout/releases/tag/v7.0.1) to its full commit. It builds locally on the runner and publishes no packages.
- [ ] Treat downloadable apps as a separate release. Keep development builds and signing keys private. Follow [Installing and releasing DiveKey](DISTRIBUTION.md) for self-signed releases with Sparkle updates, or [Apple’s Developer ID and notarization guidance](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) for notarized ones. Back up the certificate and update key outside the repository. Verify the final download on a clean Mac, including first-run permissions and voice-stop recovery.
