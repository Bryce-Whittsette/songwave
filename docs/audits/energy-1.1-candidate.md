# Energy work for a possible 1.1 release

## Changes

- Cache spectrum display band boundaries when the analyzer starts, instead of recalculating logarithmic boundaries on each frame.
- Reuse the two FFT magnitude buffers by swapping them after a frame. Reset the existing history buffer during silence rather than allocating a new one.
- Stop calculating the 44 display bands while every visual consumer is hidden. Audio capture, classification, beat/voice analysis and the motor scheduler keep their existing cadence. A visible window resumes bands on its next audio update.
- Keep Regular's visible signal trace at its existing 60 frames per second.
- Add a saved Regular / Performance choice in the player and General settings. Regular retains the original 8 ms Beat and 16 ms Voice render periods and 60 fps trace. Performance uses 16 ms Beat render periods, keeps 16 ms Voice motor pulses while analyzing every other tick, and draws up to 30 fps. Authored local-file patterns retain their original 8 ms schedule. The choice changes the active timer without restarting capture or the song.

## Evidence and limits

The synthetic 24 kHz analyzer fixture gave the same output checksum before and after the caching/buffer change (160432.98681966 over 20,000 frames). Alternating runs took 0.68–0.71 seconds before and 0.68–0.69 seconds after on this host. These short isolated timings do not measure whole-app energy. A separate hidden-band fixture checks unchanged beat strength, pitch, output level, voice tones and resumed bands across both output modes and Beat/Both focus.

Performance deliberately samples attacks less often and draws the trace less often than Regular. That can soften or delay a very short beat or vocal change. The music source, focus choices, EQ, optional isolation, call suppression and output safety remain available in both modes. No battery, temperature or macOS Energy Impact reduction is claimed from timer arithmetic alone.

The complete default suite passed, including rhythm, combined-focus, display and playback-lifecycle fixtures. The full macOS source compiled and `build.sh` produced a signed review app. The review artifact is `.build/energy-1.1-review/SongWave-review.zip`; its extracted app passed `codesign --verify --deep --strict` in `/tmp`. The project workspace's file provider attaches extended attributes to unpacked app bundles, so retain the archive and extract it outside that workspace for review. In this environment Xcode's SwiftUI macro/plugin server needs the local compiler's `-disable-sandbox` option; the unmodified build/test commands initially failed at macro startup. This is a local tooling workaround, not an app runtime change.

## Release gate

Run the review app on a Mac and compare it with 1.0.0 build 24 using the same song, output route, focus, volume and power state. After settling, record five minutes each with the player visible and fully hidden, plus a paused state. Capture Activity Monitor CPU, Energy Impact and memory, and observe whether macOS still reports significant energy use. Confirm haptics, voice focus, calls, muting, window recovery and Ultra. Repeat Isolated separately because its model cost is different. Only decide on 1.1 after the observed energy result. The review build retains the 1.0.0 version label and is not a published release.
