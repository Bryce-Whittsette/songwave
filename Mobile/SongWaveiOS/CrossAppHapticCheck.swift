#if DEBUG && compiler(>=6.4) && canImport(ScreenCaptureKit)
import AVFoundation
import ScreenCaptureKit
import SwiftUI

@available(iOS 27.0, *)
struct CrossAppHapticCheck: View {
    let stopLocalPlayback: () -> Void
    @StateObject private var capture = CrossAppCapture()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Form {
            Section {
                Text("Choose a media app in the system picker, then play audio in that app. SongWave analyzes audio on this iPhone and requests a short pulse on detected beats. It doesn’t save or send audio or video.")
                Button("Choose media app") {
                    stopLocalPlayback()
                    capture.chooseSource()
                }.disabled(capture.phase != .idle)
                Button("Stop listening", action: capture.stop).disabled(capture.phase != .listening)
            }
            Section("Session") {
                Text(capture.status)
                if let summary = capture.summary { Text(summary) }
            }
        }
        .navigationTitle("Cross-App Listening")
        .onChange(of: scenePhase) { _, phase in capture.setBackground(phase == .background) }
        .onDisappear { capture.stop() }
    }
}

@available(iOS 27.0, *)
@MainActor
private final class CrossAppCapture: NSObject, ObservableObject, SCContentSharingPickerObserver, SCStreamDelegate {
    enum Phase { case idle, choosing, starting, listening, stopping }
    @Published private(set) var phase = Phase.idle
    @Published private(set) var status = "Choose the app you want to listen to."
    @Published private(set) var summary: String?
    private var stream: SCStream?
    private var output: CrossAppAudioOutput?
    private var background = false

    func chooseSource() {
        guard phase == .idle else { return }
        let picker = SCContentSharingPicker.shared
        guard picker.isAvailable else { status = "Screen sharing is unavailable on this device."; return }
        phase = .choosing
        summary = nil
        status = "Waiting for your selection."
        picker.add(self)
        picker.isActive = true
        picker.present()
    }

    private func start(_ filter: SCContentFilter) async {
        guard phase == .choosing else { return }
        phase = .starting
        status = "Starting audio capture…"
        let configuration = SCStreamConfiguration()
        configuration.capturesAudio = true
        configuration.sampleRate = 48_000
        configuration.channelCount = 1
        configuration.excludesCurrentProcessAudio = true
        let output = CrossAppAudioOutput()
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        self.output = output
        self.stream = stream
        output.setBackground(background)
        do {
            try stream.addStreamOutput(output, type: .audio, sampleHandlerQueue: output.queue)
            try await stream.startCapture()
            guard self.stream === stream else { try? await stream.stopCapture(); return }
            guard phase == .starting else { return }
            phase = .listening
            status = "Listening. Play media in the selected app, then return and tap Stop listening to see the result."
        } catch {
            guard self.stream === stream else { return }
            finish("Couldn’t start listening. \(error.localizedDescription)")
        }
    }

    func setBackground(_ value: Bool) {
        background = value
        output?.setBackground(value)
    }

    func stop() {
        guard phase != .idle && phase != .stopping else { return }
        guard let stream else { finish("Selection canceled."); return }
        phase = .stopping
        status = "Stopping…"
        summary = output?.stop()
        Task {
            do {
                try await stream.stopCapture()
                if self.stream === stream { finish("Listening stopped.") }
            } catch {
                guard self.stream === stream else { return }
                if stream.isCapturing {
                    status = "Audio analysis stopped. End screen sharing with the system sharing control."
                    phase = .listening
                } else {
                    finish("Listening stopped.")
                }
            }
        }
    }

    private func finish(_ message: String) {
        if let output { summary = output.stop() }
        let picker = SCContentSharingPicker.shared
        picker.remove(self)
        picker.isActive = false
        output = nil
        stream = nil
        status = message
        phase = .idle
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        guard stream == nil else { return }
        Task { await start(filter) }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in if phase == .choosing { finish("Selection canceled.") } }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor in if phase == .choosing { finish("Couldn’t open the system picker. \(error.localizedDescription)") } }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            if self.stream === stream { finish("Screen sharing ended. \(error.localizedDescription)") }
        }
    }
}

@available(iOS 27.0, *)
private final class CrossAppAudioOutput: NSObject, SCStreamOutput {
    let queue = DispatchQueue(label: "songwave.mobile.cross-app-audio", qos: .userInitiated)
    private let haptics = MobileHaptics()
    private let tuning = OutputMode.assist.defaults
    private var spectrum: Spectrum?
    private var sampleRate = 0.0
    private var active = true
    private var background = false
    private var backgroundAudioBuffers = 0
    private var backgroundPulseRequests = 0
    private var receivedAudio = false
    private var hapticError: String?

    func setBackground(_ value: Bool) { queue.async { self.background = value } }

    func stop() -> String {
        queue.sync {
            active = false
            haptics.stop()
            spectrum = nil
            let audio = receivedAudio ? "Received media audio." : "No audible media samples received."
            let counts = "Background audio buffers: \(backgroundAudioBuffers). Background pulse requests accepted: \(backgroundPulseRequests)."
            return [audio, counts, hapticError].compactMap { $0 }.joined(separator: " ")
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard active, type == .audio, buffer.isValid, let description = buffer.formatDescription else { return }
        let format = AVAudioFormat(cmAudioFormatDescription: description)
        guard format.channelCount == 1, format.sampleRate.isFinite, (8_000...192_000).contains(format.sampleRate) else { return }
        let count = min(buffer.numSamples, Int(format.sampleRate * 0.08))
        guard count > 0, let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else { return }
        pcm.frameLength = AVAudioFrameCount(count)
        guard (try? buffer.copyPCMData(fromRange: (buffer.numSamples - count)..<buffer.numSamples,
                                       into: pcm.mutableAudioBufferList)) != nil else { return }
        if sampleRate != format.sampleRate {
            sampleRate = format.sampleRate
            spectrum = try? Spectrum(sampleRate: sampleRate)
        }
        guard let spectrum else { return }
        if let samples = pcm.floatChannelData?[0] {
            for index in 0..<count { spectrum.append(samples[index].isFinite ? samples[index] : 0) }
        } else if let samples = pcm.int16ChannelData?[0] {
            for index in 0..<count { spectrum.append(Float(samples[index]) / 32_768) }
        } else { return }
        let analysis = spectrum.frame(tuning: tuning, mode: .assist, includeBands: false)
        if analysis.hasAudio {
            receivedAudio = true
            if background { backgroundAudioBuffers += 1 }
        }
        guard haptics.supported, analysis.beatStrength > 0 else { return }
        // One-shot beats avoid a sustained vibration if the system suspends capture.
        var pulse = SignalFrame.empty
        pulse.beatStrength = analysis.beatStrength
        pulse.beatFrequency = analysis.beatFrequency
        do {
            try haptics.render(pulse, focus: .beat, gain: 0.25)
            if background { backgroundPulseRequests += 1 }
        } catch {
            hapticError = "A haptic request failed. \(error.localizedDescription)"
            haptics.stop()
        }
    }
}
#endif
