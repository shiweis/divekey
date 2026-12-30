# Contributing to DiveKey

A useful bug report can be as short as “Double squeeze started a dry run, but during live voice my single squeeze skipped a song.” Include the DiveKey and macOS versions, controls you enabled, input and output types, and how you confirmed voice was off. Report possible security issues [privately](SECURITY.md).

**Tried other headphones?** [Open a device report](https://github.com/shiweis/divekey/issues/new?template=device.yml) for any AirPods or headphones not listed under [Tested devices](docs/GUIDE.md#tested-devices), whether they worked or not. Name the model, not your device’s name, and start with a dry run.

Keep private material out of issues, commits and pull requests. Summarize what happened in your own words. Leave out device names, account details, screenshots, transcripts, raw logs, captures and signing files.

## Check a change locally

Use an Apple silicon Mac with macOS 26 or later and a current Swift toolchain. From the repository root, run

```sh
./test.sh
SIGN_IDENTITY=- ./build.sh
./build-stem-probe.sh
./build-progress-probe.sh
```

These commands run synthetic tests, build the app with an ad hoc signature and compile the standalone diagnostics. They don't require AirPods, Skydive, Accessibility access or signing credentials. The first build downloads Sparkle 2.11.0 into `build/` with `scripts/fetch-sparkle.sh`, which checks a pinned SHA-256 checksum. To update Sparkle, change the version and checksum there together and read its release notes. Build into a separate checkout if you run an authorized copy from `build/`. Replacing a running app can disrupt controls and require new permissions. If Accessibility stops working after a rebuild, see [the guide](docs/GUIDE.md#stale-accessibility).

The tests use synthetic media commands, state snapshots, motion traces, log records and PacketLogger files. The controller suite runs with virtual time, a simulated Skydive menu, mock gestures, simulated microphone routes and injected audio gain calls. It covers both gesture modes, the dry-run voice lockout, buttons and shortcuts while AirPods controls are on, successive sessions, the one-second restart guard, a long idle interval, loss and recovery of the listening badge, dry-run expiry, stop failures, device loss, same-pair recovery, cancellation during a handoff, AirPods controls pausing and coming back across sleep, lock and relaunch, when connecting AirPods asks about the controls and what Turn on waits for, temporary microphone selection, volume restoration, a missed or persistent Skydive closed reading, the calm closed status and squeezes that start and stop dictation in Claude or ChatGPT, with the shortcut read from each app's settings and the Mac's microphone borrowed when that option is on. It also covers the DJI Mic button with a simulated receiver input. The adapter suite feeds a synthetic accessibility tree to the Skydive status scan and Session menu parser, and checks process lookup, headphone matching and the silent player's audio format. The tests also cover task limit preferences, cancellation, timing and the one-minute mic-on beep. They check waveform amplitude without playing audio. They do not require running Skydive, speaking, or granting Accessibility.

## Keep the controls predictable

- Use explicit voice commands. Stopping voice must leave a running task alone. Keep delayed task cancellation separate and opt-in. Check voice, task availability and busy indicators before using **Stop Skydive**. Never repeat an attempted task cancellation. A failed voice stop needs a visible warning and a way to retry.
- Keep idle work small. Explain any new permissions, data reads, audio activity or background work.
- Add a failing case for a bug where practical. Use synthetic inputs in `Tests/`. Hardware observations belong in the [findings log](docs/FINDINGS.md) with the versions and limits of the test. Name an app, song or video only if the finding depends on it.
- Submit a focused change, update the [README](README.md), the [guide](docs/GUIDE.md) and other relevant docs, and list checks you ran. Identify any third-party code or assets and their licenses.

Hardware testing is optional. Use a dry run first (**Diagnostics → Advanced → Dry run**). **The two-second voice test requires turning Dry run off and starts real voice.** Skydive can hear nearby speech, see the screen and act. If voice may still be on, choose **Session → Stop Voice** in Skydive and check the microphone indicator.
