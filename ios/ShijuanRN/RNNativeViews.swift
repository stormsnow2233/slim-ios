import Foundation
import React
import UIKit

final class ComicZoomImage: UIScrollView, UIScrollViewDelegate {
    private let picture = UIImageView()
    private var lastSize = CGSize.zero
    var fillWidth = false
    var zoomEnabled = true {
        didSet {
            maximumZoomScale = zoomEnabled ? 4 : 1
            if !zoomEnabled { setZoomScale(1, animated: false) }
        }
    }
    var image: UIImage? {
        get { picture.image }
        set {
            if picture.image !== newValue {
                picture.image = newValue
                lastSize = .zero
                setZoomScale(1, animated: false)
                setNeedsLayout()
            }
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        maximumZoomScale = 4
        bounces = false
        contentInsetAdjustmentBehavior = .never
        picture.contentMode = .scaleAspectFit
        addSubview(picture)
        let tap = UITapGestureRecognizer(target: self, action: #selector(doubleTap(_:)))
        tap.numberOfTapsRequired = 2
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != lastSize {
            lastSize = bounds.size
            setZoomScale(1, animated: false)
            let height = fillWidth
                ? max(bounds.height, bounds.width * (image?.size.height ?? 1) / max(1, image?.size.width ?? 1))
                : bounds.height
            picture.frame = CGRect(x: 0, y: 0, width: bounds.width, height: height)
            contentSize = picture.bounds.size
            scrollViewDidZoom(self)
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        panGestureRecognizer.isEnabled = zoomScale > 1 || contentSize.height > bounds.height + 1
    }

    @objc private func doubleTap(_ tap: UITapGestureRecognizer) {
        guard zoomEnabled else { return }
        if zoomScale > 1 {
            setZoomScale(1, animated: true)
            return
        }
        let p = tap.location(in: picture)
        let w = bounds.width / 2
        let h = bounds.height / 2
        zoom(to: CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h), animated: true)
    }
}

final class ShijuanZoomImageView: UIView {
    private let zoomImage = ComicZoomImage()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let statusLabel = UILabel()
    private var loadTask: Task<Void, Never>?
    private var lastKey = ""

    @objc var uri: NSString = "" { didSet { scheduleLoad() } }
    @objc var referer: NSString = "" { didSet { scheduleLoad() } }
    @objc var isJM: Bool = false { didSet { scheduleLoad() } }
    @objc var zoomEnabled: Bool = true { didSet { zoomImage.zoomEnabled = zoomEnabled } }
    @objc var fillWidth: Bool = false { didSet { zoomImage.fillWidth = fillWidth; zoomImage.setNeedsLayout() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        zoomImage.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        zoomImage.frame = bounds
        addSubview(zoomImage)

        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        addSubview(spinner)

        statusLabel.font = .preferredFont(forTextStyle: .caption1)
        statusLabel.textColor = .secondaryLabel
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 2
        statusLabel.isHidden = true
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(statusLabel)

        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: centerYAnchor),
            statusLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            statusLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 20),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -20),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }

    deinit { loadTask?.cancel() }

    private func scheduleLoad() {
        let urlStr = (uri as String).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !urlStr.isEmpty else {
            loadTask?.cancel()
            zoomImage.image = nil
            lastKey = ""
            return
        }
        let refStr = (referer as String).trimmingCharacters(in: .whitespacesAndNewlines)
        let key = "\(urlStr)|\(refStr)|\(isJM)"
        guard key != lastKey else { return }
        lastKey = key
        loadTask?.cancel()
        zoomImage.image = nil
        statusLabel.isHidden = true
        spinner.startAnimating()

        loadTask = Task { [weak self] in
            guard let url = URL(string: urlStr) else {
                await MainActor.run {
                    self?.spinner.stopAnimating()
                    self?.statusLabel.text = "无效图片地址"
                    self?.statusLabel.isHidden = false
                }
                return
            }
            if url.isFileURL {
                if let img = UIImage(contentsOfFile: url.path) {
                    let prepared = await img.byPreparingForDisplay() ?? img
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        self?.spinner.stopAnimating()
                        self?.zoomImage.image = prepared
                    }
                    return
                }
            }
            if let disk = CoverDiskCache.loadImage(for: url) {
                let prepared = await disk.byPreparingForDisplay() ?? disk
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self?.spinner.stopAnimating()
                    self?.zoomImage.image = prepared
                }
                return
            }
            let refURL = URL(string: refStr.isEmpty ? NovelText.imageReferer(for: url) : refStr) ?? url
            do {
                let img = try await ComicArtwork.preparedPage(url, referer: refURL, jm: self?.isJM ?? false)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self?.spinner.stopAnimating()
                    self?.zoomImage.image = img
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self?.spinner.stopAnimating()
                    self?.statusLabel.text = error.localizedDescription
                    self?.statusLabel.isHidden = false
                }
            }
        }
    }
}

@objc(ShijuanZoomImageManager)
final class ShijuanZoomImageManager: RCTViewManager {
    override static func requiresMainQueueSetup() -> Bool { true }
    override func view() -> UIView! { ShijuanZoomImageView() }
}

private final class CurlSliceViewController: UIViewController {
    let pageIndex: Int
    private let pageData: [String: Any]
    private let paperColor: UIColor
    private let textColor: UIColor
    private let fontSize: CGFloat
    private let lineSpacing: CGFloat
    private let isComic: Bool
    private let isJM: Bool
    private let referer: String
    private let isBoundary: Bool
    private let boundaryTitle: String
    private let onPreviewImage: ((String) -> Void)?

    private var imageTask: Task<Void, Never>?
    private var zoomView: ComicZoomImage?
    private var imageView: UIImageView?
    private var spinner: UIActivityIndicatorView?
    private var retryButton: UIButton?
    private var errorLabel: UILabel?

    init(
        pageIndex: Int,
        pageData: [String: Any],
        paperColor: UIColor,
        textColor: UIColor,
        fontSize: CGFloat,
        lineSpacing: CGFloat,
        isComic: Bool,
        isJM: Bool,
        referer: String,
        isBoundary: Bool,
        boundaryTitle: String,
        onPreviewImage: ((String) -> Void)?
    ) {
        self.pageIndex = pageIndex
        self.pageData = pageData
        self.paperColor = paperColor
        self.textColor = textColor
        self.fontSize = fontSize
        self.lineSpacing = lineSpacing
        self.isComic = isComic
        self.isJM = isJM
        self.referer = referer
        self.isBoundary = isBoundary
        self.boundaryTitle = boundaryTitle
        self.onPreviewImage = onPreviewImage
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }

    deinit { imageTask?.cancel() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = paperColor

        if isBoundary {
            let label = UILabel()
            label.text = boundaryTitle
            label.font = .preferredFont(forTextStyle: .headline)
            label.textColor = textColor.withAlphaComponent(0.65)
            label.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(label)
            NSLayoutConstraint.activate([
                label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            ])
            return
        }

        let kind = pageData["kind"] as? String ?? "text"
        if kind == "image" {
            let urlStr = pageData["uri"] as? String ?? pageData["url"] as? String ?? ""
            buildImageUI(urlString: urlStr)
        } else {
            let text = pageData["text"] as? String ?? ""
            buildTextUI(text: text)
        }
    }

    private func buildTextUI(text: String) {
        let tv = UITextView(usingTextLayoutManager: false)
        tv.isEditable = false
        tv.isSelectable = false
        tv.isScrollEnabled = false
        tv.backgroundColor = .clear
        tv.textContainerInset = .zero
        tv.textContainer.lineFragmentPadding = 0
        tv.textContainer.maximumNumberOfLines = 0
        tv.textContainer.lineBreakMode = .byWordWrapping
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        tv.attributedText = NSAttributedString(
            string: text,
            attributes: [
                .font: UIFont.systemFont(ofSize: fontSize),
                .paragraphStyle: style,
                .foregroundColor: textColor,
            ]
        )
        tv.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tv)
        NSLayoutConstraint.activate([
            tv.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            tv.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12),
            tv.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 22),
            tv.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -22),
        ])
    }

    private func buildImageUI(urlString: String) {
        if isComic {
            let zoom = ComicZoomImage()
            zoom.fillWidth = true
            zoom.zoomEnabled = true
            zoom.backgroundColor = .clear
            zoom.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(zoom)
            NSLayoutConstraint.activate([
                zoom.topAnchor.constraint(equalTo: view.topAnchor),
                zoom.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                zoom.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                zoom.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            ])
            zoomView = zoom
        } else {
            let iv = UIImageView()
            iv.contentMode = .scaleAspectFit
            iv.layer.cornerRadius = 8
            iv.clipsToBounds = true
            iv.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(iv)
            NSLayoutConstraint.activate([
                iv.topAnchor.constraint(equalTo: view.topAnchor, constant: 16),
                iv.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -56),
                iv.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
                iv.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            ])
            imageView = iv

            let previewBtn = UIButton(type: .system)
            var config = UIButton.Configuration.filled()
            config.title = "查看大图"
            config.image = UIImage(systemName: "arrow.up.left.and.arrow.down.right")
            config.imagePadding = 6
            config.cornerStyle = .capsule
            config.baseBackgroundColor = UIColor.secondarySystemBackground.withAlphaComponent(0.9)
            config.baseForegroundColor = textColor
            previewBtn.configuration = config
            previewBtn.translatesAutoresizingMaskIntoConstraints = false
            previewBtn.addAction(UIAction { [weak self] _ in
                self?.onPreviewImage?(urlString)
            }, for: .touchUpInside)
            view.addSubview(previewBtn)
            NSLayoutConstraint.activate([
                previewBtn.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -18),
                previewBtn.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16),
            ])
        }

        let spin = UIActivityIndicatorView(style: .medium)
        spin.color = textColor
        spin.hidesWhenStopped = true
        spin.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(spin)
        spinner = spin

        let err = UILabel()
        err.font = .preferredFont(forTextStyle: .caption1)
        err.textColor = textColor.withAlphaComponent(0.75)
        err.textAlignment = .center
        err.numberOfLines = 3
        err.isHidden = true
        err.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(err)
        errorLabel = err

        var btnConfig = UIButton.Configuration.bordered()
        btnConfig.title = "点击重试"
        let btn = UIButton(configuration: btnConfig)
        btn.isHidden = true
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.addAction(UIAction { [weak self] _ in
            self?.loadImage(urlString: urlString)
        }, for: .touchUpInside)
        view.addSubview(btn)
        retryButton = btn

        NSLayoutConstraint.activate([
            spin.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spin.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            err.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            err.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -14),
            err.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            err.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
            btn.topAnchor.constraint(equalTo: err.bottomAnchor, constant: 10),
            btn.centerXAnchor.constraint(equalTo: view.centerXAnchor),
        ])

        loadImage(urlString: urlString)
    }

    private func loadImage(urlString: String) {
        imageTask?.cancel()
        errorLabel?.isHidden = true
        retryButton?.isHidden = true
        spinner?.startAnimating()

        imageTask = Task { [weak self] in
            guard let self, let url = URL(string: urlString) else {
                await MainActor.run {
                    self?.spinner?.stopAnimating()
                    self?.errorLabel?.text = "无效图片地址"
                    self?.errorLabel?.isHidden = false
                }
                return
            }
            if !self.isComic {
                if let cached = CoverDiskCache.loadImage(for: url) {
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        self.spinner?.stopAnimating()
                        self.imageView?.image = cached
                    }
                    return
                }
                let fetched = await CoverDiskCache.fetchAndCache(url: url, referer: NovelText.imageReferer(for: url))
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self.spinner?.stopAnimating()
                    if let fetched {
                        self.imageView?.image = fetched
                    } else {
                        self.errorLabel?.text = "插图加载失败"
                        self.errorLabel?.isHidden = false
                        self.retryButton?.isHidden = false
                    }
                }
            } else {
                let ref = URL(string: self.referer.isEmpty ? NovelText.imageReferer(for: url) : self.referer) ?? url
                do {
                    let img = try await ComicArtwork.preparedPage(url, referer: ref, jm: self.isJM)
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        self.spinner?.stopAnimating()
                        self.zoomView?.image = img
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        self.spinner?.stopAnimating()
                        self.errorLabel?.text = error.localizedDescription
                        self.errorLabel?.isHidden = false
                        self.retryButton?.isHidden = false
                    }
                }
            }
        }
    }
}

final class ShijuanCurlPagerView: UIView, UIPageViewControllerDataSource, UIPageViewControllerDelegate, UIGestureRecognizerDelegate {
    private let pageVC: UIPageViewController
    private var isTransitioning = false
    private var lastRenderFingerprint = ""
    private var needsInitialLoad = false
    private var didAttachToParent = false

    @objc var pages: NSArray = [] { didSet { scheduleSync(resetStructure: true) } }
    @objc var currentPage: NSInteger = 0 { didSet { scheduleSync(resetStructure: false) } }
    @objc var paperColorHex: NSString = "#FFFFFF" { didSet { scheduleSync(resetStructure: true) } }
    @objc var textColorHex: NSString = "#000000" { didSet { scheduleSync(resetStructure: true) } }
    @objc var fontSize: CGFloat = 19 { didSet { scheduleSync(resetStructure: true) } }
    @objc var lineSpacing: CGFloat = 10 { didSet { scheduleSync(resetStructure: true) } }
    @objc var isComic: Bool = false { didSet { scheduleSync(resetStructure: true) } }
    @objc var isJM: Bool = false { didSet { scheduleSync(resetStructure: true) } }
    @objc var referer: NSString = "" { didSet { scheduleSync(resetStructure: true) } }
    @objc var hasNextBoundary: Bool = false { didSet { scheduleSync(resetStructure: true) } }
    @objc var nextBoundaryTitle: NSString = "下一章" { didSet { scheduleSync(resetStructure: true) } }

    @objc var onPageChanged: RCTDirectEventBlock?
    @objc var onBoundaryReached: RCTDirectEventBlock?
    @objc var onCenterTap: RCTDirectEventBlock?
    @objc var onPreviewImage: RCTDirectEventBlock?

    private var pageItems: [[String: Any]] {
        pages.compactMap { $0 as? [String: Any] }
    }

    private var totalVirtualPages: Int {
        let count = pageItems.count
        guard count > 0 else { return 0 }
        return hasNextBoundary ? count + 1 : count
    }

    override init(frame: CGRect) {
        pageVC = UIPageViewController(
            transitionStyle: .pageCurl,
            navigationOrientation: .horizontal,
            options: [.spineLocation: NSNumber(value: UIPageViewController.SpineLocation.min.rawValue)]
        )
        super.init(frame: frame)
        pageVC.isDoubleSided = false
        pageVC.dataSource = self
        pageVC.delegate = self

        for recognizer in pageVC.gestureRecognizers where recognizer is UITapGestureRecognizer {
            recognizer.isEnabled = false
        }
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.delegate = self
        tap.cancelsTouchesInView = false
        pageVC.view.addGestureRecognizer(tap)

        pageVC.view.frame = bounds
        pageVC.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(pageVC.view)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil && !didAttachToParent, let parentVC = findParentViewController() {
            parentVC.addChild(pageVC)
            pageVC.didMove(toParent: parentVC)
            didAttachToParent = true
        }
        if window != nil && needsInitialLoad {
            needsInitialLoad = false
            syncState(resetStructure: true)
        }
    }

    private func findParentViewController() -> UIViewController? {
        var responder: UIResponder? = next
        while let current = responder {
            if let vc = current as? UIViewController { return vc }
            responder = current.next
        }
        return nil
    }

    private func uiColor(hex: String, fallback: UIColor) -> UIColor {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard clean.count == 6, let val = UInt64(clean, radix: 16) else { return fallback }
        return UIColor(
            red: CGFloat((val >> 16) & 0xff) / 255.0,
            green: CGFloat((val >> 8) & 0xff) / 255.0,
            blue: CGFloat(val & 0xff) / 255.0,
            alpha: 1
        )
    }

    private func scheduleSync(resetStructure: Bool) {
        guard window != nil else {
            needsInitialLoad = true
            return
        }
        syncState(resetStructure: resetStructure)
    }

    private func syncState(resetStructure: Bool) {
        let paper = uiColor(hex: paperColorHex as String, fallback: isComic ? .black : .systemBackground)
        backgroundColor = paper
        pageVC.view.backgroundColor = paper

        let items = pageItems
        guard !items.isEmpty else { return }

        let fingerprint = "\(items.count)-\(paperColorHex)-\(textColorHex)-\(fontSize)-\(lineSpacing)-\(isComic)-\(hasNextBoundary)-\(items.first?["text"] as? String ?? items.first?["uri"] as? String ?? "")"
        let clamped = min(max(0, currentPage), totalVirtualPages - 1)
        let currentVC = pageVC.viewControllers?.first as? CurlSliceViewController

        if resetStructure || lastRenderFingerprint != fingerprint || currentVC == nil {
            lastRenderFingerprint = fingerprint
            if !isTransitioning {
                let vc = makeSliceVC(index: clamped, items: items)
                pageVC.setViewControllers([vc], direction: .forward, animated: false, completion: nil)
            }
            return
        }

        if let currentVC, currentVC.pageIndex == clamped {
            return
        }

        guard !isTransitioning else { return }
        let oldIndex = currentVC?.pageIndex ?? clamped
        let direction: UIPageViewController.NavigationDirection = clamped >= oldIndex ? .forward : .reverse
        let animate = abs(clamped - oldIndex) == 1
        isTransitioning = animate
        let targetVC = makeSliceVC(index: clamped, items: items)
        pageVC.setViewControllers([targetVC], direction: direction, animated: animate) { [weak self] _ in
            self?.isTransitioning = false
        }
    }

    private func makeSliceVC(index: Int, items: [[String: Any]]) -> CurlSliceViewController {
        let paper = uiColor(hex: paperColorHex as String, fallback: isComic ? .black : .systemBackground)
        let text = uiColor(hex: textColorHex as String, fallback: isComic ? .white : .label)
        let isBoundary = hasNextBoundary && index == items.count
        let data = isBoundary ? [:] : items[index]
        return CurlSliceViewController(
            pageIndex: index,
            pageData: data,
            paperColor: paper,
            textColor: text,
            fontSize: fontSize,
            lineSpacing: lineSpacing,
            isComic: isComic,
            isJM: isJM,
            referer: referer as String,
            isBoundary: isBoundary,
            boundaryTitle: nextBoundaryTitle as String,
            onPreviewImage: { [weak self] url in
                self?.onPreviewImage?(["uri": url])
            }
        )
    }

    func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore viewController: UIViewController) -> UIViewController? {
        guard let vc = viewController as? CurlSliceViewController else { return nil }
        let target = vc.pageIndex - 1
        let items = pageItems
        guard target >= 0, target < totalVirtualPages else { return nil }
        return makeSliceVC(index: target, items: items)
    }

    func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter viewController: UIViewController) -> UIViewController? {
        guard let vc = viewController as? CurlSliceViewController else { return nil }
        let target = vc.pageIndex + 1
        let items = pageItems
        guard target < totalVirtualPages else { return nil }
        return makeSliceVC(index: target, items: items)
    }

    func pageViewController(_ pageViewController: UIPageViewController, willTransitionTo pendingViewControllers: [UIViewController]) {
        isTransitioning = true
    }

    func pageViewController(
        _ pageViewController: UIPageViewController,
        didFinishAnimating finished: Bool,
        previousViewControllers: [UIViewController],
        transitionCompleted completed: Bool
    ) {
        isTransitioning = false
        guard completed, let visible = pageViewController.viewControllers?.first as? CurlSliceViewController else { return }
        let idx = visible.pageIndex
        let items = pageItems
        if hasNextBoundary && idx == items.count {
            onBoundaryReached?(["delta": 1])
        } else if idx >= 0 && idx < items.count {
            currentPage = idx
            onPageChanged?(["page": idx])
        }
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended, bounds.width > 0, !isTransitioning else { return }
        let fraction = gesture.location(in: self).x / bounds.width
        if fraction < 0.30 {
            turn(delta: -1)
        } else if fraction > 0.70 {
            turn(delta: 1)
        } else {
            onCenterTap?([:])
        }
    }

    private func turn(delta: Int) {
        let items = pageItems
        let current = (pageVC.viewControllers?.first as? CurlSliceViewController)?.pageIndex ?? currentPage
        let target = current + delta
        if delta > 0 && hasNextBoundary && target == items.count {
            isTransitioning = true
            let placeholder = makeSliceVC(index: target, items: items)
            pageVC.setViewControllers([placeholder], direction: .forward, animated: true) { [weak self] _ in
                self?.isTransitioning = false
                self?.onBoundaryReached?(["delta": 1])
            }
            return
        }
        if target < 0 || target >= items.count {
            onBoundaryReached?(["delta": delta])
            return
        }
        isTransitioning = true
        let direction: UIPageViewController.NavigationDirection = delta > 0 ? .forward : .reverse
        let nextVC = makeSliceVC(index: target, items: items)
        pageVC.setViewControllers([nextVC], direction: direction, animated: true) { [weak self] _ in
            self?.isTransitioning = false
        }
        currentPage = target
        onPageChanged?(["page": target])
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        (otherGestureRecognizer as? UITapGestureRecognizer)?.numberOfTapsRequired == 2
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var current = touch.view
        while let v = current {
            if v is UIControl { return false }
            current = v.superview
        }
        return true
    }
}

@objc(ShijuanCurlPagerManager)
final class ShijuanCurlPagerManager: RCTViewManager {
    override static func requiresMainQueueSetup() -> Bool { true }
    override func view() -> UIView! { ShijuanCurlPagerView() }
}
