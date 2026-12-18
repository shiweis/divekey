# Skydive progress probe

This standalone Mac diagnostic watches for changes in the interface Skydive exposes to Accessibility. It cannot determine whether Skydive is idle, measure usage or cancel a task. DiveKey does not run the probe.

## Running a check

Build from the repository root. With one copy of Skydive already running, the second command watches for up to 120 seconds. The allowed range is 1–300 seconds. Press Control-C to finish early.

```sh
./build-progress-probe.sh
build/progress-probe 120
```

The probe needs Accessibility access. It never starts voice or presses a control. For a comparison, keep the composer visible, leave the overlay untouched and note when the final line appears. Leave **Settings → Task time limit** unchecked in DiveKey to rule out automatic cancellation during the test.

The probe reads Session menu titles and enabled states, element roles, sizes, static text ranges or character counts, busy flags and change notifications. It skips text fields, text areas and web content. It compares successive measurements in memory. It never requests the response text, window titles, screen frames or audio. It prints elapsed time and fixed categories to standard output and writes no files.

| Output | Meaning |
| --- | --- |
| `voice=start` or `voice=stop` | Which voice command the menu offers. This alone cannot verify microphone activity. |
| `task=enabled` or `task=disabled` | Whether **Session → Stop Skydive** is clickable. The app can stay open in either state. |
| `text=range` or `text=size` | At least one static text element exposes that metadata. It might be a control label. |
| `range-up`, `range-down`, `text-event` | A range or count changed, or Accessibility announced a static text change. Scrolling and relabeling can also produce these signals. |
| `text-nodes`, `window`, `layout-event` | The number of static text elements changed, window geometry changed, or the app announced layout activity. |
| `progress=yes` or `busy=yes` | A progress indicator role or a busy flag was present in the sampled interface. |
| `partial` or `?` | A read or scan was incomplete, or the command state was ambiguous. The probe skips comparisons across incomplete scans. |

## What it found

During two long writing tasks, Skydive's interface exposed no growing text, no text change notifications, no busy flag and no progress indicator while the answer was still arriving. Treat a quiet display as inconclusive. The measurements, and the task time limit checks made with this probe, are in the [findings log](../../docs/FINDINGS.md#what-skydive-shows-about-a-task).
