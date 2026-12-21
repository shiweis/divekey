# Findings from hardware tests

DiveKey leans on behavior that Apple and OpenAI do not document. This log records what we observed on real hardware and which part of the app depends on each finding. For setup and controls, see the [guide](GUIDE.md).

**Scope.** Every result comes from one setup on 16 and 17 December 2026: one Apple silicon Mac on macOS 27.2.1, one pair of AirPods Pro 2 (firmware 9B47), DiveKey 0.1.4 to 0.1.28, a third-party music app and a browser video as the other audio. Times come from DiveKey's event list and filtered system logs. Treat them as observations on one setup, not guarantees. Raw logs, recordings and captures stay out of the repository.

## How a squeeze reaches the Mac

- **A squeeze is a media command.** A double squeeze arrives as Bluetooth AVRCP Next and a single squeeze as Pause. `bluetoothd` hands each one to MediaRemote itself within 0.10 to 0.19 ms, and `mediaremoted` sends it to a single player 1.35 to 4.17 ms after the Bluetooth log entry.
- **Only the Now Playing app gets it.** [Apple routes controls to the Now Playing app](https://developer.apple.com/documentation/mediaplayer/handling-external-player-events-notifications). DiveKey keeps a silent player running to hold that position. A keyboard event filter never sees the command, and a command already sent to another player cannot be cancelled.
- **During voice, a single squeeze becomes Bluetooth mute.** Once the microphone is open, `bluetoothd` logs `Received Software Mute (control cmd 0x27)` and no media Pause arrives. In the first test DiveKey sent Stop Voice 33 ms after that event and verified voice off 1.11 s after it. **Stop on mute press** exists for this, and hands-free requires it.
- **The command carries no side.** Neither the media event nor the Bluetooth log entry says which earbud was squeezed. See [Left or right earbud](#left-or-right-earbud).

## Who holds Now Playing

- **Claiming works once.** DiveKey registers media handlers, publishes a paused state, starts its silent player and publishes a playing state. macOS then moved Now Playing from the music app to DiveKey with no repeated claim and no volume change. Music kept playing through the gestures.
- **Another player takes it back when it starts or changes tracks.** The music app regained Now Playing about 3 ms after reporting Playing. On a track change it reported Paused for about 57 ms, then regained Now Playing about 4 ms after Playing. The next squeeze skipped a song each time. The filled menu bar icon only shows that the silent player is running. It cannot show who receives Next.
- **Automatic reclaim gets it back in about 0.3 s.** The other player held Now Playing for 265 ms after Play was pressed, 279 ms after a track ended naturally and 299 ms after Next was chosen in its menu. A browser video (Chrome) held it for 295 and 270 ms. One request from DiveKey was enough each time, and the brief pause and resume of its silent player did not pause the video. **A squeeze inside that gap can still skip a song.** These tests do not establish a maximum recovery time. Reclaim reads an undocumented `mediaremoted` log message that could change or be redacted.
- **One arming lasts across sessions.** Three live sessions in a row, including a natural track change between them, needed no manual rearming and skipped no track.
- **Idle pass-through is unverified.** An extra Pause reached idle DiveKey, which declined it, and the music kept playing. Whether declined commands reliably reach the other app is not established.

### Switching devices

When an iPhone took the AirPods, the Mac kept reporting them as its output. DiveKey stayed armed, declined 27 Pause commands while idle and started no session. Playing music on the Mac brought the AirPods back, and Now Playing returned to DiveKey 0.70 s after leaving it. Switching the Mac to its speakers and back left a 3.55 s gap, after which **Resume on return** rearmed and the next gestures worked. Both checks used double squeeze in Practice. Single squeeze across a handoff is untested.

### Losing the AirPods during launch

While DiveKey launched Skydive from closed, a second Pause reached it 2.26 s after the first with no matching Bluetooth command. The Mac then moved input and output away from the AirPods for about two seconds. DiveKey reported an unconfirmed stop and disarmed, and later commands went to the music app. The logs do not explain the route change.

## Earbud removal versus a squeeze

- **Taking an earbud out sends Pause, and putting it back sends Play.** In 0.1.15 a removal while idle started Practice, because single squeeze mode treated every Pause alike.
- **The Bluetooth log tells them apart.** For each deliberate squeeze, `bluetoothd` logged an incoming AVRCP Pause before the media dispatch. For each removal there was no incoming AVRCP Pause, and an out-of-ear change came 68 to 81 ms before the dispatch.
- **Since 0.1.16 a single-squeeze start needs a matching Bluetooth command.** The command must precede the media event by at most 120 ms, and DiveKey waits up to 500 ms for the log entry. In Practice and in live voice, removal while idle was ignored with "No matching Bluetooth squeeze", reinsertion never started voice, and removal during a session stopped it. Stops need no match.
- **Limits.** A missed or delayed log entry can block a real squeeze. A different Bluetooth remote could supply a match. Removal stops voice only because macOS sends Pause, which is not guaranteed.

## Start and stop timing

| Skydive at start | Squeeze to confirmed voice |
| --- | ---: |
| Open, went straight to Listening | 0.71 to 1.25 s |
| Open, slower start (Connecting shown where we recorded it) | 3.66 to 4.59 s |
| Fully closed | 9.35 s |

- **Stops confirm in about 0.8 to 1.5 s** from the stop request.
- **Core Audio can report idle input during live voice.** Skydive's Session menu and listening control showed voice on while Core Audio reported idle. DiveKey therefore confirms a start from Stop Voice plus either the listening control or active input, and never from Core Audio alone.
- **Skydive can record through macOS screen capture.** On 17 December 2026, Skydive 26.1214 turned on the microphone through ScreenCaptureKit about 3.8 s after Start Voice. The system log shows `replayd`, the screen-capture service, capturing the AirPods mic for Skydive, so Core Audio credited the input to `replayd` and DiveKey read Skydive's input as idle. No listening control was found either. DiveKey 0.1.28 waited 13 s, sent Stop Voice while Skydive was still listening, and turned AirPods controls off. This probably explains the stalled start below. DiveKey now counts the screen-capture mic as Skydive's when it was off as the start began and comes on after Stop Voice appears. A capture that was already running for another app never confirms voice.
- **A start can stall.** Once, Skydive offered Stop Voice and the AirPods input became active, but listening was never confirmed. DiveKey requested a safety stop after 13.2 s, confirmed voice off and disarmed.

### A false "Skydive closed" reading

During one live session a status check reported Skydive closed. The next check, 63 ms later, saw Stop Voice again, and the Skydive process had been running since before the test. The single failed lookup had already triggered a safety stop and released dimming. The cause is unknown. A likely factor is that DiveKey reads the macOS app list on a background queue, and macOS updates that list on the main run loop. After 0.1.28, DiveKey confirms a missing app with the last Skydive process ID and its executable path, and acts on a closed reading during live voice only after it persists for one second.

## Chimes and Bluetooth call audio

Opening the AirPods microphone switches them to call audio. A chime that plays before the switch finishes can be lost.

| Earlier start | Listener | Chime logged | Call audio started |
| --- | --- | ---: | ---: |
| Showed Connecting | Missed it | +455 ms | +814 ms |
| Direct start | Heard it | +248 ms | −22 ms |
| Showed Connecting | Not recorded | +406 ms | +746 ms |
| Showed Connecting | Not recorded | +478 ms | +878 ms |

Times count from the first dimming request. The rising pair lasts 365 ms.

- **Since 0.1.26 the ready chime waits for call audio.** When DiveKey launches Skydive or sees Connecting with AirPods as input and output, it watches `bluetoothd` (subsystem `com.apple.bluetooth`, category `Server.Audio`) for `HFP Stream State: Start Advanced Transport: `. The chime plays 100 ms after that event and never sooner than 220 ms after a dimming request. If the event is missing, DiveKey waits 1.05 s after confirming voice.
- **Live check.** Launching from closed, the chime played about 128 ms after call audio started, 10.38 s after the squeeze. With Connecting it played about 116 ms after call audio, 4.81 s after the squeeze. On a direct start call audio was already active, so the chime followed dimming by 254 ms, 1.46 s after the squeeze. The listener heard the chime on the launch from closed.
- **A squeeze start can outrun the switch.** On 21 December 2026, in four squeeze starts with Skydive already open, call audio was ready 1.09 to 4.30 s after the squeeze, and the AirPods passed no sound for about 0.8 s before that. Twice the chime started 0.49 s and 0.18 s before call audio was ready and was cut off: once Skydive never showed Connecting, so nothing waited, and once the 1.05 s fallback ran out first. Twice it started 0.12 s after and was heard whole. A squeeze reaches the Mac as a media command only while the AirPods play media audio, so the switch is always still ahead of a squeeze start. Since 0.3.0 every squeeze start watches for the event, waits up to 2.5 s for it after voice is confirmed, and no longer lets an early event expire. Keyboard and button starts keep the earlier rule, because call audio can already be active there.
- **Chimes and dimming.** A rising chime that began together with the 0.2 s dimming ramp sounded quiet. In 0.1.12 we moved it to about 250 ms after the dimming request, and audio is restored about 465 ms after the 395 ms falling chime starts. The listener rated both clear.
- **The soft tap** is logged 19 to 28 ms after a start is accepted. It can be hard to hear over music.

## The AirPods microphone changes the music

- **The output changes mode.** When voice opens the AirPods microphone, the output switches from 48 kHz to 24 kHz and back afterwards. The Mac's output level reads 50% during call audio and returns to the earlier media level, for example 34% → 50% → 34%. The level the AirPods reported for media was the same before and after.
- **The music stream drops out briefly.** We recorded gaps of 0.42 to 0.50 s entering call audio and 0.67 to 0.75 s returning to music, with dimming on or off.
- **Music mode returns late.** The media level came back 1.0 to 1.3 s after voice was confirmed off, and Bluetooth reported music mode active about 0.4 to 0.5 s after that. A fade that starts earlier is wasted. With the AirPods microphone, DiveKey now waits at least 2.1 s and for a second of stable level readings, proceeds after 4 s regardless, then reapplies dimming, holds 350 ms and fades back.
- **The Mac microphone avoids all of this.** With the built-in microphone as input and AirPods as output, there was no switch to call audio and the output level held steady. **Use Mac microphone** verified the built-in input 41 ms before sending Start Voice and restored the AirPods input 57 ms after confirming voice off. The listener heard a smooth return in every session where it could be judged.
- **Level readings can disagree.** After downward volume swipes on the AirPods, Bluetooth reported 43%, 37% and 31% while the Mac had shown 27%.

## Dimming other audio

- **The request is stronger than its number.** DiveKey asks the undocumented `AudioDeviceDuck` for a gain of 0.25 on Strong and 0.5 on Medium. In the recorded music stream that was about 24 dB and 12 dB lower. In Practice the recorded level fell from −8.6 dBFS to about −33 dBFS.
- **The fade back has no overshoot in the recording.** After the return gap the music stayed low for about a second and rose over about 2.5 s. On Strong, 167 consecutive 50 ms windows matched the reference with correlations above 0.96 and a largest increase of 0.017 dB. On Medium, 208 windows stayed above 0.98 with a largest increase of 0.004 dB. Replayed afterwards, 11 to 12 seconds matched the earlier recording sample for sample.
- **It can still sound loud.** In several earlier sessions with the AirPods microphone, the listener heard the music come back louder or abruptly. The software levels do not explain it. The contrast after strong dimming is one possible cause. The listener found Medium smoother and comfortable. We did not measure sound at the ear.
- **It applies to everything on that output.** A browser video softened and returned as well, and its own volume slider stayed at 100%.
- **How we measured.** With the listener's permission, a separate local diagnostic recorded only the music app's audio at 48 kHz stereo. It saved no microphone audio or screen video. DiveKey has no recorder.

## What Skydive shows about a task

- **Stop Skydive says little.** The command became available while voice was still connecting. After a short answer had finished, it was still offered about 148 s later with no Working or Thinking label. Choosing it once disabled it two seconds later.
- **No busy label while text is arriving.** During a long writing task, 312 samples over 70 s all showed no busy label while the listener watched text appear. The command first appeared disabled after 65.4 s. For this reason 0.1.24 removed the wait-if-busy option, and the task time limit can interrupt unfinished work.
- **Accessibility does not expose progress.** The [progress probe](../Tools/ProgressProbe/README.md) watched two long writing tasks, completing 308 of 312 and 307 of 308 interface scans. It saw no growing text ranges, no text change notifications, no busy flag and no progress indicator. One small label disappeared about a quarter of a second before the command became disabled, 86.9 s and 80.6 s after voice stopped. A separate check of screen refresh regions did not track new lines either.
- **Availability after voice varies.** After a silent session the command was still available 81 s later. After a session with speech it was disabled within about eight seconds. Neither shows whether Skydive was working or using allowance.

### Task time limit

With a one-minute limit, the task finished first. The command was disabled at 56.7 s, DiveKey logged **Auto-stop canceled** at its deadline check and sent nothing. With a temporary 40-second limit, DiveKey checked at 40.52 s, rechecked and sent **Stop Skydive** once at 41.55 s, and confirmed the command disabled at 43.67 s. The listener saw the writing stop midway.

## Left or right earbud

With no music playing, ten double squeezes produced ten Bluetooth Next commands and none identified a side. One timing pattern did: at least one `UARPDataOverAACP` message within a second of Next meant left, and none meant right.

| Trial | Actual order | Messages within 1 s of each Next | Result |
| --- | --- | --- | --- |
| Calibration | L R R L | 6, 0, 0, 6 | Chose the rule |
| Blind check | R R R L R L | 0, 0, 0, 6, 0, 6 | Predicted all six before disclosure |

This is a correlation in one session. The messages do not identify the earbud, and missing records would look like a right squeeze. DiveKey never uses it. The raw stem report the [stem probe](../Tools/StemProbe/README.md) can decode from a packet capture never appeared in these logs.

## Dictation in Claude and ChatGPT

On 20 December 2026, on the same Mac, a probe built from DiveKey's own key press and microphone check tested [dictation in the app in front](GUIDE.md#dictation-in-the-app-in-front). It pressed the shortcuts directly, without a squeeze or the DiveKey window.

- **Claude 19.39161.4.** ⌘D posted to Claude's process turned dictation on. Core Audio showed `com.anthropic.claudefordesktop.helper` recording 1.00 s after the press. A second ⌘D turned it off within 0.11 s.
- **ChatGPT 26.1215.41732**, bundle `com.openai.codex`. With ChatGPT already in front, ⇧⌘D posted to its process turned dictation on. `com.openai.codex.helper` was recording 0.33 s after the press and stopped within 0.01 s of the second press.
- **ChatGPT needs focus in its message box.** In an earlier run the probe brought ChatGPT forward from a macOS alert without clicking anywhere, and ⇧⌘D did nothing, whether posted to the app or as a system-wide key press. Pressed by hand in the message box, it worked. ChatGPT ignores the shortcut while another text field has focus, without an active message box, or when dictation isn't available, so which of these applied is unknown.
- Apple's speech service, `com.apple.CoreSpeech`, also used the microphone during and after the Claude run. DiveKey counts only the app and its helpers.
- **A squeeze in call audio shows a macOS banner.** On 21 December 2026, with AirPods Pro 2 as input, a squeeze to stop ChatGPT dictation arrived as a mute press. DiveKey stopped dictation, and the mic went off 2 to 3 s later. macOS also passed the mute to ChatGPT's recording helper, logged that it "has not set an input mute handler block therefore cannot mute", played a reject tone and showed **Cannot control mic with AirPods Pro**. Claude has no AirPods mute support either. Skydive has none, yet showed no banner in earlier sessions, most likely because it records through the screen-capture service rather than its own process. With **Use the Mac's microphone** on, dictation records from the built-in microphone, which keeps the AirPods out of call audio and avoids the banner.
- **Where the apps keep the shortcut**, read from the app code on 21 December 2026. Claude stores `preferences.dictationShortcut` in `~/Library/Application Support/Claude/claude_desktop_config.json` as `"default"` (⌘D), `"off"` or `{"accelerator": "Shift+Command+D"}`. Its separate `quickEntryDictationShortcut` is the global Quick Entry key, not the chat shortcut. ChatGPT reads `~/.codex/keybindings.json`, or the same file under `$CODEX_HOME`, a list such as `[{"command": "composer.toggleDictation", "key": "CmdOrCtrl+Shift+D"}]`. Entries replace the default, and `"key": null` removes it. Neither file existed with a custom value on the test Mac, so a changed shortcut hasn't been pressed live.
- **Sending after dictation**, checked on 21 December 2026 for **Send when dictation stops**. Neither app shows its message box to other apps: Accessibility lists only the window frame and its three buttons. Setting Electron's `AXManualAccessibility` on Claude (Electron 45) added nothing, and ChatGPT, which ships a renamed Chromium framework, rejects both that flag and `AXEnhancedUserInterface`. So DiveKey can't see the transcript land. ChatGPT's code sends on Return while dictating: its submit handler stops dictation with the reason "send" and submits once the text is in, and with its default `composerEnterBehavior` of `"enter"` that's plain Return. ⌘Return is its "submit in background". Claude's code has the same behaviour behind a `dictationEnterSends` flag that DiveKey can't read, and no send-key setting. Neither app has a setting that sends by itself after dictation. In a hand test the same day, Claude showed the words almost as fast as they were spoken, so DiveKey gives it only half a second after its microphone turns off. Sending hasn't been tried live through DiveKey yet.
- **A double squeeze in call audio is a hang-up, and it opens Siri.** On 21 December 2026, with AirPods Pro 2 as ChatGPT's dictation input, a double squeeze logged one `bluetoothd` line, "Received call hangup event (AT+CHUP)", and no mute press. On connecting, the AirPods report the mapping themselves: end call on a double tap, mute control on a single tap. DiveKey ignored the hang-up and ChatGPT kept recording, but macOS opened Siri from the same press, and Siri recorded alongside ChatGPT for about six seconds before giving up. The single squeeze that followed arrived as the usual mute press and stopped dictation 15 ms later. With two recording apps that can't be muted, macOS played its reject chime. So a double squeeze can be told apart from a single one, but DiveKey can't keep macOS from answering it with Siri. That's why sending rides on the stop squeeze, with **Send when dictation stops** on by default, and not on a gesture of its own. A double squeeze while the microphone is off wasn't tried.

## What these tests do not cover

Speech recognition quality, loudness at the ear, other AirPods models and generic Bluetooth headsets, other macOS versions, browsers other than Chrome, ad breaks and playlist transitions, single squeeze across a device handoff, double nod, the task time limit at its default length, and a real squeeze with dictation in the app in front, including a stop while AirPods are in call audio. [Tested devices](GUIDE.md#tested-devices) lists what we know about other headphones. To add yours, [open a device report](https://github.com/shiweis/divekey/issues/new?template=device.yml).
