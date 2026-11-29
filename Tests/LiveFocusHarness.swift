import AppKit
import ApplicationServices
import Foundation
import os

enum FocusFailure: String, Error {
    case optInRequired, accessibilityUnavailable, targetsUnavailable, startingState, audioAlreadyPlaying
    case attributeUnavailable, actionFailed, noAudio, activationFailed, insufficientEvidence
    case ultraFailed, ultraEndedEarly, ultraDidNotExpire, stateChanged, sourceDidNotClear, restoreFailed, interrupted
}

@MainActor final class LiveFocusTrial {
    private let start = ProcessInfo.processInfo.systemUptime
    private var assessment = FocusAssessment()
    private var player: Process?
    private var load: [Thread] = []
    private let loading = OSAllocatedUnfairLock(initialState: true)
    private var original: NSRunningApplication?
    private var songwave: NSRunningApplication?
    private var spotify: NSRunningApplication?
    private var root: AXUIElement?
    private var widget: AXUIElement?
    private var ownedUltra = false, ownedSheet = false
    private var observer: NSObjectProtocol?
    private var directory: URL?
    private var savedIntensity: String?
    private var cancelled = false
    func cancel() { cancelled = true }
    private func checkCancellation() throws { if cancelled { throw FocusFailure.interrupted } }
    private var app: NSRunningApplication { songwave! }
    private var seconds: Double { ProcessInfo.processInfo.systemUptime - start }

    private func emit(_ event: FocusEvidence) {
        assessment.observe(event)
        if let bytes = try? JSONEncoder().encode(event), let text = String(data: bytes, encoding: .utf8) { print(text) }
    }
    private func category(_ pid: pid_t?) -> FocusTarget {
        if pid == songwave?.processIdentifier { return .songwave }
        if pid == spotify?.processIdentifier { return .spotify }
        return .other
    }
    private func attribute(_ element: AXUIElement, _ key: String) -> Any? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value
    }
    private func find(id: String? = nil, label: String? = nil) -> AXUIElement? {
        guard let root else { return nil }
        var pending = [root], count = 0
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        while let element = pending.popLast(), count < 400, ProcessInfo.processInfo.systemUptime < deadline {
            count += 1
            if let id, attribute(element, kAXIdentifierAttribute) as? String == id { return element }
            if let label, (attribute(element, kAXDescriptionAttribute) as? String == label || attribute(element, kAXTitleAttribute) as? String == label) { return element }
            if let label, let relation = attribute(element, kAXTitleUIElementAttribute),
               CFGetTypeID(relation as CFTypeRef) == AXUIElementGetTypeID() {
                let title = unsafeBitCast(relation as CFTypeRef, to: AXUIElement.self)
                if attribute(title, kAXValueAttribute) as? String == label { return element }
            }
            pending.append(contentsOf: attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? [])
        }
        return nil
    }
    private func wait(_ seconds: Double = 3, _ predicate: () -> Bool) async throws {
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        while !predicate() && ProcessInfo.processInfo.systemUptime < deadline { try checkCancellation(); try await Task.sleep(for: .milliseconds(40)) }
        guard predicate() else { throw FocusFailure.attributeUnavailable }
    }
    private func press(id: String? = nil, label: String? = nil) async throws {
        try await wait { self.find(id: id, label: label) != nil }
        guard let element = find(id: id, label: label), AXUIElementPerformAction(element, kAXPressAction as CFString) == .success else { throw FocusFailure.actionFailed }
    }
    private func selected(_ label: String) -> Bool { find(label: label).flatMap { attribute($0, kAXSelectedAttribute) as? NSNumber }?.boolValue == true }
    private func enabledHaptics() -> Bool { find(label: "Haptics").flatMap { attribute($0, kAXValueAttribute) as? NSNumber }?.boolValue == true }
    private func sample() throws -> FocusEvidence {
        if widget == nil || attribute(widget!, kAXValueAttribute) == nil { widget = find(id: "music.activity") }
        guard let widget, let level = attribute(widget, kAXValueAttribute) as? NSNumber,
              let description = attribute(widget, kAXValueDescriptionAttribute) as? String else { throw FocusFailure.attributeUnavailable }
        return FocusEvidence(kind: .sample, seconds: seconds,
            observed: category(NSWorkspace.shared.frontmostApplication?.processIdentifier),
            level: level.doubleValue, audio: description.hasPrefix("Audio detected."),
            listening: find(label: "Stop listening") != nil, haptics: enabledHaptics(), ultra: find(label: "Stop Ultra") != nil)
    }
    private func activate(_ target: NSRunningApplication, record: Bool = true) async throws {
        if record { try checkCancellation() }
        let before = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let at = ProcessInfo.processInfo.systemUptime
        let accepted = target.activate(options: [.activateAllWindows])
        let deadline = at + 1
        while NSWorkspace.shared.frontmostApplication?.processIdentifier != target.processIdentifier && ProcessInfo.processInfo.systemUptime < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let observed = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if record { emit(FocusEvidence(kind: .request, seconds: seconds, expected: category(target.processIdentifier), observed: category(observed),
            accepted: accepted, changed: before != observed, latency: ProcessInfo.processInfo.systemUptime - at)) }
        guard accepted && observed == target.processIdentifier else { throw FocusFailure.activationFailed }
    }
    private func makeAudio() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("songwave-live-focus-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.directory = directory
        let rate = 24000, frames = rate * 80
        var data = Data("RIFF".utf8)
        func u32(_ n: UInt32) { var v = n.littleEndian; withUnsafeBytes(of: &v) { data.append(contentsOf: $0) } }
        func u16(_ n: UInt16) { var v = n.littleEndian; withUnsafeBytes(of: &v) { data.append(contentsOf: $0) } }
        u32(UInt32(frames * 2 + 36)); data.append(Data("WAVEfmt ".utf8)); u32(16); u16(1); u16(1)
        u32(UInt32(rate)); u32(UInt32(rate * 2)); u16(2); u16(16); data.append(Data("data".utf8)); u32(UInt32(frames * 2))
        data.reserveCapacity(frames * 2 + 44)
        for frame in 0..<frames {
            let t = Double(frame) / Double(rate), beat = t.truncatingRemainder(dividingBy: 0.5)
            let chord = Int(t / 2).isMultiple(of: 2) ? [130.81, 164.81, 196] : [146.83, 174.61, 220]
            var value = chord.reduce(0.0) { $0 + 0.04 * sin(2 * .pi * $1 * t) * exp(-3 * t.truncatingRemainder(dividingBy: 0.25)) }
            value += 0.13 * sin(2 * .pi * 65 * t) * exp(-beat * 35)
            var sample = Int16((max(-1, min(1, value)) * 32767).rounded()).littleEndian
            withUnsafeBytes(of: &sample) { data.append(contentsOf: $0) }
        }
        let url = directory.appendingPathComponent("synthetic.wav")
        try data.write(to: url); return url
    }
    private func startLoad() {
        for _ in 0..<2 {
            let loading = loading
            let thread = Thread {
                var value = 0.1
                while loading.withLock({ $0 }) {
                    for n in 0..<20000 { value = sin(value + Double(n) * 0.00001) }
                    withExtendedLifetime(value) {}
                }
            }
            thread.qualityOfService = .utility; load.append(thread); thread.start()
        }
    }
    private func stopPlayer() async {
        guard let player, player.isRunning else { return }
        player.terminate()
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        while player.isRunning && ProcessInfo.processInfo.systemUptime < deadline { try? await Task.sleep(for: .milliseconds(20)) }
        if player.isRunning { _ = kill(player.processIdentifier, SIGKILL) }
    }
    func cleanup() async -> Bool {
        loading.withLock { $0 = false }
        await stopPlayer()
        if ownedUltra, find(label: "Stop Ultra") != nil { try? await press(label: "Stop Ultra") }
        if ownedSheet { try? await press(label: "Cancel"); if find(label: "Done") != nil { try? await press(label: "Done") } }
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        var restored = true
        if let original {
            do { try await activate(original, record: false) } catch { restored = false }
        }
        if let directory { try? FileManager.default.removeItem(at: directory) }
        emit(FocusEvidence(kind: .finished, seconds: seconds, accepted: restored, code: "cleanup_complete"))
        return restored
    }
    func run() async throws {
        emit(FocusEvidence(kind: .stage, seconds: seconds, code: "preflight"))
        guard AXIsProcessTrusted() else { throw FocusFailure.accessibilityUnavailable }
        original = NSWorkspace.shared.frontmostApplication
        songwave = NSRunningApplication.runningApplications(withBundleIdentifier: "studio.songwave.trackpad").first
        spotify = NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").first
        guard songwave != nil, spotify != nil else { throw FocusFailure.targetsUnavailable }
        root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root!, 0.5)
        try await activate(app, record: false)
        guard selected("Speakers + haptics"), enabledHaptics(), find(label: "Stop listening") != nil,
              find(label: "Stop Ultra") == nil else { throw FocusFailure.startingState }
        savedIntensity = find(label: "Intensity").flatMap { attribute($0, kAXValueAttribute) as? String }
        guard savedIntensity != nil else { throw FocusFailure.attributeUnavailable }
        guard try sample().audio == false else { throw FocusFailure.audioAlreadyPlaying }
        let file = try makeAudio()
        let player = Process(); player.executableURL = URL(fileURLWithPath: "/usr/bin/afplay"); player.arguments = [file.path]
        player.standardOutput = FileHandle.nullDevice; player.standardError = FileHandle.nullDevice
        self.player = player; try player.run()
        emit(FocusEvidence(kind: .stage, seconds: seconds, code: "synthetic_player_started"))
        try await wait(12) { (try? self.sample().audio) == true }
        emit(FocusEvidence(kind: .stage, seconds: seconds, code: "audio_detected"))
        try await press(id: "tools.open"); ownedSheet = true
        try await press(label: "Experiments"); try await press(id: "tools.ultra.open")
        try await wait { self.find(label: "Pulse keyboard backlight") != nil }
        if let lights = find(label: "Pulse keyboard backlight"), (attribute(lights, kAXValueAttribute) as? NSNumber)?.boolValue == true {
            guard AXUIElementPerformAction(lights, kAXPressAction as CFString) == .success else { throw FocusFailure.actionFailed }
        }
        try await press(label: "Start Ultra"); ownedSheet = false; ownedUltra = true
        try await wait { self.find(label: "Stop Ultra") != nil }
        let burst = ProcessInfo.processInfo.systemUptime
        emit(FocusEvidence(kind: .stage, seconds: seconds, code: "ultra_started"))
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let activated = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let pid = activated.processIdentifier, at = ProcessInfo.processInfo.systemUptime
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.emit(FocusEvidence(kind: .notification, seconds: at - self.start, observed: self.category(pid)))
            }
        }
        startLoad()
        for index in 0..<40 {
            try await activate(index.isMultiple(of: 2) ? spotify! : app)
            try await Task.sleep(for: .milliseconds(170))
            if !index.isMultiple(of: 2) {
                let event = try sample(); emit(event)
                guard event.audio == true, event.listening == true, event.haptics == true, event.ultra == true else { throw FocusFailure.stateChanged }
            }
        }
        guard assessment.passedSwitching else { throw FocusFailure.insufficientEvidence }
        while find(label: "Stop Ultra") != nil && ProcessInfo.processInfo.systemUptime - burst < 50 {
            try checkCancellation()
            emit(try sample()); try await Task.sleep(for: .milliseconds(500))
        }
        let duration = ProcessInfo.processInfo.systemUptime - burst
        guard find(label: "Stop Ultra") == nil else { throw FocusFailure.ultraDidNotExpire }
        guard duration >= 43 else { throw FocusFailure.ultraEndedEarly }
        ownedUltra = false; loading.withLock { $0 = false }
        guard selected("Speakers + haptics"), enabledHaptics(),
              find(label: "Intensity").flatMap({ attribute($0, kAXValueAttribute) as? String }) == savedIntensity else { throw FocusFailure.stateChanged }
        await stopPlayer()
        try await wait(6) { (try? self.sample().audio) == false }
        emit(try sample())
        emit(FocusEvidence(kind: .finished, seconds: seconds, accepted: true, code: "verified_foreground_switches_and_recovery"))
    }
}

@main struct LiveFocusHarness {
    @MainActor static func main() {
        setbuf(stdout, nil)
        if CommandLine.arguments.contains("--self-test") {
            do {
                try focusEvidenceSelfTest()
                if CommandLine.arguments.count > 2 { try verifyFocusLog(Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))) }
            } catch { print("Focus evidence verification failed"); exit(1) }; return
        }
        guard CommandLine.arguments.contains("--run") else { print("Opt in with --run; this changes real app focus and requests one normal Ultra burst."); exit(2) }
        let application = NSApplication.shared
        guard application.setActivationPolicy(.accessory) else { print("Activation policy unavailable"); exit(2) }
        let trial = LiveFocusTrial()
        let handlers = [SIGINT, SIGTERM].map { number -> DispatchSourceSignal in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { Task { @MainActor in trial.cancel() } }
            source.resume(); return source
        }
        Task { @MainActor in
            var failed = false
            do { try await trial.run() }
            catch { failed = true; print("{\"kind\":\"failure\",\"code\":\"\((error as? FocusFailure)?.rawValue ?? "unexpected")\"}") }
            if !(await trial.cleanup()) { failed = true; print("{\"kind\":\"failure\",\"code\":\"restoreFailed\"}") }
            for handler in handlers { handler.cancel() }
            if failed { exit(1) }
            application.terminate(nil)
        }
        application.run()
        withExtendedLifetime(handlers) {}
    }
}
