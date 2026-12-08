import SwiftUI
import UIKit
import AVFoundation

enum PageTurnMode: String, CaseIterable, Identifiable {
    case scroll
    case slide
    case manga
    case curl

    var id: String { rawValue }

    var title: String {
        switch self {
        case .scroll: return "上下滚动"
        case .slide: return "左右翻页"
        case .manga: return "日漫翻书"
        case .curl: return "仿真翻书"
        }
    }

    var isPaged: Bool { self != .scroll }
}

struct EinkConfig {
    let enabled: Bool
    let panel: String // "oled" | "lcd"
    let lcdDark: Bool

    var isDarkPaper: Bool {
        if !enabled { return false }
        return panel == "oled" || lcdDark
    }

    var backgroundColor: Color {
        isDarkPaper ? .black : .white
    }

    var uiBackgroundColor: UIColor {
        isDarkPaper ? .black : .white
    }

    var foregroundColor: Color {
        isDarkPaper ? Color(white: 0.88) : .black
    }

    var uiForegroundColor: UIColor {
        isDarkPaper ? UIColor(white: 0.88, alpha: 1) : .black
    }

    static func current() -> EinkConfig {
        let d = UserDefaults.standard
        return EinkConfig(
            enabled: d.bool(forKey: "eink.enabled"),
            panel: d.string(forKey: "eink.panel") ?? "oled",
            lcdDark: d.bool(forKey: "eink.lcdDark")
        )
    }
}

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

struct StepHapticSlider: View {
    let currentPage: Int
    let totalPages: Int
    var einkEnabled: Bool = false
    let onJump: (Int) -> Void

    @State private var isDragging = false
    @State private var dragValue = 0.0
    @State private var lastVibratedStep = -1
    @State private var generator = UISelectionFeedbackGenerator()

    private var upperBound: Int { max(1, totalPages - 1) }

    var body: some View {
        let shownIndex = isDragging
            ? min(max(0, Int(dragValue.rounded())), max(0, totalPages - 1))
            : min(max(0, currentPage), max(0, totalPages - 1))
        HStack(spacing: 10) {
            Text("\(shownIndex + 1) / \(max(1, totalPages))")
                .font(.caption.monospacedDigit().weight(.medium))
                .foregroundStyle(.secondary)
                .frame(minWidth: 58, alignment: .leading)
            Slider(
                value: Binding(
                    get: {
                        isDragging
                            ? min(max(0, dragValue), Double(upperBound))
                            : Double(min(max(0, currentPage), upperBound))
                    },
                    set: { newVal in
                        isDragging = true
                        dragValue = newVal
                        let step = Int(newVal.rounded())
                        if step != lastVibratedStep {
                            lastVibratedStep = step
                            if !einkEnabled {
                                generator.selectionChanged()
                                generator.prepare()
                            }
                        }
                    }
                ),
                in: 0...Double(upperBound),
                step: 1,
                onEditingChanged: { editing in
                    if editing {
                        isDragging = true
                        dragValue = Double(min(max(0, currentPage), upperBound))
                        lastVibratedStep = currentPage
                        if !einkEnabled { generator.prepare() }
                    } else {
                        let target = min(max(0, Int(dragValue.rounded())), max(0, totalPages - 1))
                        isDragging = false
                        onJump(target)
                    }
                }
            )
        }
    }
}

final class IndexedPageHostingController: UIHostingController<AnyView> {
    let pageIndex: Int

    init(index: Int, rootView: AnyView, backgroundColor: UIColor) {
        self.pageIndex = index
        super.init(rootView: rootView)
        view.backgroundColor = backgroundColor
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) is unsupported")
    }
}

struct CurlPageViewController: UIViewControllerRepresentable {
    let pageCount: Int
    let hasNextBoundary: Bool
    let nextBoundaryTitle: String
    @Binding var currentPage: Int
    let paperUIColor: UIColor
    let textUIColor: UIColor
    let renderKey: String
    let pageBuilder: (Int) -> AnyView
    let onBoundary: (Int) -> Void
    let onCenterTap: () -> Void

    private var totalVirtualPages: Int {
        guard pageCount > 0 else { return 0 }
        return hasNextBoundary ? pageCount + 1 : pageCount
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let options: [UIPageViewController.OptionsKey: Any] = [
            .spineLocation: NSNumber(value: UIPageViewController.SpineLocation.min.rawValue)
        ]
        let pvc = UIPageViewController(
            transitionStyle: .pageCurl,
            navigationOrientation: .horizontal,
            options: options
        )
        pvc.isDoubleSided = false
        pvc.dataSource = context.coordinator
        pvc.delegate = context.coordinator
        pvc.view.backgroundColor = paperUIColor

        for recognizer in pvc.gestureRecognizers where recognizer is UITapGestureRecognizer {
            recognizer.isEnabled = false
        }
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.delegate = context.coordinator
        tap.cancelsTouchesInView = false
        pvc.view.addGestureRecognizer(tap)

        let coordinator = context.coordinator
        coordinator.pageViewController = pvc
        let initial = min(max(0, currentPage), max(0, totalVirtualPages - 1))
        if totalVirtualPages > 0 {
            let vc = coordinator.makePageController(index: initial)
            pvc.setViewControllers([vc], direction: .forward, animated: false, completion: nil)
        }
        coordinator.lastRenderKey = renderKey
        return pvc
    }

    func updateUIViewController(_ uiViewController: UIPageViewController, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        uiViewController.view.backgroundColor = paperUIColor

        guard totalVirtualPages > 0 else { return }
        let clamped = min(max(0, currentPage), totalVirtualPages - 1)
        let currentVC = uiViewController.viewControllers?.first as? IndexedPageHostingController

        if coordinator.lastRenderKey != renderKey {
            coordinator.lastRenderKey = renderKey
            if !coordinator.isTransitioning {
                let replacement = coordinator.makePageController(index: clamped)
                uiViewController.setViewControllers([replacement], direction: .forward, animated: false, completion: nil)
            }
            return
        }

        if let currentVC, currentVC.pageIndex == clamped {
            currentVC.view.backgroundColor = paperUIColor
            currentVC.rootView = coordinator.rootView(for: clamped)
            return
        }

        guard !coordinator.isTransitioning else { return }
        let oldIndex = currentVC?.pageIndex ?? clamped
        let direction: UIPageViewController.NavigationDirection = clamped >= oldIndex ? .forward : .reverse
        let animate = abs(clamped - oldIndex) == 1
        coordinator.isTransitioning = animate
        let targetVC = coordinator.makePageController(index: clamped)
        uiViewController.setViewControllers([targetVC], direction: direction, animated: animate) { _ in
            coordinator.isTransitioning = false
        }
    }

    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate, UIGestureRecognizerDelegate {
        var parent: CurlPageViewController
        weak var pageViewController: UIPageViewController?
        var isTransitioning = false
        var lastRenderKey = ""

        init(_ parent: CurlPageViewController) {
            self.parent = parent
        }

        func rootView(for index: Int) -> AnyView {
            if parent.hasNextBoundary && index == parent.pageCount {
                return AnyView(
                    Text(parent.nextBoundaryTitle)
                        .font(.headline)
                        .foregroundColor(Color(parent.textUIColor).opacity(0.65))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(parent.paperUIColor))
                )
            }
            return AnyView(
                parent.pageBuilder(index)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(parent.paperUIColor))
            )
        }

        func makePageController(index: Int) -> IndexedPageHostingController {
            IndexedPageHostingController(
                index: index,
                rootView: rootView(for: index),
                backgroundColor: parent.paperUIColor
            )
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            viewControllerBefore viewController: UIViewController
        ) -> UIViewController? {
            guard let vc = viewController as? IndexedPageHostingController else { return nil }
            let target = vc.pageIndex - 1
            guard target >= 0, target < parent.totalVirtualPages else { return nil }
            return makePageController(index: target)
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            viewControllerAfter viewController: UIViewController
        ) -> UIViewController? {
            guard let vc = viewController as? IndexedPageHostingController else { return nil }
            let target = vc.pageIndex + 1
            guard target < parent.totalVirtualPages else { return nil }
            return makePageController(index: target)
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            willTransitionTo pendingViewControllers: [UIViewController]
        ) {
            isTransitioning = true
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            didFinishAnimating finished: Bool,
            previousViewControllers: [UIViewController],
            transitionCompleted completed: Bool
        ) {
            isTransitioning = false
            guard completed,
                  let visible = pageViewController.viewControllers?.first as? IndexedPageHostingController else { return }
            let idx = visible.pageIndex
            if parent.hasNextBoundary && idx == parent.pageCount {
                parent.onBoundary(1)
            } else if idx >= 0 && idx < parent.pageCount {
                parent.currentPage = idx
            }
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended,
                  let view = gesture.view,
                  view.bounds.width > 0,
                  !isTransitioning,
                  let pvc = pageViewController else { return }
            let x = gesture.location(in: view).x / view.bounds.width
            if x < 0.30 {
                turn(delta: -1, on: pvc)
            } else if x > 0.70 {
                turn(delta: 1, on: pvc)
            } else {
                parent.onCenterTap()
            }
        }

        private func turn(delta: Int, on pvc: UIPageViewController) {
            let current = (pvc.viewControllers?.first as? IndexedPageHostingController)?.pageIndex ?? parent.currentPage
            let target = current + delta
            if delta > 0 && parent.hasNextBoundary && target == parent.pageCount {
                isTransitioning = true
                let placeholderVC = makePageController(index: target)
                pvc.setViewControllers([placeholderVC], direction: .forward, animated: true) { [weak self] _ in
                    self?.isTransitioning = false
                    self?.parent.onBoundary(1)
                }
                return
            }
            if target < 0 || target >= parent.pageCount {
                parent.onBoundary(delta)
                return
            }
            isTransitioning = true
            let direction: UIPageViewController.NavigationDirection = delta > 0 ? .forward : .reverse
            let nextVC = makePageController(index: target)
            pvc.setViewControllers([nextVC], direction: direction, animated: true) { [weak self] _ in
                self?.isTransitioning = false
            }
            parent.currentPage = target
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            (otherGestureRecognizer as? UITapGestureRecognizer)?.numberOfTapsRequired == 2
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldReceive touch: UITouch
        ) -> Bool {
            var current = touch.view
            while let view = current {
                if view is UIControl { return false }
                current = view.superview
            }
            return true
        }
    }
}

@MainActor
final class NovelSpeechPlayer: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published private(set) var isPlaying = false
    @Published private(set) var isPaused = false
    @Published private(set) var rateMultiplier: Float = 1.0
    @Published private(set) var progressText = ""

    private let synthesizer = AVSpeechSynthesizer()
    private var sentences: [String] = []
    private var currentSentenceIndex = 0
    private var onChapterFinished: (() -> Void)?
    private var stopRequested = false

    override init() {
        super.init()
        synthesizer.delegate = self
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
    }

    private func speakCurrent() {
        guard currentSentenceIndex < sentences.count else {
            let finished = onChapterFinished
            stop()
            finished?()
            return
        }
        progressText = "\(currentSentenceIndex + 1)/\(sentences.count)"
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
