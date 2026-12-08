import Foundation
import AVFoundation
import Combine
import UIKit

@MainActor
final class EinkBrightnessController: ObservableObject {
    static let shared = EinkBrightnessController()

    private var savedBrightness: CGFloat?
    private var appliedEinkBrightness = false

    private init() {}

    func sync(enabled: Bool, panel: String) {
        guard let screen = activeScreen else { return }
        if enabled {
            if !appliedEinkBrightness {
                savedBrightness = screen.brightness
                appliedEinkBrightness = true
            }
            let target: CGFloat = (panel == "oled") ? 0.14 : 0.22
            if screen.brightness > target {
                screen.brightness = target
            }
        } else {
            restore()
        }
    }

    func restore() {
        guard appliedEinkBrightness else { return }
        if let prev = savedBrightness, let screen = activeScreen {
            screen.brightness = prev
        }
        savedBrightness = nil
        appliedEinkBrightness = false
    }

    private var activeScreen: UIScreen? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.screen
    }
}

@MainActor
final class NovelSpeechPlayer: NSObject, AVSpeechSynthesizerDelegate {
    private(set) var isPlaying = false
    private(set) var isPaused = false
    private(set) var rateMultiplier: Float = 1.0
    private(set) var progressText = ""

    var onStateChanged: (() -> Void)?

    private let synthesizer = AVSpeechSynthesizer()
    private var sentences: [String] = []
    private var currentSentenceIndex = 0
    private var onChapterFinished: (() -> Void)?
    private var stopRequested = false

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    var statePayload: [String: Any] {
        [
            "isPlaying": isPlaying,
            "isPaused": isPaused,
            "rateMultiplier": Double(rateMultiplier),
            "progressText": progressText,
        ]
    }

    func start(text: String, onFinished: @escaping () -> Void) {
        stop()
        let cleaned = NovelText.plain(text)
        let split = splitSentences(cleaned)
        guard !split.isEmpty else { return }
        stopRequested = false
        sentences = split
        currentSentenceIndex = 0
        onChapterFinished = onFinished
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        isPlaying = true
        isPaused = false
        speakCurrent()
    }

    func togglePause() {
        guard isPlaying else { return }
        if isPaused {
            synthesizer.continueSpeaking()
            isPaused = false
        } else {
            synthesizer.pauseSpeaking(at: .word)
            isPaused = true
        }
        onStateChanged?()
    }

    func cycleRate() {
        let rates: [Float] = [0.85, 1.0, 1.25, 1.5]
        let idx = rates.firstIndex(where: { abs($0 - rateMultiplier) < 0.05 }) ?? 1
        rateMultiplier = rates[(idx + 1) % rates.count]
        if isPlaying && !isPaused {
            let resumeIdx = currentSentenceIndex
            stopRequested = true
            synthesizer.stopSpeaking(at: .immediate)
            stopRequested = false
            currentSentenceIndex = resumeIdx
            speakCurrent()
        } else {
            onStateChanged?()
        }
    }

    func stop() {
        stopRequested = true
        synthesizer.stopSpeaking(at: .immediate)
        isPlaying = false
        isPaused = false
        sentences = []
        currentSentenceIndex = 0
        progressText = ""
        onChapterFinished = nil
        onStateChanged?()
    }

    private func speakCurrent() {
        guard currentSentenceIndex < sentences.count else {
            let finished = onChapterFinished
            stop()
            finished?()
            return
        }
        progressText = "\(currentSentenceIndex + 1)/\(sentences.count)"
        onStateChanged?()
        let utterance = AVSpeechUtterance(string: sentences[currentSentenceIndex])
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN") ?? AVSpeechSynthesisVoice(language: "zh")
        let baseRate = AVSpeechUtteranceDefaultSpeechRate
        utterance.rate = min(max(baseRate * rateMultiplier, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
        synthesizer.speak(utterance)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self, self.isPlaying, !self.stopRequested else { return }
            self.currentSentenceIndex += 1
            self.speakCurrent()
        }
    }

    private func splitSentences(_ text: String) -> [String] {
        var chunks: [String] = []
        for para in text.components(separatedBy: .newlines) {
            let line = para.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            var current = ""
            for ch in line {
                current.append(ch)
                if "。！？；!?;…".contains(ch) && current.count >= 6 {
                    chunks.append(current)
                    current = ""
                } else if current.count >= 140 {
                    chunks.append(current)
                    current = ""
                }
            }
            if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                chunks.append(current)
            }
        }
        return chunks
    }
}
