# DiveKey guide

Setup, every control and the limits of each feature. For a short overview, the download and build steps, see the [README](../README.md). What our hardware tests showed is in the [findings log](FINDINGS.md). Live use requires an Apple silicon Mac, macOS 26 or later and an English Skydive Session menu. The AirPods integration is experimental. It works with AirPods and other Bluetooth headphones and has been tested only on AirPods Pro 2. See [Tested devices](#tested-devices).

## Start here

1. Launch DiveKey.app. Keep the window open or minimized to bring it back with **⌘Tab**. Closing the last window returns DiveKey to the menu bar and removes it from the Dock and app switcher. Click the **D** in the menu bar to reopen Controls. When DiveKey is active you can also use **⌘,** for settings and **⌘Q** to quit. **Open DiveKey at login** is optional and uses the app in its current location.
2. Complete any first-run setup in Skydive, including the permissions ChatGPT asks for. Opening Skydive itself can start voice automatically, so check the waveform before continuing. Then [turn on Accessibility](#turn-on-accessibility) for DiveKey. [Permissions](#permissions) lists everything else DiveKey can ask for.
3. In **Settings**, click **Preview** to hear the soft tap, the rising ready chime, the falling stop chime and the one-minute beep.
4. In a quiet room with nothing sensitive visible, keep **AirPods controls** off and click **Diagnostics → Test voice (2 s)**. This asks Skydive to start voice and stop it two seconds after voice mode is detected. During this test, Skydive can see the screen, hear speech and act. Watch its actual microphone indicator. If the indicator remains active, use **Session → Stop Voice** in Skydive. Never assume hiding the overlay turns the mic off.
5. With Skydive open and AirPods as the Mac's sound output, open **Controls**, choose a **Gesture** and turn on **AirPods controls**. Squeeze either AirPod once, wait for the rising chime, then speak. Squeeze once more to stop. If the falling chime is missing, check the panel and use **Stop Voice** if Skydive is still listening.
6. Choose a shortcut pair in **Settings → Shortcuts**, or keep **Automatic**. The usual shortcuts are **Control–Option–V** (hold to talk) and **Control–Option–D** (start and stop). The window shows the pair actually registered. Automatic tries another pair if one is taken. Selecting a specific unavailable pair leaves your working pair intact. **Start Voice** and both shortcuts also work while AirPods controls are on. A squeeze still stops a session you started that way.

**Dry run** in **Diagnostics → Advanced** is for testing. Squeezes, shortcuts and buttons play the chimes but never touch Skydive or the microphone. A dry-run session ends after 15 seconds with three descending notes. With Dry run on, the **AirPods controls** switch turns the controls on for ten minutes. Dry run turns off when DiveKey quits and blocks the real voice test. **Double nod to stop (experimental)**, also in Advanced, reads motion only during voice or a dry run. Hold steady until the panel reports motion ready, then make two distinct nods, returning to neutral each time. Try it in a dry run first so you can respond to the Motion & Fitness prompt with the mic off.

## Permissions

DiveKey needs one permission for live use, Accessibility. The rest are optional or apply only to downloaded releases. All of them live in **System Settings**.

| What | What it's for | Where to turn it on |
| --- | --- | --- |
| **Open Anyway**, downloaded releases only | Releases aren't notarized, so macOS blocks the first launch. Builds from source skip this. | **Privacy & Security → Security**. See [Install a published build](DISTRIBUTION.md#install-a-published-build). |
| **Accessibility**, required for live use | Choosing Start Voice and Stop Voice in Skydive's Session menu and reading whether voice is on. With [dictation in the app in front](#dictation-in-the-app-in-front), also pressing that app's dictation shortcut | **Privacy & Security → Device Control and Data Access** on macOS 27, **Accessibility** on macOS 26. See [Turn on Accessibility](#turn-on-accessibility). |
| **An administrator account**, for AirPods controls | Reading the live system log to take media controls back, match single squeezes, catch a mute press and time the start chime | **Users & Groups**. See [On a standard account](#on-a-standard-account). |
| **Motion & Fitness**, optional | **Double nod to stop** reads AirPods motion during voice or a dry run | macOS asks the first time. To change it later, **Privacy & Security → Motion & Fitness**. |
| **Login Items**, optional | **Settings → Open DiveKey at login** | **General → Login Items & Extensions**. DiveKey opens this page if macOS wants your approval. |

DiveKey never asks for the microphone, screen recording, input monitoring, Bluetooth, automation or notifications. Its keyboard shortcuts use the standard macOS hot key service, which needs no permission. Skydive hears you and sees the screen through ChatGPT's own permissions, which ChatGPT asks for during its setup. DiveKey can't grant or check those. If Skydive can't hear you, look in **Privacy & Security → Microphone** for ChatGPT, not DiveKey.

### Turn on Accessibility

1. Open DiveKey and click **Enable Accessibility…**. DiveKey opens the right page of System Settings. macOS may also show its own request. Its **Open System Settings** button leads to the same page.
2. Turn on **DiveKey** in the list. Confirm with your password or Touch ID if macOS asks.
3. Come back to DiveKey. Within a few seconds **Start Voice** replaces **Enable Accessibility…**, **Diagnostics** shows Accessibility **Allowed** and DiveKey checks Skydive. DiveKey watches for the change for two minutes after your click. After that, clicking its window checks again.

<a id="stale-accessibility"></a>**If DiveKey still says Accessibility needed** while its switch in System Settings is on, macOS is holding the grant for an older copy of the app. This happens after a rebuild from source and can happen after moving the app. Select DiveKey in the list, click **−** to remove it, then click **Enable Accessibility…** again and turn on the new entry. You can also reset only DiveKey's entry in Terminal, then start over from step 1:

```sh
tccutil reset Accessibility app.divekey.DiveKey
```

Updates through **Check for Updates…** keep the grant, because every release is signed with the same certificate. A future switch to an Apple-notarized release will ask once more. Accessibility lets an app control other apps. DiveKey uses it only for Skydive's voice and task commands, described in [What the controls do](#what-the-controls-do). Review the source before granting it. You can turn it off in the same list at any time. Stop voice first, because DiveKey can't stop Skydive without it.

### On a standard account

AirPods controls read the live system log, and macOS lets only administrators read it. We haven't tested a standard account yet. Expect **Media monitoring unavailable · AirPods controls off** when you turn on AirPods controls. **Start Voice**, **Stop Voice** and the keyboard shortcuts still work. **Diagnostics → Advanced → AirPods controls without auto-reclaim** doesn't need the log if you choose double squeeze in **Controls → Gesture**. Single squeeze, the default, needs it to tell a squeeze from taking out an earbud. Without the log a mute press can't stop voice, so squeeze once or click **Stop Voice**, and the start chime waits a fixed time instead of the Bluetooth event. DiveKey never asks for administrator rights.

## The window

- **Controls** has the **AirPods controls** switch, the squeeze **Gesture**, what a squeeze starts, a hint that names what DiveKey is waiting for and the keyboard shortcuts. Device changes refresh the open window without idle polling.
- **Settings** (⌘,) holds **Lower other audio while talking** and its strength, **Use the Mac’s microphone**, **Turn controls back on when AirPods return**, **Ask to turn on controls when AirPods connect**, **Play sounds** with **Preview**, the keyboard shortcuts, the [optional task limit](#why-voice-and-task-controls-are-separate), **Open DiveKey at login** and **Show status beside Skydive’s panel**.
- **Diagnostics** lists Accessibility, the last Skydive check, the sound output and microphone, the AirPods controls and the last action. **Check Skydive**, **Event log…** and **Test voice (2 s)** sit below. **Advanced** holds **Dry run**, **AirPods controls without auto-reclaim** with **Restart player**, **Double nod to stop (experimental)**, **Measure CPU and memory** and **Quit DiveKey**.
- Status and Stop stay in place on every page. **Stop unconfirmed** means to use **Session → Stop Voice** in Skydive, then **Retry Stop** in DiveKey. If Skydive starts listening independently, DiveKey can warn you and offers an explicit Stop Voice button. It never takes over that session automatically.

### Defaults

| Setting | First launch | Remembered |
| --- | --- | --- |
| Gesture | Single squeeze starts and stops | Yes |
| Squeeze starts | Skydive voice | Yes |
| AirPods controls | Off | Yes, and they [come back](#sleep-lock-and-restarts) after sleep, lock or a restart |
| Lower other audio while talking | On, Medium | Yes |
| Turn controls back on when AirPods return | On | Yes |
| Ask to turn on controls when AirPods connect | On | Yes |
| Use the Mac’s microphone | Off | Yes |
| Play sounds | On | Yes |
| Task limit | Off, 15 min | Yes |
| Show status beside Skydive’s panel | On | Yes |
| Dry run | Off | No |
| AirPods controls without auto-reclaim, Double nod to stop | Off | No |

## AirPods controls

AirPods controls work with any Bluetooth headphones. With other headphones, read “your headphones” wherever this section says AirPods, and press the play/pause button wherever it says squeeze. See [Tested devices](#tested-devices).

In the menu bar, look for the **D with three sound bars**. An outline means AirPods controls are off. A filled D means they're on. During confirmed live voice the icon changes to a red microphone. An amber warning triangle signals uncertain status. A red triangle means to check Skydive for an unconfirmed stop or voice outside DiveKey. A closed Skydive is not a warning. The window shows **Skydive closed**, and Start Voice opens it. AirPods controls need Skydive open before you turn them on.

<a id="status-beside-skydive"></a>**If the menu bar icon is hidden**, for example behind the notch on a 13-inch MacBook Air, look beside Skydive’s floating panel. A small round **D** sits next to it and shows the same status in color: green and filled when AirPods controls are on, yellow outline while they're paused or waiting for your AirPods, gray outline when they're off, blue while voice starts or during a dry run, a red microphone during live voice and an amber or red triangle when something needs a look. Point at it for the full status. Click it to open DiveKey. It follows the panel and hides when Skydive or its panel is closed. Turn it off in **Settings → Show status beside Skydive’s panel**. You can also hold **⌘** and drag the menu bar **D** to the right, next to Control Center, where icons are hidden last.

| Gesture | Start | Stop |
| --- | --- | --- |
| Single squeeze starts and stops (default) | Squeeze once | Squeeze once again |
| Double squeeze starts, single squeeze stops | Squeeze twice | Squeeze once |

Choose **Controls → Gesture** while AirPods controls are off. Both gestures take the media controls back automatically. DiveKey remembers the gesture. Single squeeze is the default. If you already picked a gesture, DiveKey keeps it. AirPods controls [come back by themselves](#sleep-lock-and-restarts) after sleep, lock or a restart. Turn on the Advanced controls without auto-reclaim or a dry run again after each launch. Closing the window keeps the controls on.

While AirPods controls are on, a mute press on the AirPods also stops voice. See [Mute press](#mute-press) for what it needs.

<a id="dictation-in-the-app-in-front"></a>**Dictation in Claude or ChatGPT (experimental).** Choose **Controls → Squeeze starts → Dictation in the app in front** to dictate into the chat you're typing in. When Claude or ChatGPT is the app in front, a squeeze presses that app's own dictation shortcut, **⌘D** in Claude or **⇧⌘D** in ChatGPT, which includes Codex. The next squeeze presses it again to stop. The app records, transcribes and puts the text in its message box. In every other app a squeeze still starts Skydive, and buttons and keyboard shortcuts always control Skydive.

- Click in the app's message box before you squeeze. A rising chime means the app turned its microphone on. If it doesn't within five seconds, DiveKey plays the error sound and presses nothing more.
- The shortcuts toggle, so DiveKey checks the app's microphone before each press. If the app is already dictating, a squeeze stops it. If dictation already stopped in the app, a squeeze to stop presses nothing. A quick stop before the microphone came on waits up to five seconds for a late start and stops it.
- The stop goes to the app that is dictating, even if another app is in front by then. A mute press, **Stop Voice** in DiveKey, turning off AirPods controls, sleep and lock stop it too.
- DiveKey presses each app's default shortcut. If you changed it in the app, change it back. A dry run never presses keys. AirPods controls still need Skydive open before you turn them on, and **Use the Mac’s microphone** and **Lower other audio** apply only to Skydive.

<a id="when-airpods-connect"></a>**When AirPods connect.** If AirPods become the Mac’s sound output while AirPods controls are off, DiveKey asks: **AirPods connected. Turn on AirPods controls?** Other Bluetooth headphones get **Headphones connected** instead. The prompt appears under the [status badge beside Skydive’s panel](#status-beside-skydive) while it's shown, otherwise under the **D** in the menu bar. When neither is shown, for example when macOS hides the menu bar **D** behind the camera notch and the badge is off, it appears in the top right corner of the screen instead, where notifications show. It never turns them on without asking, because a squeeze meant for your music would then start voice. The prompt doesn’t take focus from the app you’re using.

- **Turn on** turns on the **AirPods controls** switch. They come on once AirPods have been the output for a second, Skydive is open and an inspection finds voice off, the same checks as [after sleep](#sleep-lock-and-restarts). DiveKey never opens Skydive for this. If Skydive is closed or Accessibility is missing, the DiveKey window opens and names what the controls wait for.
- **Not now** closes the prompt. DiveKey asks again the next time AirPods connect.
- **Don’t ask again** turns off **Settings → Ask to turn on controls when AirPods connect**. Turn it back on there.

DiveKey asks only about a new connection: AirPods that were away from the Mac for a minute or more, or that weren’t connected when DiveKey opened. A short dropout or a quick switch to iPhone and back doesn’t ask again. It doesn’t ask while the controls are waiting to [come back](#sleep-lock-and-restarts) or for [the same AirPods](#switching-between-iphone-and-mac), during a dry run, or while the Mac sleeps or is locked. The prompt closes by itself if the AirPods leave, the controls turn on another way or the Mac locks.

<a id="switching-between-iphone-and-mac"></a>**Switching between iPhone and Mac.** **Settings → Turn controls back on when AirPods return** is on by default. When your AirPods leave the Mac, DiveKey releases media controls and Controls shows **Waiting for your AirPods**. Once the same pair is back as the Mac’s sound output for a second, DiveKey requests Now Playing again. Wait one more second after the filled D returns before squeezing. A new start command is required. The Mac can’t tell which device took the AirPods, so this also works after selecting a different output manually.

DiveKey saves the preference and keeps the device identifier only in memory. To keep the controls off for this handoff, turn off the **AirPods controls** switch while Controls shows **Waiting for your AirPods**. Locking the screen, sleeping, quitting or turning off the option cancels a pending return. After sleep, lock or quit, AirPods controls come back as described in [Sleep, lock and restarts](#sleep-lock-and-restarts) instead, which accepts any AirPods. Time away counts toward a dry run’s ten minutes.

DiveKey leaves switching devices to you and macOS. In an [iPhone test](FINDINGS.md#switching-devices), playing music on the Mac brought the AirPods back. The Mac had kept the same output selected, so the existing automatic reclaim handled the handoff. A separate switch to the Mac speakers and back verified the return option. Both checks used double squeeze with voice off. Single squeeze hasn’t been tested across handoffs yet. If you switch devices often, try it in a dry run first, or choose double squeeze.

If the output changes during confirmed voice, DiveKey requests a stop and waits for confirmation before restoring controls. A disconnect during startup, an unverified mic or a failed stop requires a manual check. AirPods controls still require Skydive to be open and voice off. Check **Diagnostics → Event log…** for the new Now Playing handoff before relying on it during music.

**Try single squeeze in a dry run first.** Its starts require a matching Bluetooth command. In our [dry-run and live voice tests](FINDINGS.md#earbud-removal-versus-a-squeeze) with AirPods Pro 2 and music playing, taking one earbud out while idle left voice off. Removal during a session stopped it. Reinsertion resumed music without starting voice. This depends on macOS sending Pause on removal. Always confirm that voice stopped.

**If a squeeze skips music** while you use **AirPods controls without auto-reclaim**, pause playback in the music app and click **Diagnostics → Restart player** in DiveKey. Wait one second and check Control Center’s Now Playing panel for DiveKey before squeezing again. The button restarts DiveKey’s silent player once, while idle, without sending a voice or music command. A filled D confirms the player is running. It cannot confirm that macOS will route the next squeeze to DiveKey. [Apple routes media controls to the Now Playing app](https://developer.apple.com/documentation/mediaplayer/handling-external-player-events-notifications), which can change when another app begins playback.

**Automatic reclaim** is experimental. Try it in a dry run before using real voice. DiveKey asks for media controls again when it detects that another player took them. There is a short gap when the song can still skip. See the [gaps we measured](FINDINGS.md#who-holds-now-playing) with a music app and a browser video.

1. Turn on **Diagnostics → Advanced → Dry run** and check your **Gesture**. Choose AirPods for output. Keep the music low enough to hear the cues.
2. Turn on **AirPods controls**. This takes the media controls and requests Now Playing for ten minutes. If you start playback or change songs, give DiveKey a second to recover. Check for a new **DiveKey received Now Playing** entry in **Event log…**. An earlier entry and the filled D icon cannot guarantee the next squeeze will reach DiveKey.
3. Squeeze either stem once, or twice with double squeeze. A rising cue means the dry run started. Squeeze once to stop. If the music masks the cues, look for a `→ start` entry, such as `Media Pause → start · Bluetooth squeeze matched` or `Media Next → start`, and then `Media Pause → stop`.
4. Turn the switch off or let the ten minutes run out. Both leave Dry run on and the controls off. Each simulated session still times out after 15 seconds. Changing gestures, turning off Dry run and the real voice test are unavailable while the controls are on.

**Real voice with AirPods controls**

1. Open Skydive and confirm voice is off. Clear the room and screen of anything sensitive. Skydive can hear, see and act.
2. In **Controls**, check your **Gesture** and turn on **AirPods controls**. Accessibility is required and Dry run must be off. With double squeeze, **any Next command can start voice while the controls are on**, including a keyboard media key. With single squeeze, another Bluetooth remote’s Pause could. Turning them on leaves voice off.
3. After a playback change, give DiveKey a second to recover Now Playing. Squeeze either stem once, or twice with double squeeze. A short tap means DiveKey received the request. Wait for the rising cue or Listening before speaking. **There is no listening timer.** Squeeze once to stop, then check for the descending cue. If it misses, use **Session → Stop Voice** in Skydive.
4. After the stop cue, wait at least one second, then squeeze for the next session. **Event log…** shows the stop source, `ended · idle` and `Hands-free ready`. The same media controls and handoff monitor stay on across successful sessions.
5. Turn off **AirPods controls** to release them. This also asks to stop a current DiveKey session. Monitoring failures, failed starts and uncertain stops turn the controls off until you turn them on again. Check the mic directly if DiveKey warns. Sleep, screen lock and quitting only pause them, as described below. If the Stop Voice command disappears without confirmed silence, or Skydive shows a conflicting state such as Connecting, DiveKey allows five seconds for recovery before requesting a safety stop. If DiveKey cannot find the running Skydive app, it keeps the session and checks again. It turns the controls off and requests a stop only if Skydive is still missing a second later. In 0.1.28 and earlier, a single failed lookup triggered a safety stop during a [live test](FINDINGS.md#a-false-skydive-closed-reading).

<a id="sleep-lock-and-restarts"></a>**Sleep, lock and restarts.** AirPods controls stay chosen when the Mac or its display sleeps, the screen locks, you switch users or DiveKey quits. DiveKey still stops a voice session it started and releases the controls, so nothing can start Skydive while you’re away. Once the Mac is awake and unlocked, or DiveKey opens again, Controls shows **Paused** until AirPods have been the Mac’s sound output for a second, Skydive is open and an inspection finds voice off. DiveKey then turns the controls back on without a cue. Wait one second after the filled D returns before squeezing. It never opens Skydive or sends it a command to get there. While Skydive is still loading, DiveKey checks again after 2, 4, 8, 16, 32 and 60 seconds, and again whenever Skydive opens or comes to the front. If Skydive reports voice from another session, the controls wait until **Diagnostics → Check Skydive** finds it quiet. Any AirPods qualify, because DiveKey doesn’t save the device identifier. To keep them off, turn off the **AirPods controls** switch, click **Stop Voice**, turn on Dry run or turn on the controls without auto-reclaim. A failed or unconfirmed stop, an unverified start, late voice activity, a monitoring failure and other safety stops also turn them off until you turn them on again. After an unverified start, the hint under **AirPods controls** says so. A start that sleep or lock cancels before voice came on keeps them. Coming back starts with a fresh limit on media changes.

**Mic unverified** means an already confirmed session may still be listening. When the Listening badge disappears but Stop Voice stays available without a conflicting signal, DiveKey keeps monitoring, leaves dimming in place and accepts your single squeeze. The warning clears when listening is confirmed again or the session ends. Stop Voice alone can never confirm a new start. If you want to end the session, squeeze once and wait for the stop cue, or use **Session → Stop Voice** in Skydive.

**Lower other audio while talking** is experimental. It is on by default at **Medium**. Change it in **Settings** while idle. **Light** leaves more of the music audible. **Strong** is the deepest and matches earlier versions. DiveKey remembers the checkbox and the strength. Changing the strength during a fade applies to the next session.

With AirPods as output, DiveKey requests lower audio from other apps at the start of a dry run or when it confirms live voice. After confirming a stop, including a single squeeze, it keeps music low through the falling chime, then releases the request on the original output. It also requests release on failure, disconnection, screen lock and quit. If a release fails, uncheck the option while idle to retry.

**What the sounds mean.** When you use either gesture to start live voice, DiveKey plays a short, soft tap as soon as it accepts the command. Skydive can take several seconds to connect. The rising pair means voice is ready. The falling pair means voice stopped. The soft tap could be hard to hear over music in our [live tests](FINDINGS.md#chimes-and-bluetooth-call-audio). If you miss a cue, check the panel before squeezing again. A dry run, buttons and keyboard shortcuts skip the tap. Turn off **Settings → Play sounds** to silence automatic cues. **Preview** plays the four sounds without starting voice or lowering other audio.

**On slower starts**, Skydive can show voice is on while the AirPods are still switching to call audio. With AirPods selected for input and output, DiveKey watches for [Bluetooth call audio to start](FINDINGS.md#chimes-and-bluetooth-call-audio) when it launches Skydive or sees **Connecting**. The rising pair waits for voice confirmation and a 100 ms margin after the Bluetooth event. If the event is missing, DiveKey falls back to 1.05 seconds after voice confirmation. A successful dimming request always gets at least 220 ms.

Stop controls work immediately. DiveKey skips the pending chime if you stop, the latest check no longer confirms listening or the selected AirPods output changes. **Diagnostics → Event log…** shows `Start cue · Bluetooth call audio` for the event or `Start cue · AirPods timeout` for the fallback. In [three live AirPods Pro 2 tests](FINDINGS.md#chimes-and-bluetooth-call-audio), DiveKey used the Bluetooth event both when launching Skydive and when the open app showed **Connecting**. When Skydive went straight to Listening, DiveKey logged `Start cue · after dimming` and skipped the Bluetooth wait.

**If a squeeze starts music**, check that the Mac still has AirPods selected and AirPods controls are on. After sleep or a restart, the hint under **AirPods controls** names what it is waiting for. [Losing the AirPods output](FINDINGS.md#losing-the-airpods-during-launch) turns the controls off. Without **Turn controls back on when AirPods return**, later squeezes can go to a music player. Confirm voice is off before turning them back on.

**Using the AirPods mic away from your Mac.** Choose AirPods for input and output, leave **Use the Mac’s microphone** off and keep **Lower other audio while talking** on. Give the music about seven seconds after the falling chime to return. In a [live test with music](FINDINGS.md#dimming-other-audio), the listener heard a louder final level even though the Mac and AirPods reported their original media settings. The revised fade ran after Bluetooth returned to music mode. Whether it sounded gradual was unclear.

[Recordings of the music stream](FINDINGS.md#the-airpods-microphone-changes-the-music) captured both dry-run fades. During a live startup that never reached the ready cue, the music stream had brief gaps as the AirPods switched audio modes. Those gaps occurred even with no dimming request. The recordings cannot tell us how loud the earbuds sounded.

In [live tests](FINDINGS.md#dimming-other-audio) on AirPods Pro 2, music softened by about 12 dB on **Medium** and 24 dB on **Strong**. Both fades took about 2.5 seconds. The listener found Medium smoother and comfortable. In both tests and in a third test with dimming off, the replay matched the original recording sample for sample. All three runs had brief gaps when the AirPods changed audio modes.

With the AirPods mic selected, DiveKey reads the AirPods output level before starting voice. After confirming voice off, it waits at least 2.1 seconds and checks for a full second of stable readings at or below the starting level, allowing for rounding. After four seconds it proceeds even if the level is higher or unavailable. It reapplies dimming, holds for 350 ms, then fades back over about two seconds. This avoids fighting manual volume changes. It cannot enforce a loudness ceiling or eliminate a Bluetooth dropout.

In a dry run and on other starts, the rising pair follows a successful dimming request by 220 ms. Without dimming it plays immediately. Other live input routes retain the 1.6-second wait and approximately 1.4-second fade on stop. These delays also apply with cues muted. A dry run skips the microphone delay and begins the fade 50 ms after the stop cue, or immediately if silent. Safety stops release dimming immediately.

**Use the Mac’s microphone** can help if music cuts out or jumps in volume. Keep AirPods selected for output and enable **Settings → Use the Mac’s microphone** while idle. [Apple explains how using a Bluetooth microphone changes playback quality and volume](https://support.apple.com/en-us/102217). During a [live test](FINDINGS.md#the-airpods-microphone-changes-the-music), the listener heard a smooth fade and DiveKey restored the previous microphone after voice stopped.

The option starts off. DiveKey remembers your choice and temporarily changes the **system default input** for each live start, including buttons, shortcuts and the two-second voice test. Other apps that follow that default can switch too. If Skydive has its own input selection, have it follow the system default. Turning on AirPods controls and a dry run leave the input alone. The option works independently of dimming.

DiveKey verifies the built-in input before starting voice. If unavailable, check **System Settings → Sound → Input** or turn the option off. After a canceled start or confirmed stop, DiveKey restores the previous input if it is still available and you haven’t switched inputs. An unconfirmed stop postpones restoration until **Retry Stop** confirms voice is off. If you force quit or the previous mic disconnects, check the system input manually. Device identifiers stay in memory and are excluded from Events.

Try **Lower other audio** in a dry run with a song playing quietly. Turn on **AirPods controls** and check that DiveKey has Now Playing. Use your chosen gesture to start, listen for the music to soften, then squeeze once and listen for it to return. **Event log…** reports requests and errors. A successful request does not prove the sound changed. The control can affect music, browser videos, alerts and any Skydive sounds on the same output. Following three live sessions with music, we [adjusted cue timing](FINDINGS.md#chimes-and-bluetooth-call-audio) in 0.1.12. The listener found both cues clear and comfortable in a dry run and acceptable with live voice and music. With a video playing in Chrome, the listener also heard the audio soften and return in a dry run and live voice. The same video kept playing through both gestures. We have not measured the audible volume change or tested other browsers.

**How it works.** With automatic reclaim and double squeeze, DiveKey consumes Next from any source, including a keyboard, when selected as Now Playing. During a session it consumes playback commands to request a stop. While idle it declines Play and Stop. Double squeeze declines Pause and Play/Pause. Single squeeze, the default, accepts those two and declines Next. Forwarding those commands to the music app is unverified. A [Bluetooth command already routed to the player](FINDINGS.md#how-a-squeeze-reaches-the-mac) cannot be canceled by a keyboard shortcut handler.

Without AirPods controls, use the displayed hold-to-talk shortcut (usually **Control–Option–V**) for voice. If you want the music app to handle all squeezes, keep AirPods controls off.

**Can one earbud control DiveKey and the other control music?** DiveKey cannot reliably split them. [Apple’s media event](https://developer.apple.com/documentation/mediaplayer/mpremotecommandevent) exposes the command and timestamp without an earbud side. A [standalone diagnostic](../Tools/StemProbe/README.md) found a [timing pattern](FINDINGS.md#left-or-right-earbud) that predicted six blind double-squeezes on one pair of AirPods Pro 2. The pattern offers no way to block a track skip and has no established compatibility across devices or updates. DiveKey never uses it to start voice.

<a id="mute-press"></a>**Mute press** is an experimental fallback for a missed single squeeze. It is always on while AirPods controls are on, including the controls without auto-reclaim. When the microphone is in use, macOS may deliver a squeeze as a Bluetooth mute command instead of a media command. On the Mac, check [AirPods call controls](https://support.apple.com/guide/airpods/dev57e5b7e58/web) and select one press for Mute & Unmute. A system rejection tone can still play. Check the voice state in Skydive.

**Live voice outside the two-second test has no fixed cutoff.** With **Play sounds** on, DiveKey plays one soft beep a minute after it detects that Skydive is ready to listen. Launch time is excluded. The beep requires a fresh indication of listening or continued access to Stop Voice without a conflicting signal. It plays once per session and leaves the microphone on. This applies to both gesture modes, the buttons and the keyboard shortcuts. If a stop gesture misses, click **Stop Voice** in DiveKey or choose **Session → Stop Voice** in Skydive.

Single squeeze is the default. A Pause or Play/Pause without a matching Bluetooth command cannot start a session. Play alone never starts voice. Double squeeze is ignored in toggle mode. Wait one second after stopping before starting again. If a deliberate squeeze is ignored, open **Diagnostics → Event log…**. “No matching Bluetooth squeeze” means DiveKey could not verify the command. Turn off AirPods controls and switch to double squeeze if this persists.

## Tested devices

DiveKey works with AirPods and other Bluetooth headphones with a play/pause button. It listens for the standard play/pause and next-track commands that headphones send to the Mac, so other models should work too. Only one pair has been tested so far.

| Headphones | Status |
| --- | --- |
| AirPods Pro 2, firmware 9B47 | Tested on one Mac with macOS 27.2.1: both gestures, taking out an earbud, the mute press, taking the controls back from a music app, lowering other audio and the start chime. See the [findings log](FINDINGS.md). Double nod hasn’t been tested. |
| Other AirPods, including AirPods Max | Expected to work, not confirmed yet |
| Other Bluetooth headphones, including Beats | Expected to work with a play/pause button, not confirmed yet |

**On other AirPods**, use the press that [Apple lists for your model](https://support.apple.com/guide/airpods/devb2c431317/web):

- **AirPods Pro, AirPods (3rd generation) and AirPods 4:** press the stem once for a single squeeze and twice for a double squeeze.
- **AirPods Max:** press the Digital Crown once or twice.
- **AirPods (1st and 2nd generation):** there’s no press. A double-tap does what you chose for that earbud in the AirPods settings. Set it to Play/Pause to start and stop voice with the single squeeze gesture. For double squeeze, set one earbud to Next Track to start and the other to Play/Pause to stop.

**On other Bluetooth headphones**, choose them as the Mac’s sound output and turn on **AirPods controls**. The app uses that name whatever headphones you use. Wherever this guide says squeeze, press the play/pause button instead: once for the single squeeze gesture. The double squeeze gesture needs a press that sends Next track, often a double press. DiveKey accepts any Bluetooth audio output, including speakers, but not wired, USB or AirPlay devices. When other headphones connect, the prompt says **Headphones connected**.

A single-squeeze start also needs the press to show up in the Mac’s Bluetooth log, which is how DiveKey tells a press from taking out an earbud. That log entry could look different on other models. If DiveKey ignores your press and **Event log…** shows “No matching Bluetooth squeeze”, switch to double squeeze and report it. If your headphones send Play rather than Pause or Play/Pause, the single squeeze gesture can’t start voice, because Play alone never starts it. The [mute press](#mute-press) needs AirPods whose call controls can mute. **Double nod to stop** needs headphones that report head movement to the Mac, such as AirPods Pro.

**Report a device.** If you try DiveKey with headphones that aren’t listed as tested, [open a device report](https://github.com/shiweis/divekey/issues/new?template=device.yml), whether they worked or not. Start with a dry run, so Skydive and the microphone stay off.

## What the controls do

- A regular live start opens Skydive if needed. AirPods controls require it to be running. Wait for the rising chime before speaking. Releasing the hold key before launch finishes cancels the request. A release only stops the session that keypress started. If a dry run times out or you stop another way, releasing the key later leaves any new session alone.
- Voice controls press only explicit voice commands in the English **Session** menu. DiveKey sends **Stop Skydive** only if you enable the [task limit](#why-voice-and-task-controls-are-separate). DiveKey never sends Escape or toggles blindly.
- If Skydive is already open and reports **Stop Voice** or active input before DiveKey sends a start, DiveKey cancels the request and turns off AirPods controls. Ending that other session can’t trigger the earlier request. After confirming voice is off, use **Diagnostics → Check Skydive**, turn the controls back on and squeeze again.
- A start cue means Stop Voice is enabled and either Skydive displays a listening or mute control or one of its audio processes has active input. Newer Skydive versions record through macOS screen capture, so the input shows up under the screen-capture service. DiveKey counts it only if that microphone was off when the start began. A screen-capture recording another app already had running never confirms voice. Core Audio can report idle during voice mode. A stop cue requires Start Voice, no Stop Voice, no lingering listening control and stable idle input, including a screen-capture mic that counted for this session. Neither cue certifies which microphone Skydive selected or whether speech reached the model. Confirm this separately with a harmless spoken instruction and check for a response. The Mac input shown is the system default. Pick the intended input inside Skydive too.
- A low warning or an unverified stop means **check Skydive directly**. An attempted stop is not proof of silence. DiveKey still attempts to stop voice if startup cannot be confirmed, the AirPods audio route is lost, or you lock the screen or quit DiveKey. A crash, forced quit, sleep or missing Accessibility access could leave Skydive listening.
- If a Stop Voice control changes before DiveKey can press it, DiveKey checks a new snapshot and can retry once. It never repeats an attempted press automatically, even after an Accessibility timeout. Connecting, muted and conflicting controls block confirmation of silence. After an unconfirmed start, retrying Stop Voice can clear the warning after the startup window and 1.5 seconds of fresh, stable quiet.
- **Measure CPU and memory** samples this process for ten seconds. The CPU number is a fraction of one core expressed as a percentage. Memory is macOS physical footprint. Audio system services and AirPods battery use are outside this measurement.

## Privacy and limitations

DiveKey has no microphone permission request, audio input stream, telemetry or speech recognition. Skydive itself processes the live microphone and screen. The [status badge](#status-beside-skydive) reads only the position and size of Skydive’s panel, never its text. Accessibility grants broad control over apps. Review the source before granting access. [Permissions](#permissions) lists what DiveKey asks for and why.

**Updates** use [Sparkle](https://sparkle-project.org). Released builds ask on the second launch whether to check automatically, then check about once a day. Each check is a plain web request to the project's GitHub Releases for a signed feed, which tells GitHub your IP address and the DiveKey version. Sparkle's system profile reporting stays off. DiveKey installs only updates signed with the project's key. A build without that key in `Info.plist`, such as a build from source, never checks.

**AirPods start chime** uses a short, filtered `/usr/bin/log stream` during the slower starts described above when **Play sounds** is on. It accepts only fresh Bluetooth hands-free profile (HFP) stream-start timestamps from `bluetoothd`, discards log text and requests no log history. It stops watching when the cue is scheduled, the wait expires or the session ends. The undocumented event is system-wide. A different Bluetooth device can affect chime timing, and updates may remove the event. This signal cannot start or stop voice or confirm what you heard.

**Single squeeze to toggle**, the default gesture, runs a filtered `/usr/bin/log stream` only while AirPods controls use this gesture, including the controls without auto-reclaim and a dry run. DiveKey discards raw lines and uses only timestamps of incoming AVRCP Pause or PlayPause commands from `bluetoothd`. A command must precede the media event by at most 120 ms. DiveKey waits up to 500 ms for the log to arrive. Each match works once. A Bluetooth message alone cannot start a session. Missing or delayed logs can block valid starts. Stops do not need a match. This undocumented signal can change with software updates and cannot distinguish your AirPods from another Bluetooth remote.

**Automatic reclaim** runs a filtered macOS `log stream` while AirPods controls are on, including a ten-minute dry run. It reads `mediaremoted` Now Playing client changes, discards raw entries and keeps no player identifiers or track metadata in the event list. A fresh handoff away from DiveKey schedules one attempt after 200 ms. A newer transition supersedes that attempt. DiveKey briefly pauses and resumes only its own silent player. It does not send playback commands to the other app. DiveKey turns the controls off if two attempts would be less than three seconds apart or a thirteenth attempt would fall in a rolling ten-minute window. A stopped log stream also turns the controls off. Missing, redacted or changed diagnostic messages can prevent recovery. The handoff observer never starts voice. A separate media command matching the selected gesture can do so while AirPods controls are on.

**Dictation in the app in front** sends one press of the app's dictation shortcut to that app's process only, never to whatever else is in front. To tell whether the app is recording, DiveKey reads Core Audio's activity flags for the app and its helper processes, never audio. The app records and transcribes under its own microphone permission and terms.

**Lower other audio** uses the undocumented Core Audio function `AudioDeviceDuck` if available. Over 0.2 seconds, DiveKey requests a gain of about 0.707 for Light (−3 dB), 0.5 for Medium (−6 dB) or 0.25 for Strong (−12 dB). The actual reduction can vary by audio route. DiveKey uses the same strength when media audio returns after a call and restores audio in 24 equal dB steps, ending with a release on the original output. A new session can take over an unfinished fade. Turning off the controls, output loss, errors and quitting bypass the scheduled steps and request release immediately. It never writes the system or player volume, reads playback samples or selects a particular app. Support may change between macOS versions. See [Chromium’s declaration and release call](https://chromium.googlesource.com/chromium/src/+/lkgr/media/audio/apple/audio_low_latency_input.cc#51) and [MrAutoDuck’s explanation of client-specific gain](https://github.com/Sanforing/MrAutoDuck/blob/main/Sources/MrAutoDuck/Audio/SystemDuck.swift).

While AirPods controls are on, DiveKey runs a filtered `/usr/bin/log stream` only during confirmed voice, including the two-second test. It looks for `bluetoothd` reporting `Received Software Mute (control cmd 0x27)`. The reader discards raw entries, which may contain device details. It accepts only fresh records from the current session and closes on a match or when monitoring ends. No log archive is read. The signal is undocumented, can come from another Bluetooth accessory and needs an [administrator account](#on-a-standard-account). DiveKey never requests elevation. The fallback sends only Stop Voice. It cannot start voice, toggle system mute, or cancel a task. This approach was informed by [MeetPods](https://github.com/vinimlo/meetpods/blob/main/AGENTS.md#16-input-mute-state-sync-and-echo-filter-macos-27) and [QuickVoice](https://github.com/foogooooooo/airpods-dictation).

Standard idle mode has no audio stream. Its only recurring check belongs to the [status badge](#status-beside-skydive): while Skydive is open, DiveKey asks macOS every two seconds where Skydive’s panel window is, which doesn’t involve Skydive. It reads the panel’s layout from Skydive over Accessibility only when that window appears, moves or changes size, or when DiveKey’s status changes. While the panel is missing it looks less and less often, up to every ten seconds. Nothing runs while Skydive is closed or the badge is off. An unavailable menu at an idle status check gets one retry. After a stop, the app checks at 2, 6 and 15 seconds and warns if it observes voice on again. It does not take over another session. AirPods controls maintain a silent output stream to compete for Now Playing. It costs power and may interfere with music. With double squeeze, a Next command from a keyboard or Control Center can also trigger voice. In this mode Play, Pause and Play/Pause are stop-only. Automatic resume or removing an earbud can end voice early. macOS may route stem clicks to the recording app after the mic opens. The optional motion fallback is a heuristic. Keep the keyboard or onscreen Stop Voice button available. A lost output route turns the controls off and requests a stop. With **Turn controls back on when AirPods return**, DiveKey uses Core Audio change notifications and a few brief checks around each change. While waiting, it releases the silent player and its media and squeeze monitors. Paused AirPods controls work the same way. To ask [when AirPods connect](#when-airpods-connect), DiveKey listens for the same Core Audio change notifications, without polling or opening any audio stream. It inspects Skydive only after a wake or unlock, an output change, Skydive opening or coming to the front, a status check or the end of a session, plus at most six retries over two minutes while Skydive loads.

### Why voice and task controls are separate

**Stop Voice** lets Skydive keep working. To end the task as well, use **Session → Stop Skydive** or the **Stop** button in Skydive. [OpenAI’s Skydive guide](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac) lists listening, including background silence, and taking actions as uses of the allowance shared with ChatGPT Work and Codex. It lists no charge for simply leaving an idle app open. A change in the shared meter alone cannot identify the cause.

**Diagnostics → Check Skydive** shows the last observation of the app, task controls and voice. **Stop Skydive available** means Skydive offers to end a task. **No task reported** means that command was disabled. If DiveKey cannot read the command it reports **Task status unknown**, or **Work indicated** if the interface shows work in progress. The menu cannot tell DiveKey whether a task is stuck, waiting or making progress. DiveKey never reads task history or billing information.

In [two live AirPods tests](FINDINGS.md#what-skydive-shows-about-a-task), DiveKey saw **Stop Skydive available · No busy label** both after a short answer had finished and while a longer answer was still appearing. This status cannot tell you whether it’s safe to interrupt a task.

The [standalone progress probe](../Tools/ProgressProbe/README.md) checks whether Skydive exposes text growth or progress indicators through Accessibility. In a live trial the floating answer grew line by line without corresponding changes in the exposed text ranges. Treat a quiet display as inconclusive.

**Settings → Task limit** is off by default. To set a cutoff, check **Stop the Skydive task after** and enter **1–240 whole minutes** or use the arrows. DiveKey starts at 15 minutes and remembers your edits. If you already chose a fixed limit, it stays enabled after upgrading. If you used the reminder or wait-if-busy option, the limit stays off.

**The limit can interrupt unfinished work.** DiveKey requests a stop even if Skydive is still writing or thinking. Skydive exposes no task ID in its menu, so a replacement task started between checks could be stopped. Leave the box unchecked for work you want to finish unattended.

The timer starts when DiveKey confirms voice is off after its own start request, provided **Session → Stop Skydive** is enabled. This can include a startup that timed out before the ready cue. The limit never ends a listening session.

DiveKey checks the same Skydive process every 30 seconds. At the deadline it requires two fresh checks one second apart with voice off and the task command enabled. Unclear voice or menu status can delay the stop.

In a [one-minute AirPods test](FINDINGS.md#task-time-limit), Skydive finished the story before the deadline and DiveKey cancelled its timer. In a 40-second test build, DiveKey sent **Stop Skydive** 41.5 seconds after confirming voice off. The listener saw the story stop midstream.

DiveKey attempts the menu command once, leaves Skydive open and checks the result two seconds later. An unconfirmed stop shows **Check task**. Review **Diagnostics → Event log…** for the decision. DiveKey never retries an attempted task stop. AirPods controls stay on after a normal task stop.

Unchecking the task limit or changing the duration cancels a pending timer. A new duration applies to the next session. Restarting voice through DiveKey, turning on Dry run or quitting DiveKey also cancels the timer. DiveKey cancels it if it detects that voice resumed, the task ended, Skydive restarted or Accessibility access was lost. Disconnecting AirPods or turning off AirPods controls alone leaves the timer running. Time asleep does not count toward the limit.

### Diagnosing a missed stop

**Hardware check in 0.1.4.** On one Mac running macOS 27.2.1 with AirPods Pro 2 selected for input and output, a dry run delivered Next and Pause. During an untimed trial, Next started live voice and the single squeeze arrived as Bluetooth mute. The Session menu and listening control confirmed live voice even though Core Audio reported idle. DiveKey sent Stop Voice 33 ms after receiving the mute event and verified off 1.11 s after the event. This is an initial observation on one setup. Keep a manual stop available.

Open **Diagnostics → Event log…** to inspect up to 120 recent events with seconds since launch. They stay in memory until overwritten or quit. **Copy events** writes them to the clipboard only when clicked. The trace contains control names, route categories, player status, recognized voice states and motion readiness. It excludes raw motion, device names, screen content, audio and transcripts.

1. Turn on **Dry run**. Select AirPods for input and output, turn on **AirPods controls** and try your gesture. Squeeze to start, twice with double squeeze, wait for the rising cue and squeeze once to stop. Look for a start entry, such as `Media Pause → start · Bluetooth squeeze matched` with single squeeze or `Media Next → start` with double squeeze, then Pause or Play/Pause → stop.
2. With the screen and room safe for live voice, turn off **AirPods controls** and **Dry run**, turn on **Diagnostics → Advanced → AirPods controls without auto-reclaim**, then click **Test voice (2 s)**. Squeeze once just after the rising cue. This test uses the AirPods stop paths, including optional motion. The test requests a stop after two seconds if nothing else does. **2-second test** as the stop source means the timer won. Verify Skydive is off before repeating.
3. For the full test, squeeze to start, twice with double squeeze, wait for readiness and squeeze once to stop. If it misses, use **Stop Voice** immediately. Check for an explicit stop request followed by confirmed off. Repeat after a pause. Keep AirPods output fixed and compare with the built-in microphone selected in both macOS and Skydive if needed.

| Event | Interpretation |
| --- | --- |
| Media Pause, Play/Pause, Play or Media Stop | macOS delivered a media command. The trace shows its routing decision. |
| Bluetooth mute | The filtered Bluetooth command requested a stop. A stream request alone proves no delivery. |
| Accessory mute | The experimental [Darwin notification](https://github.com/cyanicr/podsmute) fired. It may identify another accessory. |
| Skydive mute | DiveKey observed an unmute control during an active voice session. |
| Waiting for the same AirPods as Mac output | Controls are off. Select the original AirPods as output or turn off **AirPods controls**. |
| AirPods returned | DiveKey requested Now Playing. Wait a second before squeezing. |
| Hands-free paused or Hands-free rearm waiting | Sleep, lock or a restart released AirPods controls. The controls come back once AirPods are the output and Skydive is open and quiet. Turn off **AirPods controls** to keep them off. |
| AirPods controls rearmed | Paused AirPods controls came back. The event names what let it. Wait a second before squeezing. |
| Asked about AirPods controls, Not now or Don’t ask again | AirPods connected while the controls were off, and DiveKey asked. **AirPods controls chosen** means you clicked **Turn on**. |
| Media monitoring unavailable | The live system log stopped, so automatic reclaim turned the controls off. On a [standard account](#on-a-standard-account) it never starts. |
| Route lost, player off or safety stop | Check output selection and turn the controls back on after confirming voice is off. An active player alone cannot prove ownership of media commands. |
| Motion ready or Double nod | Motion calibrated or a stop gesture was recognized. Turn on Double nod to stop and try it in a dry run first. |

If the route stays healthy but no command arrives, check whether Control Center still shows DiveKey as the player. Test its Pause control in a dry run. A missed event alone cannot identify where macOS routed the gesture. Hold the talk shortcut and release to stop as a fallback.
