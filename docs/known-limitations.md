# Current verification limits

- **Real foreground activation is verified on one Mac.** The [native focus pass](audits/native-focus-1.0.md) confirmed 40 foreground changes during a bounded Ultra/load test. Literal Cmd-Tab key delivery, live Spotify/Music/browser audio handoff and other Macs/routes still need testing.
- **Physical feel and sync need listener/device evidence.** UI activity and driver-boundary tests do not measure motor timing, comfort or every audible glitch. [Validation matrix](validation.md).
- **Energy evidence is preliminary.** Source/load CPU and RSS observations are not controlled battery or thermal benchmarks. [Protocol and observations](energy.md).
- **Capture permission and calls remain OS-dependent.** Current live capture succeeded without a grant change, but real revoke/regrant/call behavior and the historical registration stall across sessions remain open. [Investigation](audits/capture-authorization-1.0.md).
- **Distribution identity is unfinished.** Developer ID/notarization and clean-account/update validation remain on the [launch roadmap](launch-readiness.md). The public installer is 1.0.0; later source commits require a later installer release.
- **Accessibility remains a listener-led goal.** Native labels, navigation, reduced motion and visual feedback have automated checks; Deaf/hard-of-hearing and assistive-technology user testing remains. [Accessibility scope](accessibility.md).

All reported findings distinguish live observations, simulated boundaries and untested hardware behavior.
