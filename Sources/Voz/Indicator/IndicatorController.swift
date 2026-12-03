import AppKit
import SwiftUI

@MainActor
final class IndicatorController {
    private static let doneHold = Duration.milliseconds(600)
    private static let discardHold = Duration.milliseconds(250)
    private static let failureHold = Duration.milliseconds(700)
    private static let closeDuration = Duration.milliseconds(300)
    private static let dropGrace = Duration.milliseconds(200)
    private static let sampleInterval = 1.0 / 120
    private static let activitySampleInterval = 1.0 / 30
    private static let hoverInterval = 1.0 / 30
    private static let dragCheckInterval = 1.0 / 20

    private let model = IndicatorModel()
    private let panel = IndicatorPanel()
    private var layout: IndicatorLayout?
    private var lifecycle: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var lastPhase = Dictation.Phase.idle
    private var sampler: Timer?
    private var hoverTracker: Timer?
    private var dragWatch: Timer?
    private var isInvitingDrop = false
    private var cancelledWork = false
    private var escapeMonitor: Any?
    private var smoother = LevelSmoother()
    private var lastSampleTime = 0.0
    private var activity: ExtensionActivity?
    var levelSource: () -> Float = { 0 }
    var live: LiveStatus? {
        get { model.live }
        set { model.live = newValue }
    }
    var onCancelWork: () -> Void = {}
    var onOpenActivity: (ExtensionActivity) -> Void = { _ in }
    var onStopActivity: (ExtensionActivity) -> Void = { _ in }

    init() {
        model.onCancel = { [weak self] in self?.cancelWork() }
        model.onOpen = { [weak self] in
            guard let self, let activity = self.activity else { return }
            self.onOpenActivity(activity)
        }
        model.onStop = { [weak self] in
            guard let self, let activity = self.activity else { return }
            self.onStopActivity(activity)
        }
        let reposition: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.repositionIfVisible() }
        }
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main, using: reposition))
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: reposition))
    }

    func showRecording() {
        lifecycle?.cancel()
        clearPreview()
        if !panel.isVisible { present() }
        model.levels.reset()
        setCancelable(false)
        stopHoverTracking()
        startSampling()
        model.recordingStart = .now
        model.recordingEnd = nil
        model.state = .recording
        expandAfterPresenting()
    }

    func showTranscribing() {
        guard panel.isVisible else { return }
        lifecycle?.cancel()
        stopTimer()
        setCancelable(false)
        model.state = .transcribing
        model.isExpanded = true
    }

    func showOutcome(_ state: IndicatorState) {
        guard panel.isVisible else { return }
        lifecycle?.cancel()
        stopTimer()
        setCancelable(false)
        model.state = state
        if state == .failed { model.shakeCount += 1 }
        let hold = holdDuration(for: state)
        lifecycle = Task { [weak self] in
            try? await Task.sleep(for: hold)
            guard !Task.isCancelled, let self else { return }
            self.collapseAndHide()
        }
    }

    /// Keeps the activity in the notch until it ends. Dictations and drops take over and give it back.
    func show(_ activity: ExtensionActivity?) {
        self.activity = activity
        guard !panel.isVisible || model.state == .activity else { return }
        activity == nil ? hide() : restoreActivity()
    }

    private func restoreActivity() {
        guard let activity else { return }
        lifecycle?.cancel()
        clearPreview()
        if !panel.isVisible { present() }
        setCancelable(false)
        model.recordingStart = activity.since
        model.recordingEnd = nil
        model.canStop = activity.stoppable
        model.levels.reset()
        startSampling(every: Self.activitySampleInterval)
        model.state = .activity
        expandAfterPresenting()
        trackHover()
    }

    func inviteDrop(on screen: NSScreen) {
        guard !panel.isVisible || model.state == .activity, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        lifecycle?.cancel()
        clearPreview()
        present(on: screen)
        model.state = .dropTarget
        model.isDropTargeted = false
        isInvitingDrop = true
        lifecycle = Task { [model] in
            try? await Task.sleep(for: .milliseconds(16))
            guard !Task.isCancelled else { return }
            model.isInvitingDrop = true
        }
        watchDrag()
    }

    func showDropTarget(on screen: NSScreen) -> Bool {
        guard !panel.isVisible || model.state == .dropTarget || model.state == .activity else { return false }
        lifecycle?.cancel()
        clearPreview()
        if !panel.isVisible || layout != IndicatorLayout.make(screen: ScreenResolver.metrics(for: screen)) { present(on: screen) }
        model.state = .dropTarget
        isInvitingDrop = false
        model.isDropTargeted = true
        expandAfterPresenting()
        watchDrag()
        return true
    }

    private var isDraggingOverDropTarget: Bool {
        NSEvent.pressedMouseButtons & 1 != 0 && layout?.windowFrame.contains(NSEvent.mouseLocation) == true
    }

    private func watchDrag() {
        dragWatch?.invalidate()
        let timer = Timer(timeInterval: Self.dragCheckInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkDrag() }
        }
        RunLoop.main.add(timer, forMode: .common)
        dragWatch = timer
    }

    private func checkDrag() {
        guard model.state == .dropTarget else { return stopDragWatch() }
        if isInvitingDrop {
            guard NSEvent.pressedMouseButtons & 1 == 0 else { return }
            stopDragWatch()
            isInvitingDrop = false
            return collapseAndHide()
        }
        guard !isDraggingOverDropTarget else { return }
        stopDragWatch()
        endDropTarget()
    }

    private func stopDragWatch() {
        dragWatch?.invalidate()
        dragWatch = nil
    }

    // The grace lets a drop that lands as the button comes up start transcribing without a close in between
    private func endDropTarget() {
        lifecycle?.cancel()
        lifecycle = Task { [weak self] in
            try? await Task.sleep(for: Self.dropGrace)
            guard !Task.isCancelled, let self, self.model.state == .dropTarget else { return }
            if self.isDraggingOverDropTarget { return self.watchDrag() }
            self.model.isDropTargeted = false
            self.collapseAndHide()
        }
    }

    /// Shows work you can cancel with the X or Esc, such as a file transcription or an extension waiting on a model
    func showWorking() {
        lifecycle?.cancel()
        if !panel.isVisible { present() }
        panel.ignoresMouseEvents = true
        model.isDropTargeted = false
        model.recordingStart = .now
        model.recordingEnd = nil
        model.progress = nil
        setCancelable(true)
        cancelledWork = false
        model.state = .transcribing
        model.isExpanded = true
        trackHover()
    }

    func showFileProgress(_ fraction: Double) {
        guard model.state == .transcribing, model.canCancel else { return }
        model.progress = fraction
    }

    func finishWork(succeeded: Bool) {
        guard lastPhase == .idle, model.state == .transcribing, !cancelledWork else { return }
        showOutcome(succeeded ? .done : .failed)
    }

    private func cancelWork() {
        guard model.state == .transcribing, model.canCancel else { return }
        cancelledWork = true
        onCancelWork()
        hide()
    }

    private func setCancelable(_ cancelable: Bool) {
        model.canCancel = cancelable
        if cancelable, escapeMonitor == nil {
            escapeMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.keyCode == 53 else { return }
                MainActor.assumeIsolated { self?.cancelWork() }
            }
        } else if !cancelable, let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
            self.escapeMonitor = nil
        }
    }

    func shake() {
        guard panel.isVisible else { return }
        model.shakeCount += 1
    }

    func attach(to dictation: Dictation) {
        dictation.onPreview = { [weak self] text in self?.showPreview(text) }
        dictation.onOutcome = { [weak self] outcome in
            switch outcome {
            case .done: self?.showOutcome(.done)
            case .discarded: self?.showOutcome(.discarded)
            case .failed: self?.showOutcome(.failed)
            }
        }
        levelSource = { [weak dictation] in dictation?.inputLevel ?? 0 }
        dictation.onBusy = { [weak self] in self?.shake() }
    }

    func sync(phase: Dictation.Phase) {
        guard phase != lastPhase else { return }
        lastPhase = phase
        switch phase {
        case .recording: showRecording()
        case .transcribing: showTranscribing()
        case .idle: if model.state == .recording || model.state == .transcribing { hide() }
        }
    }

    func hide() {
        guard panel.isVisible else { return }
        lifecycle?.cancel()
        collapseAndHide()
    }

    func showPreview(_ text: String) {
        guard panel.isVisible, model.state == .recording || model.state == .transcribing else { return }
        guard !text.isEmpty else { return clearPreview() }
        model.preview = text
    }

    private func clearPreview() {
        model.preview = ""
    }

    private func startSampling(every interval: Double = IndicatorController.sampleInterval) {
        sampler?.invalidate()
        smoother = LevelSmoother()
        lastSampleTime = Date.now.timeIntervalSinceReferenceDate
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sampleLevel() }
        }
        RunLoop.main.add(timer, forMode: .common)
        sampler = timer
    }

    private func sampleLevel() {
        let now = Date.now.timeIntervalSinceReferenceDate
        let source = model.state == .activity ? live?.level.normalized ?? 0 : levelSource()
        let level = smoother.update(target: source, elapsedSeconds: now - lastSampleTime)
        lastSampleTime = now
        model.levels.append(level, at: now)
        // The hover tracker decides clicks while an activity shows
        if model.state != .activity { panel.ignoresMouseEvents = !isMouseOverPreview }
    }

    private var isMouseOverPreview: Bool {
        guard !model.preview.isEmpty else { return false }
        let frame = model.previewFrame
        let onScreen = CGRect(x: panel.frame.minX + frame.minX, y: panel.frame.maxY - frame.maxY, width: frame.width, height: frame.height)
        return onScreen.contains(NSEvent.mouseLocation)
    }

    private func trackHover() {
        hoverTracker?.invalidate()
        let timer = Timer(timeInterval: Self.hoverInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateHover() }
        }
        RunLoop.main.add(timer, forMode: .common)
        hoverTracker = timer
    }

    // The panel lets clicks through except over the indicator, so it never blocks the menu bar
    private func updateHover() {
        let hovering = (model.canCancel || model.state == .activity) && layout?.panelFrame.contains(NSEvent.mouseLocation) == true
        if model.isHovering != hovering { model.isHovering = hovering }
        panel.ignoresMouseEvents = !hovering
    }

    private func stopHoverTracking() {
        hoverTracker?.invalidate()
        hoverTracker = nil
        model.isHovering = false
    }

    private func stopTimer() {
        sampler?.invalidate()
        sampler = nil
        stopHoverTracking()
        panel.ignoresMouseEvents = true
        if model.recordingEnd == nil { model.recordingEnd = .now }
    }

    private func holdDuration(for state: IndicatorState) -> Duration {
        switch state {
        case .done: Self.doneHold
        case .discarded: Self.discardHold
        case .failed: Self.failureHold
        case .recording, .transcribing, .dropTarget, .activity: .zero
        }
    }

    private func expandAfterPresenting() {
        lifecycle = Task { [model] in
            try? await Task.sleep(for: .milliseconds(16))
            guard !Task.isCancelled else { return }
            model.isInvitingDrop = false
            model.isExpanded = true
        }
    }

    private func collapseAndHide() {
        stopTimer()
        setCancelable(false)
        model.isInvitingDrop = false
        model.isExpanded = false
        lifecycle = Task { [weak self] in
            try? await Task.sleep(for: Self.closeDuration)
            guard !Task.isCancelled, let self else { return }
            self.clearPreview()
            self.panel.orderOut(nil)
            self.panel.contentView = nil
            self.restoreActivity()
        }
    }

    private func present(on chosen: NSScreen? = nil) {
        guard let screen = chosen ?? ScreenResolver.targetScreen() else {
            Log.app.error("Indicator has no screen to show on")
            return
        }
        model.isExpanded = false
        install(IndicatorLayout.make(screen: ScreenResolver.metrics(for: screen)))
        panel.orderFrontRegardless()
    }

    private func repositionIfVisible() {
        guard panel.isVisible, let screen = ScreenResolver.targetScreen() else { return }
        let updated = IndicatorLayout.make(screen: ScreenResolver.metrics(for: screen))
        guard updated != layout else { return }
        install(updated)
    }

    private func install(_ layout: IndicatorLayout) {
        self.layout = layout
        panel.appearance = layout.style == .floating ? nil : NSAppearance(named: .darkAqua)
        let hosting = NSHostingView(rootView: IndicatorView(model: model, layout: layout))
        hosting.sizingOptions = []
        panel.contentView = hosting
        panel.setFrame(layout.windowFrame, display: true)
    }
}

final class IndicatorPanel: NSPanel {
    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isFloatingPanel = true
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

enum ScreenResolver {
    @MainActor
    static func targetScreen() -> NSScreen? {
        screenOfFrontmostWindow() ?? screenUnderMouse() ?? NSScreen.main ?? NSScreen.screens.first
    }

    @MainActor
    static func metrics(for screen: NSScreen) -> ScreenMetrics {
        ScreenMetrics(
            frame: screen.frame,
            safeAreaTop: screen.safeAreaInsets.top,
            leftAreaWidth: screen.auxiliaryTopLeftArea?.width,
            rightAreaWidth: screen.auxiliaryTopRightArea?.width,
            visibleMinY: screen.visibleFrame.minY
        )
    }

    @MainActor
    private static func screenOfFrontmostWindow() -> NSScreen? {
        guard
            let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
            let primaryHeight = NSScreen.screens.first?.frame.height,
            let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        for window in windows {
            guard
                window[kCGWindowOwnerPID as String] as? pid_t == pid,
                window[kCGWindowLayer as String] as? Int == 0,
                let boundsDictionary = window[kCGWindowBounds as String] as? NSDictionary,
                let bounds = CGRect(dictionaryRepresentation: boundsDictionary)
            else { continue }
            let cocoaFrame = CGRect(x: bounds.minX, y: primaryHeight - bounds.maxY, width: bounds.width, height: bounds.height)
            let screens = NSScreen.screens
            if let index = ScreenChoice.index(containing: cocoaFrame, in: screens.map(\.frame)) {
                return screens[index]
            }
        }
        return nil
    }

    @MainActor
    private static func screenUnderMouse() -> NSScreen? {
        let location = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(location, $0.frame, false) }
    }
}

@MainActor
enum IndicatorDemo {
    static let launchArgument = "--demo-indicator"

    static func run(on indicator: IndicatorController) async {
        try? await Task.sleep(for: .milliseconds(500))
        let start = Date.now
        indicator.levelSource = {
            let seconds = Date.now.timeIntervalSince(start)
            let envelope = 0.5 + 0.5 * sin(seconds * 2.3)
            let syllables = abs(sin(seconds * 9.5))
            return Float(min(1, envelope * syllables * 1.1))
        }
        indicator.showRecording()
        let words = "This is a live preview of your dictation. Keep speaking and the latest words appear here, without moving your cursor or changing the app you are typing into.".split(separator: " ")
        for count in 1...words.count {
            try? await Task.sleep(for: .milliseconds(140))
            indicator.showPreview(words.prefix(count).joined(separator: " "))
        }
        try? await Task.sleep(for: .seconds(1))
        indicator.showTranscribing()
        try? await Task.sleep(for: .seconds(2))
        indicator.showOutcome(.done)
        try? await Task.sleep(for: .seconds(1.8))
        indicator.showRecording()
        try? await Task.sleep(for: .seconds(1.2))
        indicator.showOutcome(.failed)
        try? await Task.sleep(for: .seconds(1.8))
    }
}
