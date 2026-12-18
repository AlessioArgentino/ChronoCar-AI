// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import AVFoundation
import ChronoCarCore
import Foundation

/// Speaks lap times in Italian using the best installed Italian voice.
///
/// A dedicated queue keeps the commentary usable in a real race: if several cars
/// cross at once the oldest pending announcements are dropped instead of building
/// a long, stale backlog. Must be used from the main thread.
final class LapAnnouncer: NSObject, AVSpeechSynthesizerDelegate {
    var enabled = true {
        didSet {
            if !enabled && oldValue { clear() }
        }
    }

    private let synthesizer = AVSpeechSynthesizer()
    private let voice: AVSpeechSynthesisVoice?
    private var pending: [AVSpeechUtterance] = []
    private var current: AVSpeechUtterance?
    /// Never queue more than this many announcements: with many cars the oldest
    /// pending ones are discarded so the voice stays close to real time.
    private let maxPending = 3

    override init() {
        voice = Self.bestItalianVoice()
        super.init()
        synthesizer.delegate = self
    }

    /// Queues the announcement for a completed lap using the configured
    /// verbosity and time precision.
    func announce(
        lap: LapRecord,
        car: CarProfile?,
        style: LapAnnouncementStyle = .compact,
        timePrecision: LapAnnouncementTimePrecision = .tenths
    ) {
        guard enabled else { return }
        let text = LapAnnouncementComposer.announcement(
            for: lap,
            car: car,
            style: style,
            precision: timePrecision
        )
        guard !text.isEmpty else { return }

        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = 0.52
        utterance.pitchMultiplier = 1.0
        utterance.volume = 1.0
        // Let the lap chime breathe when the queue is idle.
        utterance.preUtteranceDelay = (current == nil && pending.isEmpty) ? 0.22 : 0.0

        pending.append(utterance)
        if pending.count > maxPending {
            pending.removeFirst(pending.count - maxPending)
        }
        pump()
    }

    /// Drops queued announcements and stops the current one (reset, audio off).
    func clear() {
        pending.removeAll()
        current = nil
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
    }

    private func pump() {
        guard enabled, current == nil, !pending.isEmpty else { return }
        let next = pending.removeFirst()
        current = next
        synthesizer.speak(next)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in
            guard let self, utterance === self.current else { return }
            self.current = nil
            self.pump()
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in
            guard let self, utterance === self.current else { return }
            self.current = nil
            self.pump()
        }
    }

    /// Picks the highest-quality Italian voice installed on the machine
    /// (premium > enhanced > default), falling back to the system Italian voice.
    private static func bestItalianVoice() -> AVSpeechSynthesisVoice? {
        let italian = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("it") }
        let best = italian.max { qualityRank($0.quality) < qualityRank($1.quality) }
        return best ?? AVSpeechSynthesisVoice(language: "it-IT")
    }

    private static func qualityRank(_ quality: AVSpeechSynthesisVoiceQuality) -> Int {
        switch quality {
        case .premium: return 3
        case .enhanced: return 2
        default: return 1
        }
    }
}
