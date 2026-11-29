import Foundation

enum FocusTarget: String, Codable { case songwave, spotify, other }
struct FocusEvidence: Codable {
    enum Kind: String, Codable { case stage, request, notification, sample, finished, failure }
    let kind: Kind
    let seconds: Double
    var expected: FocusTarget?
    var observed: FocusTarget?
    var accepted: Bool?
    var changed: Bool?
    var latency: Double?
    var level: Double?
    var audio: Bool?
    var listening: Bool?
    var haptics: Bool?
    var ultra: Bool?
    var code: String?
}
struct FocusAssessment {
    private(set) var verified = 0, mismatched = 0, audioSamples = 0
    private var levels = Set<Int>()
    mutating func observe(_ event: FocusEvidence) {
        if event.kind == .request {
            if event.accepted == true, event.changed == true, let expected = event.expected,
               expected == event.observed, expected != .other {
                verified += 1
            } else { mismatched += 1 }
        }
        if event.kind == .sample, event.observed == .songwave, event.audio == true, event.ultra == true,
           event.listening == true, event.haptics == true, let level = event.level, level.isFinite, level > 0, level <= 1 {
            audioSamples += 1; levels.insert(Int(level * 10_000))
        }
    }
    var passedSwitching: Bool { verified >= 40 && mismatched == 0 && audioSamples >= 15 && levels.count >= 3 }
}

enum FocusLogFailure: Error { case invalid }
func verifyFocusLog(_ data: Data) throws {
    let allowed: Set<String> = ["kind", "seconds", "expected", "observed", "accepted", "changed", "latency", "level", "audio", "listening", "haptics", "ultra", "code"]
    let codes: Set<String> = ["preflight", "synthetic_player_started", "audio_detected", "ultra_started", "verified_foreground_switches_and_recovery", "cleanup_complete"]
    var assessment = FocusAssessment(), events: [FocusEvidence] = []
    for line in data.split(separator: 10) {
        guard let object = try JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
              Set(object.keys).isSubset(of: allowed),
              object["code"].map({ ($0 as? String).map(codes.contains) ?? false }) ?? true else { throw FocusLogFailure.invalid }
        let event = try JSONDecoder().decode(FocusEvidence.self, from: Data(line))
        guard event.seconds.isFinite, event.seconds >= 0, event.kind != .failure else { throw FocusLogFailure.invalid }
        events.append(event); assessment.observe(event)
    }
    guard assessment.passedSwitching,
          events.filter({ $0.kind == .notification && $0.observed != .other }).count >= 40,
          events.contains(where: { $0.kind == .finished && $0.accepted == true && $0.code == "verified_foreground_switches_and_recovery" }),
          events.last?.accepted == true, events.last?.code == "cleanup_complete" else { throw FocusLogFailure.invalid }
    print("PASS: recorded live focus trace has verified foreground changes, changing audio feedback, OS notifications, recovery and cleanup; only approved categorical/numeric fields.")
}

func focusEvidenceSelfTest() throws {
    var valid = FocusAssessment()
    for index in 0..<60 {
        let target: FocusTarget = index.isMultiple(of: 2) ? .spotify : .songwave
        valid.observe(FocusEvidence(kind: .request, seconds: Double(index) / 4, expected: target, observed: target, accepted: true, changed: true))
        if target == .songwave {
            valid.observe(FocusEvidence(kind: .sample, seconds: Double(index) / 4, observed: target,
                level: 0.5 + Double(index % 7) / 100, audio: true, listening: true, haptics: true, ultra: true))
        }
    }
    precondition(valid.passedSwitching)
    var requestsOnly = FocusAssessment()
    for _ in 0..<60 { requestsOnly.observe(FocusEvidence(kind: .request, seconds: 0, expected: .songwave, observed: .spotify, accepted: true, changed: false)) }
    precondition(!requestsOnly.passedSwitching && requestsOnly.verified == 0, "An activation request is not a foreground change")
    var frozen = FocusAssessment()
    for index in 0..<60 {
        let target: FocusTarget = index.isMultiple(of: 2) ? .spotify : .songwave
        frozen.observe(FocusEvidence(kind: .request, seconds: Double(index), expected: target, observed: target, accepted: true, changed: true))
        frozen.observe(FocusEvidence(kind: .sample, seconds: Double(index), observed: .songwave, level: 0.5,
            audio: true, listening: true, haptics: true, ultra: true))
    }
    precondition(!frozen.passedSwitching, "A frozen level meter must not prove fresh capture")
    var absent = FocusAssessment()
    for _ in 0..<60 { absent.observe(FocusEvidence(kind: .request, seconds: 0, accepted: true, changed: true)) }
    precondition(absent.verified == 0 && !absent.passedSwitching, "Missing identities must not count as matches")
    absent.observe(FocusEvidence(kind: .sample, seconds: 1, observed: .songwave, level: .greatestFiniteMagnitude,
        audio: true, listening: true, haptics: true, ultra: true))
    precondition(absent.audioSamples == 0, "Out-of-range meter values must be rejected before numeric conversion")
    let event = FocusEvidence(kind: .sample, seconds: 1, observed: .songwave, level: 0.5, audio: true, listening: true, haptics: true)
    let data = try JSONEncoder().encode(event)
    let object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    precondition(Set(object.keys) == ["kind", "seconds", "observed", "level", "audio", "listening", "haptics"])
    for invalid in [Data(), Data(#"{"kind":"sample","seconds":0,"song_title":"private"}"#.utf8),
                    Data(#"{"kind":"failure","seconds":0,"code":"/private/path"}"#.utf8)] {
        do { try verifyFocusLog(invalid); preconditionFailure("Malformed/private/incomplete evidence accepted") } catch {}
    }
    print("PASS: focus evidence rejects requests without observed changes, wrong targets and frozen meters; logs contain only categorical state and numeric timings.")
}
