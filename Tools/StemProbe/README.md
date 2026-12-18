# AirPods stem probe

This standalone Mac command-line tool checks what the system exposes when an earbud is squeezed. It reads filtered system logs or an existing PacketLogger file. It never registers as a media player, sends Bluetooth commands, opens an audio stream, or starts voice. The DiveKey app does not include or run it.

**Physical gestures still work normally.** A double-squeeze can skip a track, open a player or trigger an armed copy of DiveKey. For a hands-on check, stop playback first and quit DiveKey or turn on its Dry run. A dry run keeps ordinary squeeze tests out of live voice. It cannot prevent other apps from receiving media commands. Use replay alone to investigate an existing playback incident.

## What it found

On one pair of AirPods Pro 2, every double squeeze reached the Mac as a Bluetooth Next command with no side attached, and macOS sent it to whichever app held Now Playing. A timing pattern predicted the side in one session, but DiveKey never uses it. No raw stem reports appeared in the logs. The details are in the [findings log](../../docs/FINDINGS.md#how-a-squeeze-reaches-the-mac).

The probe stays passive. To repeat the active trials, use [DiveKey's AirPods controls in a dry run](../../docs/GUIDE.md#airpods-controls).

## Repeat a trial

From the project root on macOS 26+ with a Swift toolchain, run

```sh
./build-stem-probe.sh
build/stem-probe --live 60
```

1. Note the headphone model, firmware, macOS version and which earbud was worn first. Keep other accessories idle. Wait for the observation message.
2. Use a known sequence with both sides, waiting about three seconds between double-squeezes. Leave at least two seconds after the last one. Check for one Bluetooth Next per squeeze. A route line describes the same command's destination.
3. If a pattern appears, fix the prediction rule in advance. Have someone choose a new mixed sequence and reveal it only after recording the prediction. Treat missing or extra commands, overlapping windows and incomplete records as inconclusive.
4. To check portability, repeat after reconnecting, reversing which earbud is worn first, and changing device or software version. A mapping could disappear or reverse. No compatibility has been established for other AirPods, generic Bluetooth headsets or future updates.

To inspect a past interval, substitute a local start time and duration. Both log modes accept 1–120 seconds.

```sh
build/stem-probe --replay '2026-01-01 12:00:00' 30
```

The probe filters `bluetoothd`, `audioaccessoryd` and `mediaremoted` through macOS `log`. Access depends on local permissions and retention. Redactions, dropped events and changed message formats can be invisible to the reader. It discards raw lines, prints timestamps and fixed categories, and writes no trace file. It checks for incomplete timing windows and sorts events by their system timestamps. Text hints and timing counts are separate from decoded report candidates.

## Optional offline packet check

`build/stem-probe --packet-log FILE.pklg` reads an existing local [PacketLogger file](https://github.com/wireshark/wireshark/blob/master/wiretap/packetlogger.c). Keep captures private as they can include unrelated Bluetooth traffic. No capture software or profile is needed for the log modes.

The decoder checks for the [reverse-engineered stem report](https://github.com/AlexAli29/auricle/blob/main/docs/PROTOCOL.md) `04 00 04 00 19 00 PP BB`. The press byte ranges from `05` to `08` for single, double, triple and long presses. The final byte is `01` for left or `02` for right. The file reader accepts only complete, unfragmented inbound ACL frames on dynamic L2CAP channels. It does not identify the peer or negotiate a channel. This path passed synthetic tests only. A missing report does not establish that the headphones lack support.
