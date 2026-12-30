<img src="docs/images/icon.png" width="96" height="96" alt="DiveKey app icon">

# DiveKey

Control Skydive on your Mac from your AirPods or other Bluetooth headphones. Squeeze once to start talking. Squeeze again to stop listening while Skydive keeps working. No keyboard needed.

<img src="docs/images/demo.gif" width="800" alt="Animation: a squeeze on an AirPod turns Skydive voice on, Skydive works through a request, and a second squeeze turns the mic off while the work finishes.">

[Skydive](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac) is the part of ChatGPT for Mac that carries out tasks in your apps by voice or typing. DiveKey is a free, open-source menu bar app that puts its voice controls on your AirPods. A squeeze can also start dictation in Claude or ChatGPT. It is an independent project with no affiliation to OpenAI, Anthropic or Apple.

**Status: early preview · 0.3.0.** [Download the latest release](https://github.com/shiweis/divekey/releases/latest) for Apple silicon Macs with macOS 26 or later, or [build it from source](#build-and-test). The AirPods features are experimental. DiveKey works with AirPods and other Bluetooth headphones with a play/pause button. So far it has been tested only on AirPods Pro 2. Other models should work the same way but haven’t been confirmed yet. See [Tested devices](docs/GUIDE.md#tested-devices).

## What it does

- **Starts and stops Skydive voice** from an AirPods squeeze, a keyboard shortcut or the menu bar window. A regular start opens Skydive if needed.
- **Leaves the task running.** Stopping voice turns listening off. Skydive finishes what you asked.
- **Saves usage.** Skydive counts listening time toward your allowance, even when you are silent. Turning the mic off when you finish talking stops that.
- **Can dictate in Claude or ChatGPT instead.** Choose **Squeeze starts → Dictation in the app in front**, and a squeeze in Claude or ChatGPT starts and stops that app's own dictation. The stop squeeze sends the message too, unless you turn off **Send when dictation stops**. Anywhere else it still starts Skydive. This is experimental. See [Dictation in Claude or ChatGPT](docs/GUIDE.md#dictation-in-the-app-in-front).
- **Works from a DJI Mic too (experimental).** Turn on **DJI Mic button**, and one press on a DJI Mic Mini does what a squeeze does, recording from that mic. It needs the mic’s USB receiver and no AirPods. See [The button on a DJI Mic](docs/GUIDE.md#dji-mic-button).
- **Offers two gestures.** A single squeeze to start and stop, the default, or a double squeeze to start and a single squeeze to stop.
- **Takes media controls back.** When a music app claims the AirPods controls, DiveKey asks for them again.
- **Lowers other audio while you talk.** Music gets quieter during voice and fades back afterwards. This is on by default. Choose **Light**, **Medium** or **Strong** in **Settings**.
- **Can stop a forgotten task.** Turn on **Settings → Task limit** and DiveKey stops the Skydive task a set time after voice goes off, 15 minutes unless you change it, so it doesn’t keep using your allowance in the background. The limit is off by default and stops the task even if Skydive is still working. See [Why voice and task controls are separate](docs/GUIDE.md#why-voice-and-task-controls-are-separate).
- **Tells you what happened.** A rising chime means Skydive is ready to listen. A falling chime means voice stopped.
- **Shows its status beside Skydive.** A small **D** next to Skydive’s floating panel mirrors the menu bar icon, so you can see it when the menu bar icon is hidden behind the notch. When a squeeze dictates into Claude or ChatGPT, it sits at the lower right edge of that app’s window instead. Click it to open DiveKey.

<img src="docs/images/controls.png" width="510" alt="DiveKey's window on the Controls tab: Voice off, Start Voice and Stop Voice buttons, the AirPods controls switch turned on, the single squeeze gesture, Squeeze starts set to Skydive voice and the Send when dictation stops option.">

DiveKey's window opens from the **D** in the menu bar. **AirPods controls** is the main switch.

<img src="docs/images/badge.png" width="360" alt="DiveKey's round D badge, green, beside Skydive's floating Control computer panel.">

The badge beside Skydive’s floating panel. A green **D** means AirPods controls are on, and it turns into a red microphone while Skydive listens.

## Requirements

- An Apple silicon Mac with macOS 26 or later. Hardware tests so far ran on macOS 27.2.
- ChatGPT for Mac with Skydive, with its menus in English. Skydive is limited to some ChatGPT plans.
- Claude or ChatGPT for Mac, for [dictation in the app in front](docs/GUIDE.md#dictation-in-the-app-in-front).
- AirPods or other Bluetooth headphones with a play/pause button for the squeeze gestures. Only AirPods Pro 2 has been tested so far. Keyboard shortcuts and the window work with any headphones or none. See [Tested devices](docs/GUIDE.md#tested-devices).
- [Accessibility permission](docs/GUIDE.md#turn-on-accessibility) for live use, so DiveKey can choose Start Voice and Stop Voice in Skydive's Session menu, and press dictation shortcuts if you choose dictation in the app in front
- For the [DJI Mic button](docs/GUIDE.md#dji-mic-button), a DJI Mic Mini with its USB receiver, and Input Monitoring permission
- An administrator account for AirPods controls, which read the live system log. See [Permissions](docs/GUIDE.md#permissions).

## Quick start

1. [Download DiveKey](https://github.com/shiweis/divekey/releases/latest), unzip it, move **DiveKey.app** to **Applications** and open it. The first time, macOS asks you to allow it, as described below. Click the **D** in the menu bar to open its window.
2. Click **Enable Accessibility…** and turn on DiveKey in **System Settings → Privacy & Security**. If DiveKey still says Accessibility needed after a rebuild, [remove the old entry](docs/GUIDE.md#stale-accessibility).
3. Open Skydive, choose your AirPods or other Bluetooth headphones as the Mac's sound output and turn on **AirPods controls**. The app calls them AirPods controls whatever headphones you use.
4. Squeeze either AirPod once and wait for the rising chime before you speak. Squeeze once more to stop.

**Start Voice** and the keyboard shortcuts work too, with or without AirPods. To try the gestures without touching Skydive, turn on **Dry run** in **Diagnostics → Advanced**.

Releases are not notarized by Apple. macOS blocks the first launch: click **Done**, then open **System Settings → Privacy & Security**, click **Open Anyway** next to the DiveKey message and confirm with your password. If macOS asks once more, click **Open**. After that, DiveKey updates itself. [Install a published build](docs/DISTRIBUTION.md#install-a-published-build) has every step, including the checksum.

The [guide](docs/GUIDE.md) covers [permissions](docs/GUIDE.md#permissions), AirPods controls, every setting and troubleshooting. The [findings log](docs/FINDINGS.md) records what hardware tests showed about AirPods, macOS and Skydive.

## Good to know

- While voice is on, Skydive can hear you, see your screen and take actions. Check that voice stopped when it matters. If in doubt, choose **Session → Stop Voice** in Skydive.
- A single-squeeze start needs a matching Bluetooth command, so taking out an earbud won’t start voice. Another Bluetooth remote could, and a missed system log entry can drop a real squeeze. If that happens often, choose double squeeze in **Controls → Gesture**. With double squeeze, any Next media command can start voice while AirPods controls are on, including one from a keyboard media key.
- When AirPods connect while AirPods controls are off, DiveKey asks whether to turn them on, under its status beside Skydive’s panel or the menu bar icon, or in the top right corner when neither is shown. It never turns them on without asking. **Don’t ask again** stops the question, and **Settings** brings it back. See [When AirPods connect](docs/GUIDE.md#when-airpods-connect).
- AirPods controls pause when the Mac or its display sleeps, when the screen locks and when DiveKey quits. They come back by themselves once the Mac is in use again, AirPods are its sound output and Skydive is open with voice off. The Advanced controls without auto-reclaim and a dry run stay off until you turn them on again.
- DiveKey depends on Skydive's menu names and on macOS behavior that Apple does not document. An update to either can break a feature. Optional features switch themselves off when their signal disappears.

## Privacy

DiveKey has no telemetry, speech recognition, microphone permission request or audio input stream. Its only network use is checking GitHub for updates, which it asks about on the second launch. You can also check by hand. Builds from source without an update key never check. Skydive itself handles the microphone and the screen. When a squeeze dictates, Claude or ChatGPT records and transcribes, and DiveKey reads only that app's dictation shortcut from its settings file. Some optional features read timestamps from filtered macOS system logs and discard the log text. Accessibility grants broad control over apps, so review the source before granting it. See [Privacy and limitations](docs/GUIDE.md#privacy-and-limitations) for each feature.

## Build and test

You need a Mac with a recent Xcode toolchain. The first build downloads [Sparkle](https://sparkle-project.org) 2.11.0, the update framework, from GitHub and checks its SHA-256 checksum. Everything else uses macOS frameworks.

```sh
./test.sh     # synthetic tests; no AirPods, Skydive or permissions needed
./build.sh    # builds build/DiveKey.app with an ad hoc signature
```

The build also writes debug symbols to `build/DiveKey.app.dSYM`. It is not notarized. A rebuild or move can require allowing Accessibility for the new copy again. See [If DiveKey still says Accessibility needed](docs/GUIDE.md#stale-accessibility). Set `SIGN_IDENTITY` to use your own signing identity.

Two optional diagnostics build with `./build-stem-probe.sh` ([AirPods probe](Tools/StemProbe/README.md)) and `./build-progress-probe.sh` ([Skydive probe](Tools/ProgressProbe/README.md)). Release packaging is described in [docs/DISTRIBUTION.md](docs/DISTRIBUTION.md).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for local checks and how to report a bug without sharing private data. If you try DiveKey with headphones other than AirPods Pro 2, [report your device](https://github.com/shiweis/divekey/issues/new?template=device.yml), whether it worked or not. Report security issues [privately](SECURITY.md).

## License

[MIT](LICENSE)
