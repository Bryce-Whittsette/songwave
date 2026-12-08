# SongWave for iPhone

**Development prototype — no iPhone download yet.** The public DMG is for Mac. The standalone iPhone project lives here in `Mobile/SongWaveiOS.xcodeproj`; a Mac connection is not required for playback.

## What you can play

| Source | What SongWave does |
| --- | --- |
| Audio files opened inside SongWave | Plays audio with on-device **Beat**, **Voice** or **Both** haptics. Includes intensity, audio on/off, artwork and progress. Light analysis can include other instruments; this is not AI stem isolation. |
| Apple Music played inside SongWave | Searches and plays songs through MusicKit. Uses Apple's Music Haptics for songs with matched haptic tracks, when enabled and available. Apple controls that haptic mix and intensity. |
| Spotify, YouTube or another iPhone app | The iOS 27 development check can request an audio stream through Apple's system picker. App compatibility and physical haptics while SongWave is in the background still need device testing. |

Custom file haptics require a supported physical iPhone and work while SongWave is on screen. Audible file playback can continue in the background; haptics-only playback pauses there. Native Music Haptics follow Apple's device, setting and track availability. No restore exploit, device modification or helper app is used.

For Apple Music, enable **Settings → Accessibility → Music Haptics**. A subscription and configured SongWave App ID are needed for catalog playback. The app checks the current authorization status rather than asking again on every launch. [Apple's Music Haptics integration](https://developer.apple.com/documentation/mediaaccessibility/music-haptics).

## Run the development build

These steps are for developers testing the prototype. They are not the eventual public installation flow.

1. Install Xcode with an iOS SDK. The deployment minimum is iOS 18.0. Open **Mobile/SongWaveiOS.xcodeproj** and select **SongWaveMobile**.
2. Under **Signing & Capabilities**, choose your development team. Change the bundle identifier if testing your own copy.
3. Connect and select a supported iPhone, then click **Run**. Open an audio file inside SongWave and tap **Play**.
4. For Apple Music, register the matching App ID and enable its **MusicKit App Service** in the Apple developer account. No private API or invented MusicKit entitlement is required. [Apple's setup instructions](https://developer.apple.com/help/account/services/musickit/).

Unsigned compile checks, from the repository root:

```sh
xcodebuild -project Mobile/SongWaveiOS.xcodeproj -scheme SongWaveMobile \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

```sh
xcodebuild -project Mobile/SongWaveiOS.xcodeproj -scheme SongWaveMobile \
  -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

## Check cross-app listening on iOS 27

Use Xcode 27 and a signed Debug build on a physical iPhone running iOS 27 or later. Turn off Apple's Music Haptics during the check so you can distinguish SongWave's pulses. In SongWave, open **Settings → Cross-App Listening → Choose media app**. Use Apple's picker to approve capture and play audio in the selected app for at least 30 seconds. Try play and pause, and check whether you feel pulses only during playback while the media app is on screen. Return to SongWave and tap **Stop listening** to see whether it received audible buffers and whether Core Haptics accepted pulse requests while it was in the background. Repeat separately for each media app. An accepted request doesn’t prove that the iPhone physically pulsed.

The check processes audio on the device and saves or sends no audio or video. Apple's system sharing control can also end the session. The check is available only in Debug builds. [Apple’s iOS ScreenCaptureKit guide](https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-on-ios).

## Implementation

The file player shares SongWave's Light DSP sources with the Mac app. The render callback copies PCM into a fixed 32,768-sample ring with a nonblocking lock attempt. A serial 16 ms analysis schedule consumes at most the newest 80 ms, discarding backlog instead of progressively increasing latency. This schedule is not a measured end-to-end latency guarantee.

Analysis and PCM collection stop when hidden, paused, unsupported or at zero intensity. The player caches downsampled cover art, publishes progress at 4 Hz only in the foreground, and does not load the desktop AI model. Files are copied to temporary local storage; there is no audio upload or mobile backend. Temporary imports are cleared on the next launch.

Core Haptics maps detected attacks to transients and bass/voice envelopes to bounded continuous intensity and sharpness. It does not reproduce an audio waveform or promise separate physical pitches. Stop, interruption and source changes invalidate pending operations. Media-services reset recreates the audio graph and requires explicit playback again.

## Before a public beta

- Sign the app with the owner's development team and configure the MusicKit App Service.
- Test physical haptics, comfort, audible/muted playback, repeated source changes, file completion, calls, headphones, lock/unlock and service resets on iPhone.
- Measure whole-app energy and audio-to-touch alignment on speakers, wired output and Bluetooth. Current desktop timing offsets are not iPhone measurements.
- Check VoiceOver, large text and feedback from Deaf and hard-of-hearing listeners. This prototype has no validated accessibility-benefit claim.
- Finish the app icon, first-run guidance, App Store privacy details and distribution review.

The intended easy beta installation is **TestFlight**, with a link from this repository. External testing requires Apple's beta review; there is no public invite link yet. [TestFlight distribution](https://developer.apple.com/testflight/).
