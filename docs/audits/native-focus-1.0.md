# Real foreground switching: native verification

The previous UI-provider gap is closed for **foreground activation on this Mac**. A standalone AppKit harness sent real `NSRunningApplication.activate(options:)` requests to the already-running SongWave and Spotify processes, polled the actual foreground PID, and independently logged workspace activation notifications. No UI-provider session, AppleScript permission, new Accessibility grant, app rebuild, signing change or recording-access change was needed.

## Recorded result — November 28

Installed SongWave **1.0.0 build 24**, M4 MacBook Air/Mac16,13, macOS 27.3 beta/26C5047e, built-in 48 kHz route. Speakers + haptics, Beat, 100% intensity; synthetic local audio; keyboard lighting off. Two utility CPU workers ran during the normal Ultra burst.

| Check | Observation |
| --- | --- |
| Real foreground changes | **40/40** requests confirmed by foreground PID: 20 SongWave, 20 Spotify. |
| Independent OS notifications | **40** matching workspace activation notifications. |
| Switching interval | 8.84 seconds from first to last confirmation, about 4.4 changes/second. |
| Activation confirmation | Maximum observed 18.44 ms with 10 ms polling. This is not haptic latency. |
| App-state observations | 80 samples reported audio detected, listening active and haptics enabled. Visual level readings changed; the recorded range includes zero through about 0.665. |
| Ultra deadline | Present at the first confirmed burst observation; disappeared about 45 seconds later. No forced extension or thermal bypass. |
| Recovery | AX polling confirmed the audio indication cleared after stopping the owned player. Output mode, intensity and enabled-haptics state were retained. CPU workers/player stopped and the original foreground app was restored. |

The [categorical/numeric trace](data/native-focus-2026-11-28.jsonl) contains relative timestamps, target categories, state flags and meter values. It contains no PIDs, titles, recordings, personal paths or account names. The offline suite validates the trace and rejects activation requests without observed changes, missing identities, frozen meters, unexpected fields and incomplete cleanup evidence.

## Reproduce deliberately

Evidence-only checks, safe in CI:

```sh
bash Tests/test-live-focus.sh
```

Live run, **explicit opt-in**:

```sh
bash Tests/test-live-focus.sh --run > /tmp/songwave-focus.jsonl
```

SongWave and Spotify must already be running. SongWave must be listening in Speakers + haptics with haptics enabled, no other audio playing and no active Ultra/cooldown. The helper requires existing Accessibility access and exits if it is absent; it never requests a new grant. It creates temporary synthetic audio, starts one ordinary 45-second Ultra burst with lighting off, changes real app focus 40 times, verifies visible feedback, and restores focus. Avoid interacting with the desktop during the run. SIGINT/SIGTERM trigger cleanup; the app's own burst limit remains in force. The source file and owned player are disposable; personal playback is neither started nor selected.

## Why this is stronger than the earlier attempt

The old provider reset during batched actions, and AX Raise alone produced no verified activation events. A zero-event observer could not establish a successful switch. The native helper initializes its own accessory AppKit event loop, issues actual activation requests, and checks foreground identity after each one. AppKit documents that an accepted activation request does not itself guarantee activation; the harness therefore requires both request acceptance and observed PID change. It also resolves checkbox labels through their native AX title-element relationship rather than treating an unlabeled child as a control.

## Scope

This verifies real OS foreground changes and observable continuity on one installed release/Mac. It uses the same activation lifecycle exercised by app switching, **not literal Cmd-Tab key injection**. Spotify stayed paused; test audio came from an owned local player. It does not verify live provider-to-provider audio handoff, continuous waveform quality, individual haptic pulses, physical latency or subjective sensation. UI states and changing levels cannot prove every PCM frame or motor actuation. No production focus bug was found, so app code was not changed for this pass.

The public installer remains 1.0.0; this reproducible harness and evidence are repository additions. Protected DSP/model files, appearance, signing and notarization remain unchanged.
