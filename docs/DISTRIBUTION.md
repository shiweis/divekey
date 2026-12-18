# Installing and releasing DiveKey

## Install a published build

These instructions apply once the project publishes a signed release. For now, you can [build from source](../README.md#build-and-test). The app targets **Apple silicon and macOS 26 or later**. Live controls require Skydive with its English Session menu.

1. From the project's official release page, download the `DiveKey-<version>-<build>-arm64.zip` asset and its matching `.zip.sha256` file. Keep both files together. Skip source archives and any file marked `dry-run`.
2. To check the download, open Terminal in that folder and run the command below using the actual filename. Expect `OK`. A checksum detects damaged downloads. Check the publisher shown by macOS against the release notes as well.

   ```sh
   shasum -a 256 -c DiveKey-0.1.28-29-arm64.zip.sha256
   ```

3. For an update, confirm voice is off in Skydive, disarm controls and quit DiveKey. Unzip the download, drag **DiveKey.app** to **Applications** and open it there. If verification fails or macOS blocks the app, stop and report it to the maintainer. Keep Gatekeeper enabled.
4. Look for **D** in the menu bar. Confirm **Practice only** is on before trying shortcuts or gestures. **Voice test** starts real Skydive voice and requires leaving Practice first. Follow the [setup guide](GUIDE.md#start-here) before granting Accessibility or trying live voice. Check permissions and Open at Login again after upgrading.

## Rehearse packaging locally

On Apple silicon, use a recent Xcode toolchain with the macOS 26 SDK or newer. From the repository root run

```sh
./scripts/distribute.sh --dry-run
```

This runs the tests, builds a clean app with Hardened Runtime and an ad hoc signature, creates a ZIP, extracts it and checks the architecture, signature and SHA-256 checksum. Each run gets its own folder under `build/distribution-smoke/`. It ignores `SIGN_IDENTITY`, requests no timestamp, submits nothing and skips Gatekeeper assessment. Keep these rehearsal files local. The usual `./build.sh` still supports ad hoc and local development signing.

## Prepare a release as maintainer

1. Complete the [public repository checklist](OPEN_SOURCE.md). Start from a clean, reviewed commit. Update the three-part version and increment the integer build number in `Info.plist` before committing. Confirm the approved root `LICENSE` and any required `NOTICE` are present. Packaging copies these files into the app before signing. Run the rehearsal on this commit.
2. Use a Mac with [Developer ID Application](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/) signing credentials and the corresponding private key. Obtaining a certificate requires [Apple Developer Program membership](https://developer.apple.com/help/glossary/developer-id-certificate/). Confirm the legal name and team identifier that the signature will disclose. Check that the active Xcode toolchain includes `notarytool` and `stapler`.
3. If needed, create a [Keychain profile for notarization](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow) once using the interactive command below. Keep passwords, keys and credentials out of the repository and command history.

   ```sh
   xcrun notarytool store-credentials "DiveKey"
   ```

4. **The following command contacts Apple for a secure timestamp and submits the app to Apple for notarization.** Replace the example identity with the full certificate name and use your Keychain profile. This command does not publish a release.

   ```sh
   SIGN_IDENTITY='Developer ID Application: Your Name (TEAMID)' \
   NOTARY_PROFILE='DiveKey' ./scripts/distribute.sh --notarize
   ```

The script reruns tests, uses [Apple's distribution signing options](https://developer.apple.com/documentation/xcode/creating-distribution-signed-code-for-the-mac) and waits for `Accepted`. Following [Apple's notarization workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow), it staples the ticket to the app and creates a fresh ZIP with `ditto`. It extracts that final ZIP, validates the signature and ticket, runs `spctl` and checks the checksum. Each attempt has a separate folder under `build/distribution/`. Keep `notarization.json` private. Use its submission ID with `xcrun notarytool log <id> --keychain-profile DiveKey` to investigate failures or warnings.

## Before publishing

- Test the exact ZIP on a [fresh Mac or VM](https://developer.apple.com/forums/thread/130560). Download through Safari to exercise Gatekeeper, disconnect before first launch to check the stapled ticket and follow the install steps above. Repeat with an upgrade from the previous release when available.
- Check Practice, accessibility prompts, keyboard controls and quit. On a test Mac with consent, verify live voice starts and stops, including manual recovery in Skydive. Retest optional AirPods controls and audio lowering. Document unsupported setups and experimental behavior. [Notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) checks for malicious software and signing issues. It does not certify these features.
- After approval, publish only the verified ZIP and matching checksum as binary release assets alongside the corresponding source tag. Include the supported systems, publisher, team ID, checksum, installation steps and known limitations in the release notes. Never modify the app or repackage the ZIP after validation.
