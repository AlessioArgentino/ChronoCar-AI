// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import AVFoundation
import Foundation

/// Short synthesized tones for race cues: countdown lights, green flag, lap chime, checkered flag.
final class SoundManager {
    var enabled = true

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channelCount: 1)!
    private let engineReady: Bool

    init() {
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        engineReady = (try? engine.start()) != nil
    }

    func countdownBeep(lightsLit: Int) {
        play(frequencyHz: 440.0 + 110.0 * Double(lightsLit - 1), duration: 0.12)
    }

    func greenFlag() {
        play(frequencyHz: 880.0, duration: 0.45)
    }

    func lapChime() {
        play(frequencyHz: 990.0, duration: 0.12)
        play(frequencyHz: 1320.0, duration: 0.18)
    }

    func checkeredFlag() {
        play(frequencyHz: 784.0, duration: 0.22)
        play(frequencyHz: 1046.0, duration: 0.5)
    }

    private func play(frequencyHz: Double, duration: Double) {
        guard enabled, engineReady else { return }
        let frameCount = AVAudioFrameCount(Double(44_100) * duration)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else { return }
        buffer.frameLength = frameCount
        guard let channel = buffer.floatChannelData?[0] else { return }

        let fadeFrames = max(1, frameCount / 10)
        let angularStep = 2.0 * Double.pi * frequencyHz / 44_100.0
        for i in 0..<Int(frameCount) {
            var envelope = 1.0
            if i < fadeFrames {
                envelope = Double(i) / Double(fadeFrames)
            } else if i > Int(frameCount) - fadeFrames {
                envelope = Double(Int(frameCount) - i) / Double(fadeFrames)
            }
            channel[i] = Float(sin(angularStep * Double(i)) * envelope * 0.22)
        }
        player.scheduleBuffer(buffer, at: nil, options: [], completion: nil)
    }
}