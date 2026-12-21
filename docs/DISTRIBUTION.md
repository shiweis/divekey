# Installing and releasing DiveKey

## Install a published build

Download the latest release from [GitHub](https://github.com/shiweis/divekey/releases/latest), or [build from source](../README.md#build-and-test). The app targets **Apple silicon and macOS 26 or later**. Live controls require Skydive with its English Session menu.

Releases are **not notarized by Apple**. Each one is signed with the project's own certificate, so macOS blocks the first launch until you allow it once in System Settings. Later updates install from inside DiveKey and open normally.

1. From the project's official [release page](https://github.com/shiweis/divekey/releases), download the `DiveKey-<version>-<build>-arm64.zip` asset and its matching `.zip.sha256` file. Keep both files together. Skip source archives and any file marked `dry-run`.
2. To check the download, open Terminal in that folder and run the command below using the actual filename. Expect `OK`. A checksum detects damaged downloads.

   ```sh
   shasum -a 256 -c DiveKey-0.3.0-31-arm64.zip.sha256
   ```

3. For an update by hand, confirm voice is off in Skydive, turn off AirPods controls and quit DiveKey. Unzip the download, drag **DiveKey.app** to **Applications** and open it there.
4. macOS says it can't verify DiveKey. Click **Done**, not **Move to Trash**.
5. Open **System Settings → Privacy & Security** and scroll to **Security**. Next to the message about DiveKey, click **Open Anyway** and confirm with your login password. If macOS shows the warning once more, click **Open**. The button appears for about an hour after you tried to open the app. See [Apple's instructions](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unknown-developer-mh40616/mac) for details. Keep Gatekeeper enabled and don't remove the quarantine attribute by other means. If the checksum fails, stop and report it to the maintainer.
6. Look for **D** in the menu bar. Follow the [setup guide](GUIDE.md#start-here) before granting Accessibility or trying live voice. [Permissions](GUIDE.md#permissions) explains each switch in System Settings. To try shortcuts or gestures without touching Skydive, turn on **Diagnostics → Advanced → Dry run** first. **Test voice (2 s)** starts real Skydive voice. Check **Open DiveKey at login** again after upgrading by hand.

### Updates

DiveKey uses [Sparkle](https://sparkle-project.org) to update itself. On the second launch it asks whether to check for updates automatically. You can also choose **DiveKey → Check for Updates…** while its window is open. Sparkle shows a scheduled update right away only near launch with no session running. Otherwise DiveKey doesn't interrupt and shows an **Update** button in its window's title bar. Installing an update quits DiveKey through its normal quit path, which stops voice first.

Every update must carry the project's EdDSA signature, and the feed itself is signed. DiveKey refuses anything else. Because every release uses the same signing certificate, the Accessibility permission carries over to the new version.

## Rehearse packaging locally

On Apple silicon, use a recent Xcode toolchain with the macOS 26 SDK or newer. From the repository root run

```sh
./scripts/distribute.sh --dry-run
```

This runs the tests, builds a clean app with Hardened Runtime and an ad hoc signature, creates a ZIP, extracts it and checks the architecture, signature, embedded Sparkle framework, debug symbols and SHA-256 checksum. Each run gets its own folder under `build/distribution-smoke/`. It ignores `SIGN_IDENTITY`, requests no timestamp, submits nothing, writes no appcast and skips Gatekeeper assessment. The rehearsal app is for packaging checks only. Don't install it. Keep these files local. The usual `./build.sh` still supports ad hoc and local development signing.

## Set up release signing once

Releases without a Developer ID need two keys on the release Mac. Run

```sh
./scripts/setup-release-signing.sh
```

1. **A self-signed code signing certificate** named `DiveKey Self-Signed`. Signing every release with the same certificate gives the app a stable designated requirement (`certificate leaf = H"…"`), so macOS keeps the Accessibility grant after an update. The script creates it with `/usr/bin/openssl`, imports it into your login Keychain and lets only `codesign` use the private key. macOS lists the certificate as not trusted. That is expected. The first signing asks for your login password: choose **Always Allow**.
2. **A Sparkle EdDSA key** under the Keychain account `divekey`, created with Sparkle's `generate_keys`. The script writes the public key to `SUPublicEDKey` in `Info.plist`. Commit that change. Installed copies then accept only updates signed with the private key.

The script asks for a password to protect the certificate backup and offers to export the update key. Both go to `~/DiveKey Signing Backup`, outside the repository. **Move that folder's contents to a password manager or an encrypted drive, then delete the folder. Never commit or upload these files.** The repository ignores common key and certificate file types, but don't rely on that.

**Losing either private key strands installed copies.** Without the update key, no installed copy accepts another update and every user has to download a new build by hand. Without the certificate, a new one changes the designated requirement and every user has to grant Accessibility again. To restore both on another Mac, double-click the `.p12` backup, then run Sparkle's `generate_keys --account divekey -f <key file>`. The script prints the full path. Run the setup script again at any time. It reuses what it finds and never replaces an existing key in `Info.plist`.

## Publish a release

1. Complete the [public repository checklist](OPEN_SOURCE.md). Start from a clean, reviewed commit. Update the three-part version and increment the integer build number in `Info.plist` before committing. Sparkle compares the build number, so it must grow with every release. Confirm the root `LICENSE` and any required `NOTICE` are present. Packaging copies these files into the app before signing. Run the rehearsal on this commit.
2. Build, verify and sign the update feed:

   ```sh
   ./scripts/distribute.sh --unsigned
   ```

   The script reruns the tests and builds with your certificate, without Hardened Runtime. Hardened Runtime's library validation would refuse to load Sparkle without a Team ID, and only notarization requires it. It checks that the app, Sparkle and its helpers carry the same signature, that the designated requirement pins the certificate and that the debug symbols match. It zips the app, extracts and verifies the ZIP again and writes the checksum. Then it signs the ZIP with your update key and writes `appcast.xml` describing this one release, with the feed signature embedded. macOS may ask to let `sign_update` and `generate_keys` read the key from your Keychain. To include release notes in the update window, set `RELEASE_NOTES` to an HTML fragment file. Each run gets its own folder under `build/release/`.
3. On GitHub, create a release with the tag `v<version>`, matching `CFBundleShortVersionString`. Upload the ZIP, its `.sha256` file and `appcast.xml`. Optionally attach `DiveKey-<version>-<build>-arm64.dSYM.zip` too, or keep it to read crash reports later. It holds debug symbols for this exact build and no local paths. Publish the release as the latest release, not a pre-release. Installed copies read `https://github.com/shiweis/divekey/releases/latest/download/appcast.xml`, so **the latest release must always include its `appcast.xml`**. Never edit an uploaded ZIP or appcast. Build a new release instead.
4. Install the previous release on a test Mac, choose **Check for Updates…** and confirm the update installs, relaunches and keeps Accessibility.

## Developer ID and notarization

A notarized release opens without the Open Anyway step. It needs [Apple Developer Program membership](https://developer.apple.com/help/glossary/developer-id-certificate/).

1. Use a Mac with [Developer ID Application](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/) signing credentials and the corresponding private key. Confirm the legal name and team identifier that the signature will disclose. Check that the active Xcode toolchain includes `notarytool` and `stapler`. The update key setup above still applies.
2. If needed, create a [Keychain profile for notarization](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow) once using the interactive command below. Keep passwords, keys and credentials out of the repository and command history.

   ```sh
   xcrun notarytool store-credentials "DiveKey"
   ```

3. **The following command contacts Apple for a secure timestamp and submits the app to Apple for notarization.** Replace the example identity with the full certificate name and use your Keychain profile. This command does not publish a release.

   ```sh
   SIGN_IDENTITY='Developer ID Application: Your Name (TEAMID)' \
   NOTARY_PROFILE='DiveKey' ./scripts/distribute.sh --notarize
   ```

The script reruns tests, uses [Apple's distribution signing options](https://developer.apple.com/documentation/xcode/creating-distribution-signed-code-for-the-mac) and waits for `Accepted`. Following [Apple's notarization workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow), it staples the ticket to the app and creates a fresh ZIP with `ditto`. It extracts that final ZIP, validates the signature and ticket, runs `spctl`, checks the checksum and writes the signed appcast. Each attempt has a separate folder under `build/distribution/`. Keep `notarization.json` private. Use its submission ID with `xcrun notarytool log <id> --keychain-profile DiveKey` to investigate failures or warnings. Publish as described above. Switching from the self-signed certificate to Developer ID changes the designated requirement, so users grant Accessibility once more after that update. Keep signing updates with the same EdDSA key.

## Before publishing

- Test the exact ZIP on a [fresh Mac or VM](https://developer.apple.com/forums/thread/130560). Download through Safari to exercise Gatekeeper and follow the install steps above. For a notarized build, disconnect before first launch to check the stapled ticket. Repeat with an update from the previous release when available.
- Check Dry run, accessibility prompts, keyboard controls, Check for Updates and quit. On a test Mac with consent, verify live voice starts and stops, including manual recovery in Skydive. Retest optional AirPods controls and audio lowering. Document unsupported setups and experimental behavior. [Notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) checks for malicious software and signing issues. It does not certify these features.
- In the release notes, include the supported systems, checksum, installation steps with Open Anyway, and known limitations. Never modify the app or repackage the ZIP after validation.
- The project website's download instructions need the same Open Anyway steps.
