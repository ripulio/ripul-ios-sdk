#if DEBUG && os(iOS)
import SwiftUI
import UIKit
import WebKit
import os.signpost

/// One surface in two processes: the standalone test app creates no AgentBridge,
/// AgentView, relay, auth or WebView; Ripul presents this same controller while
/// its services stay alive. Neither arm shares a live chat store.
@MainActor
public enum NativeChatScrollRig {
    private static weak var presented: UIViewController?

    public struct Configuration {
        public var renderer = "native"
        public var workload = "quiet"
        public var fixture = "tools"
        public var copies = 12
        public var strokes = 32
        public var gesture = "sweep"
        public var startDelay: Double = 0
        public var inputFile: String?
        public var profileFile: String?
        public var context = "isolated"
        public init() {}

        public init(arguments: [String], context: String) {
            self.init(); self.context = context
            func argument(_ key: String) -> String? {
                arguments.first { $0.hasPrefix("--rig-\(key)=") }.map { String($0.dropFirst(key.count + 7)) }
            }
            renderer = argument("renderer") ?? renderer
            workload = argument("workload") ?? workload
            fixture = argument("fixture") ?? fixture
            copies = min(20, max(1, Int(argument("copies") ?? "") ?? copies))
            gesture = argument("gesture") ?? gesture
            strokes = gesture == "flick"
                ? min(12, max(1, Int(argument("strokes") ?? "") ?? 4))
                : min(80, max(8, Int(argument("strokes") ?? "") ?? strokes))
            if let delay = Double(argument("delay") ?? ""), delay.isFinite { startDelay = min(120, max(0, delay)) }
            inputFile = argument("input")
            profileFile = argument("profile")
        }
    }

    public static func controller(configuration: Configuration) -> UIViewController {
        ScrollRigController(configuration: configuration)
    }

    static func renderPreferences() -> [String: Bool] {
        var values: [String: Bool] = [:]
        for (key, value) in UserDefaults.standard.dictionaryRepresentation()
        where key.hasPrefix("ripul.nativeChat") || key.hasPrefix("ripul.debug.") || key.hasPrefix("ripul.theme.") {
            if let flag = value as? Bool { values[key] = flag }
        }
        for option in NativeChatPerformance.Option.allCases {
            values[NativeChatPerformance.key(option)] = NativeChatPerformance.isEnabled(option)
        }
        values[NativeChatPerformance.allKey] = UserDefaults.standard.object(forKey: NativeChatPerformance.allKey) as? Bool ?? true
        values[DebugProbes.defaultsKey] = DebugProbes.off
        return values
    }

    struct VisibleRow {
        let id: String
        let frame: CGRect
        var wire: [String: Any] {
            ["id": id, "x": frame.minX, "y": frame.minY,
             "width": frame.width, "height": frame.height]
        }
    }

    /// Read the rows actually attached to the viewport, before measurement only.
    /// Absolute offsets include estimates for distant virtualized rows; visible
    /// row identities and viewport-relative frames establish the content in view.
    static func visibleRows(in scroll: UIScrollView) -> [VisibleRow] {
        var rows: [VisibleRow] = []
        func append(_ id: String, _ view: UIView) {
            let frame = view.convert(view.bounds, to: scroll)
            guard frame.intersects(scroll.bounds), frame.width > 0, frame.height > 0 else { return }
            rows.append(VisibleRow(id: id, frame: frame.offsetBy(dx: -scroll.bounds.minX, dy: -scroll.bounds.minY)))
        }
        if let table = scroll as? UITableView {
            for cell in table.visibleCells {
                if let path = table.indexPath(for: cell) { append("uikit:\(path.section):\(path.row)", cell) }
            }
        } else {
            func visit(_ view: UIView) {
                guard !view.isHidden, view.alpha > 0.01 else { return }
                if let row = view as? NativeChatListRowMarkerView { append(row.rowId, row); return }
                for child in view.subviews { visit(child) }
            }
            visit(scroll)
        }
        return rows.sorted { $0.frame.minY == $1.frame.minY ? $0.id < $1.id : $0.frame.minY < $1.frame.minY }
    }

    public static func present(query: [URLQueryItem]) {
        presented?.dismiss(animated: false); presented = nil
        guard let mode = query.first(where: { $0.name == "scrollRig" })?.value, mode != "off",
              let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .flatMap(\.windows).first(where: \.isKeyWindow),
              var top = window.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        let arguments = query.filter { $0.name.hasPrefix("rig-") }.map { "--\($0.name)=\($0.value ?? "")" }
        var config = Configuration(arguments: arguments, context: "full-app")
        config.renderer = mode
        // main-thread-ok: explicit profile export before presenting or measuring the rig.
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("ChatScrollRig")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) // main-thread-ok: explicit diagnostic setup
        if let data = try? JSONSerialization.data(withJSONObject: renderPreferences(), options: [.sortedKeys]) { // main-thread-ok: profile export before measurement
            try? data.write(to: dir.appendingPathComponent("preferences.json"), options: .atomic) // main-thread-ok: explicit diagnostic setup
        }
        let controller = controller(configuration: config)
        controller.modalPresentationStyle = .fullScreen
        top.present(controller, animated: false)
        presented = controller
    }
}

public struct NativeChatScrollRigSurface: UIViewControllerRepresentable {
    private let configuration: NativeChatScrollRig.Configuration
    public init(configuration: NativeChatScrollRig.Configuration) { self.configuration = configuration }
    public func makeUIViewController(context: Context) -> UIViewController {
        NativeChatScrollRig.controller(configuration: configuration)
    }
    public func updateUIViewController(_ controller: UIViewController, context: Context) {}
}

private enum ScrollRigPulse {
    static let log = OSLog(subsystem: "io.ripul.scroll-rig", category: .pointsOfInterest)
    // main-thread-ok: intentional, opt-in positive control; never shipping app work.
    @inline(never) static func burn(milliseconds: Double, lane: String) -> UInt64 {
        let id = OSSignpostID(log: log)
        os_signpost(.begin, log: log, name: "RigExternalWork", signpostID: id, "lane=%{public}@", lane)
        let until = CACurrentMediaTime() + milliseconds / 1_000
        var checksum: UInt64 = 1
        while CACurrentMediaTime() < until {
            for _ in 0..<256 { checksum = checksum &* 6364136223846793005 &+ 1 }
        }
        os_signpost(.end, log: log, name: "RigExternalWork", signpostID: id)
        return checksum
    }
}

@MainActor
private final class ScrollRigController: UIViewController {
    private let config: NativeChatScrollRig.Configuration
    private let store = NativeChatMessageStore()
    private let status = UILabel()
    private let start = UIButton(type: .system)
    private let close = UIButton(type: .system)
    private var content: UIViewController?
    private var input: NativeChatScrollRigInput?
    private var task: Task<Void, Never>?
    private var workloadTask: Task<Void, Never>?
    private var displayLink: CADisplayLink?
    private weak var scroller: UIScrollView?
    private struct Sample {
        let at: Double
        let interval: Double
        let offset: Double
        let modelOffset: Double
        let phase: Int // 0: still, 1: tracking/dragging, 2: UIKit decelerating
    }
    private var samples: [Sample] = []
    private var events: [[String: Any]] = []
    private var gestures: [[String: Any]] = []
    private var measuring = false
    private var started = 0.0
    private var runName = ""
    private var measuredSize = CGSize.zero
    private var measurementInterrupted = false
    private var originalIdleDisabled = false
    private var appeared = false
    private var workCount = 0
    private var replayCount = 0
    private var workChecksum: UInt64 = 0

    init(configuration: NativeChatScrollRig.Configuration) {
        config = configuration
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = .black // theme-exempt: fixed diagnostic surface, same in both hosts
        status.textColor = .white // theme-exempt: fixed diagnostic label
        status.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        status.numberOfLines = 3
        status.accessibilityIdentifier = "ScrollRig.status"
        status.text = "\(config.context) · \(config.renderer) · \(config.workload)\nReady"
        start.setTitle("Run", for: .normal)
        start.accessibilityIdentifier = "ScrollRig.run"
        start.addTarget(self, action: #selector(runTapped), for: .touchUpInside)
        close.setTitle("Close", for: .normal)
        close.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        view.addSubview(status); view.addSubview(start); view.addSubview(close)
        do {
            if let name = config.profileFile {
                guard Bundle.main.bundleIdentifier == "io.ripul.chat-scroll-rig",
                      !name.contains("/"), name.hasSuffix(".json") else { throw RigError.invalidConfiguration }
                let data = try Data(contentsOf: directory.appendingPathComponent(name)) // main-thread-ok: standalone rig preferences before constructing the renderer
                let profile = try JSONSerialization.jsonObject(with: data) as? [String: Bool] // main-thread-ok: standalone rig setup before warm-up
                guard let profile, profile.keys.allSatisfy({ $0.hasPrefix("ripul.") }) else { throw RigError.invalidConfiguration }
                for (key, value) in profile { UserDefaults.standard.set(value, forKey: key) }
                NativeChatPerformance.notifyChanged()
            }
            guard ["native", "uikit"].contains(config.renderer),
                  ["sweep", "flick"].contains(config.gesture),
                  ["quiet", "replay", "main-pulse", "background-pulse"].contains(config.workload),
                  config.renderer == "native" || config.workload != "replay" else {
                throw RigError.invalidConfiguration
            }
            let dataset: NativeChatScrollRigInput
            if let name = config.inputFile {
                guard !name.contains("/"), name.hasSuffix(".json") else { throw RigError.invalidConfiguration }
                dataset = try NativeChatScrollRigInput(data: Data(contentsOf: directory.appendingPathComponent(name))) // main-thread-ok: explicit rig setup, before warm-up or measurement
            } else { dataset = try NativeChatScrollRigInput.fixture(config.fixture, copies: config.copies) }
            input = dataset
            store.applyBackfill(dataset.messages, chatId: dataset.chatId)
            let child: UIViewController
            if config.renderer == "native" {
                child = UIHostingController(rootView: NativeChatView(store: store, bridge: nil,
                    topInset: 8, bottomInset: 8, foldedBottomInset: nil, fold: nil, syncsMainChat: false)
                    .preferredColorScheme(.dark))
            } else { child = ScrollRigTable(rows: dataset.messages) }
            addChild(child); view.addSubview(child.view); child.didMove(toParent: self); content = child
            child.view.accessibilityIdentifier = "ScrollRig.content"
        } catch { status.text = "Rig input rejected: \(error)"; start.isEnabled = false }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let top = view.safeAreaInsets.top
        status.frame = CGRect(x: 12, y: top + 4, width: max(0, view.bounds.width - 140), height: 60)
        start.frame = CGRect(x: view.bounds.width - 124, y: top + 4, width: 52, height: 52)
        close.frame = CGRect(x: view.bounds.width - 68, y: top + 4, width: 60, height: 52)
        let bounds = CGRect(x: 0, y: top + 68, width: view.bounds.width,
                            height: max(0, view.bounds.height - top - 68 - view.safeAreaInsets.bottom))
        if measuring && measuredSize != bounds.size { measurementInterrupted = true }
        content?.view.frame = bounds
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !appeared else { return }
        appeared = true
        originalIdleDisabled = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        if config.startDelay > 0, input != nil {
            task = Task { @MainActor [weak self] in
                guard let self else { return }
                do { try await pause(config.startDelay); try await run() }
                catch { failed(error) }
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        measurementInterrupted = true
        task?.cancel(); workloadTask?.cancel(); displayLink?.invalidate(); displayLink = nil
        UIApplication.shared.isIdleTimerDisabled = originalIdleDisabled
    }

    @objc private func runTapped() {
        guard task == nil, input != nil else { return }
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            do { try await run() } catch { failed(error) }
        }
    }
    @objc private func closeTapped() { dismiss(animated: false) }
    private func failed(_ error: Error) {
        measuring = false; workloadTask?.cancel(); displayLink?.invalidate(); displayLink = nil
        status.text = "Run invalid: \(error)"; task = nil; start.isEnabled = true
        PerfJournal.append("[SCROLLRIG] invalid \(error)")
    }
    private enum RigError: Error { case invalidConfiguration, noScroller, notForeground, unexpectedWebView, noMotion, coastDidNotFinish, startPositionNotRestored }
    private func pause(_ seconds: Double) async throws {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }
    private var directory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] // main-thread-ok: debug input/output path outside measured interval
            .appendingPathComponent("ChatScrollRig", isDirectory: true)
    }

    private func run() async throws {
        guard let input, let content else { throw RigError.invalidConfiguration }
        let fingerprint = input.fingerprint
        start.isEnabled = false; status.text = "Preparing identical history and warm-up…"
        store.applyBackfill(input.messages, chatId: input.chatId)
        try await pause(2)
        var scrolls: [UIScrollView] = []
        var webViews = 0
        func visit(_ view: UIView) {
            if view is WKWebView { webViews += 1 }
            if let scroll = view as? UIScrollView, !(scroll is UITextView) { scrolls.append(scroll) }
            for child in view.subviews { visit(child) }
        }
        visit(content.view)
        guard webViews == 0 else { throw RigError.unexpectedWebView }
        guard let scroll = scrolls.max(by: { $0.bounds.height < $1.bounds.height }),
              scroll.contentSize.height > scroll.bounds.height * 2 else { throw RigError.noScroller }
        scroller = scroll
        restore(input)
        try await pause(2)
        try await sweep(strokes: 8)
        // Warm-up sweeps deliberately interrupt earlier coasts, but their last
        // lift still starts one. A restore while it is moving is overwritten by
        // UIKit's remaining deceleration, giving the hosts different start rows.
        try await waitForRest(scroll)
        try await pause(2)
        restore(input)
        status.text = "\(config.renderer) · \(config.workload)\nMeasuring; leave this screen in front."
        try await pause(2)
        guard view.window?.windowScene?.activationState == .foregroundActive else { throw RigError.notForeground }
        guard !scroll.isDecelerating, !scroll.isTracking, !scroll.isDragging else { throw RigError.startPositionNotRestored }
        let initialViewportRows = NativeChatScrollRig.visibleRows(in: scroll)
        guard !initialViewportRows.isEmpty else { throw RigError.startPositionNotRestored }
        if config.renderer == "native" {
            let rawID = store.rows[store.rows.count / 2].id
            let filtered = NativeChatPresentationFilter.filter(store.rows, presentation: store.presentation, thinkingMode: .open)
            let anchorID = filtered.sourceToEmittedId[rawID] ?? rawID
            guard let anchor = initialViewportRows.first(where: { $0.id == anchorID }),
                  abs(anchor.frame.minY - 100) <= 1 else { throw RigError.startPositionNotRestored }
        }
        samples = []; samples.reserveCapacity(12_000)
        events = []; gestures = []; workCount = 0; replayCount = 0; workChecksum = 0
        measurementInterrupted = false; measuredSize = content.view.bounds.size
        let startThermal = ProcessInfo.processInfo.thermalState.rawValue
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let initialRows = store.rows.count
        let initialOffset = scroll.contentOffset.y
        let initialContentHeight = scroll.contentSize.height
        let settings = NativeChatPerformance.storedSwitchesReport()
        let renderPreferences = NativeChatScrollRig.renderPreferences()
        let dirtyValue = Bundle.main.object(forInfoDictionaryKey: "RipulBuildDirty")
        let sourceDirty = (dirtyValue as? Bool) ?? ["yes", "true", "1"].contains(String(describing: dirtyValue ?? "").lowercased())
        let resolvedSettings = Dictionary(uniqueKeysWithValues: NativeChatPerformance.Option.allCases.map {
            ($0.rawValue, NativeChatPerformance.isEnabled($0))
        })
        runName = "\(Int(Date().timeIntervalSince1970))-\(config.context)-\(config.renderer)-\(config.workload)"
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        PerfJournal.append("[SCROLLRIG] begin \(runName) sha256=\(fingerprint)")
        let wallStart = formatter.string(from: Date())
        started = CACurrentMediaTime(); measuring = true
        os_signpost(.begin, log: ScrollRigPulse.log, name: "RigScroll", "%{public}@", runName)
        let link = CADisplayLink(target: self, selector: #selector(frame(_:))) // perf-ok: bounded, opt-in frame measurement; no UI publication or I/O per frame
        let hz = Float(view.window?.screen.maximumFramesPerSecond ?? 60)
        link.preferredFrameRateRange = CAFrameRateRange(minimum: hz, maximum: hz, preferred: hz)
        link.add(to: .main, forMode: .common); displayLink = link
        workloadTask = Task { @MainActor [weak self] in await self?.applyWorkload() }
        try await sweep(strokes: config.strokes, mode: config.gesture)
        try await pause(2)
        measuring = false; link.invalidate(); displayLink = nil
        let elapsed = CACurrentMediaTime() - started
        let wallEnd = formatter.string(from: Date())
        os_signpost(.end, log: ScrollRigPulse.log, name: "RigScroll")
        workloadTask?.cancel()
        if let workloadTask { await workloadTask.value }
        self.workloadTask = nil
        let motion = zip(samples, samples.dropFirst()).reduce(0.0) { $0 + abs($1.1.offset - $1.0.offset) }
        let gaps = zip(samples, samples.dropFirst()).map { ($1.at - $0.at) * 1_000 }
        let nominalMs = 1_000 / Double(hz)
        let late = gaps.filter { $0 > nominalMs * 1.5 }
        let endThermal = ProcessInfo.processInfo.thermalState.rawValue
        let endLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let completeCoasts = gestures.filter { gesture in
            guard gesture["completed"] as? Bool == true,
                  let lifted = gesture["fingerUp"] as? Double,
                  let settled = gesture["settled"] as? Double else { return false }
            let coast = samples.filter { $0.at >= lifted && $0.at <= settled && $0.phase == 2 }
            let distance = zip(coast, coast.dropFirst()).reduce(0.0) { $0 + abs($1.1.offset - $1.0.offset) }
            return coast.count >= 6 && distance > 100
        }.count
        let valid = !measurementInterrupted && motion > 1_000 && samples.count > 200
            && startThermal == 0 && endThermal == 0 && !lowPower && !endLowPower
            && (!config.workload.contains("pulse") || workCount > 0)
            && (config.workload != "replay" || replayCount > 0)
            && (config.gesture != "flick" || completeCoasts == config.strokes)
        let result: [String: Any] = ["schema": 3, "run": runName, "valid": valid,
            "context": config.context, "renderer": config.renderer, "workload": config.workload,
            "fixtureSHA256": fingerprint, "messages": input.messages.count,
            "initialRows": initialRows, "finalRows": store.rows.count,
            "initialOffset": initialOffset, "initialContentHeight": initialContentHeight,
            "initialViewportRows": initialViewportRows.map(\.wire),
            "width": measuredSize.width, "height": measuredSize.height, "hz": hz,
            "strokes": config.strokes, "speed": 2_000,
            "gesture": config.gesture, "alternate": config.gesture == "flick" ? 1 : 4,
            "pause": config.gesture == "flick" ? 0.15 : 0.18,
            "gestures": gestures, "completeCoasts": completeCoasts,
            "warmupStrokes": 8, "duration": elapsed, "wallStart": wallStart, "wallEnd": wallEnd,
            "startUptime": started, "pid": ProcessInfo.processInfo.processIdentifier,
            "bundle": Bundle.main.bundleIdentifier ?? "?",
            "build": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") ?? "?",
            "revision": Bundle.main.object(forInfoDictionaryKey: "RipulBuildCommit") ?? "?",
            "sourceDirty": sourceDirty,
            "os": ProcessInfo.processInfo.operatingSystemVersionString,
            "xcodeBuild": Bundle.main.object(forInfoDictionaryKey: "DTXcodeBuild") ?? "?",
            "thermalStart": startThermal, "thermalEnd": endThermal, "lowPower": lowPower, "lowPowerEnd": endLowPower,
            "probesOff": DebugProbes.off, "resolvedSettings": resolvedSettings, "storedSettings": settings,
            "renderPreferences": renderPreferences,
            "debugForceLayoutMeasurements": NativeChatPerformance.debugForceLayoutMeasurements,
            "debugFreezeRows": DebugFreeze.rows, "fixtureActiveInApp": NativeChatFixture.isActive,
            "source": config.renderer == "native" ? "NativeChatView with an independent store and no AgentBridge" : "UITableView floor with fixed-height text cells",
            "sampleColumns": ["uptime", "targetInterval", "presentationOffset", "modelOffset", "scrollPhase"],
            "scrollPhases": ["0": "still", "1": "tracking/dragging", "2": "decelerating"],
            "samples": samples.map { [$0.at, $0.interval, $0.offset, $0.modelOffset, Double($0.phase)] },
            "motionPoints": motion, "mainCallbackLateCount": late.count,
            "worstMainCallbackMs": gaps.max() ?? 0, "interrupted": measurementInterrupted,
            "events": events, "workCount": workCount, "replayCount": replayCount,
            "expectedReplayCount": input.events.filter { $0.at < elapsed }.count,
            "workChecksum": String(workChecksum),
            "measurementNote": "Display-link gaps measure main-thread delivery only. Use Frame Lifetimes for presented-frame/GPU verdicts."]
        // main-thread-ok: one explicit result export after the measured interval.
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]).write( // main-thread-ok: explicit rig result after the measured interval
            to: directory.appendingPathComponent("\(runName).json"), options: .atomic)
        PerfJournal.append("[SCROLLRIG] end \(runName) valid=\(valid) frames=\(samples.count) motion=\(Int(motion))")
        status.text = "\(valid ? "Done" : "Invalid") · frames \(samples.count) · main gaps \(late.count) · coasts \(completeCoasts)/\(config.strokes)\nSaved \(runName).json"
        start.isEnabled = true; task = nil
    }

    private func restore(_ input: NativeChatScrollRigInput) {
        if config.renderer == "native", !store.rows.isEmpty {
            store.scrollCommands.send(.restore(NativeChatScrollPosition(chatId: input.chatId,
                webRowId: store.rows[store.rows.count / 2].id, offset: 100, following: false)))
        } else if let scroller {
            scroller.setContentOffset(CGPoint(x: 0, y: (scroller.contentSize.height - scroller.bounds.height) / 2), animated: false)
        }
    }

    private func waitForRest(_ scroll: UIScrollView) async throws {
        let until = CACurrentMediaTime() + 8
        while scroll.isDecelerating || scroll.isDragging || scroll.isTracking {
            try Task.checkCancellation()
            guard CACurrentMediaTime() < until else { throw RigError.coastDidNotFinish }
            guard view.window?.windowScene?.activationState == .foregroundActive else { throw RigError.notForeground }
            try await pause(0.1)
        }
    }

    private func sweep(strokes: Int, mode: String = "sweep") async throws {
        guard let view = content?.view, let window = view.window, let scroller else { throw RigError.noScroller }
        let rect = view.convert(view.bounds, to: window)
        let top = CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.22)
        let bottom = CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.78)
        for index in 0..<strokes {
            try Task.checkCancellation()
            guard window.windowScene?.activationState == .foregroundActive else { throw RigError.notForeground }
            let down = (index / (mode == "flick" ? 1 : 4)) % 2 == 0
            let touchStart = CACurrentMediaTime()
            if measuring { os_signpost(.begin, log: ScrollRigPulse.log, name: "RigFinger", "stroke=%d", index) }
            try await TouchSynthesizer.drag(from: down ? top : bottom, to: down ? bottom : top,
                in: window, duration: (bottom.y - top.y) / 2_000, hold: 0.03)
            let fingerUp = CACurrentMediaTime()
            if measuring { os_signpost(.end, log: ScrollRigPulse.log, name: "RigFinger") }
            if mode == "flick" {
                // Let UIKit receive the injected lift, then leave the entire inertial
                // coast alone. A bounded 10 Hz check only reads scroll state; no next
                // touch, layout, inspection or publication interrupts deceleration.
                if measuring { os_signpost(.begin, log: ScrollRigPulse.log, name: "RigCoast", "stroke=%d", index) }
                defer { if measuring { os_signpost(.end, log: ScrollRigPulse.log, name: "RigCoast") } }
                try await pause(0.05)
                while scroller.isDecelerating || scroller.isDragging || scroller.isTracking {
                    try Task.checkCancellation()
                    guard CACurrentMediaTime() - fingerUp < 8 else { throw RigError.coastDidNotFinish }
                    guard window.windowScene?.activationState == .foregroundActive else { throw RigError.notForeground }
                    try await pause(0.1)
                }
                try await pause(0.15)
            } else { try await pause(0.18) }
            if measuring {
                gestures.append(["index": index, "touchStart": touchStart, "fingerUp": fingerUp,
                                 "settled": CACurrentMediaTime(),
                                 "completed": mode == "flick" && !scroller.isDecelerating && !scroller.isTracking && !scroller.isDragging])
            }
        }
    }

    @objc private func frame(_ link: CADisplayLink) {
        guard measuring, let scroller else { return }
        if samples.count < 12_000 {
            samples.append(Sample(at: CACurrentMediaTime(), interval: link.targetTimestamp - link.timestamp,
                offset: Double(scroller.layer.presentation()?.bounds.origin.y ?? scroller.contentOffset.y),
                modelOffset: Double(scroller.contentOffset.y),
                phase: scroller.isDecelerating ? 2 : (scroller.isTracking || scroller.isDragging ? 1 : 0)))
        } else { measurementInterrupted = true }
    }

    private func applyWorkload() async {
        guard let input else { return }
        do {
            if config.workload == "replay" {
                for (index, event) in input.events.enumerated() {
                    try await pause(max(0, started + event.at - CACurrentMediaTime()))
                    try Task.checkCancellation(); guard measuring else { return }
                    let began = CACurrentMediaTime()
                    os_signpost(.begin, log: ScrollRigPulse.log, name: "RigReplay", "index=%d", index)
                    NativeChatScrollRigInput.apply(event.wire, to: store, chatId: input.chatId)
                    os_signpost(.end, log: ScrollRigPulse.log, name: "RigReplay")
                    replayCount += 1
                    events.append(["kind": "replay", "index": index, "scheduled": event.at,
                                   "start": began, "end": CACurrentMediaTime()])
                }
            } else if config.workload.contains("pulse") {
                for index in 0..<20 {
                    try await pause(max(0, started + 2 + Double(index) * 3 - CACurrentMediaTime()))
                    try Task.checkCancellation(); guard measuring else { return }
                    let began = CACurrentMediaTime()
                    let lane = config.workload
                    let checksum: UInt64
                    if lane == "main-pulse" { checksum = ScrollRigPulse.burn(milliseconds: 80, lane: lane) }
                    else {
                        checksum = await Task.detached(priority: .utility) {
                            ScrollRigPulse.burn(milliseconds: 80, lane: lane)
                        }.value
                    }
                    workCount += 1; workChecksum ^= checksum
                    events.append(["kind": lane, "index": index, "start": began, "end": CACurrentMediaTime()])
                }
            }
        } catch { /* Cancellation is how a completed sweep stops its remaining replay. */ }
    }
}

/// A cell-reusing UIKit floor, not a visual substitute for the rich renderer.
private final class ScrollRigTable: UITableViewController {
    private let rows: [[String: Any]]
    init(rows: [[String: Any]]) { self.rows = rows; super.init(style: .plain) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "row")
        tableView.rowHeight = 96; tableView.estimatedRowHeight = 0
    }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { rows.count }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "row", for: indexPath)
        var content = cell.defaultContentConfiguration()
        content.text = rows[indexPath.row]["content"] as? String ?? "Tool row"
        content.textProperties.numberOfLines = 3
        cell.contentConfiguration = content
        return cell
    }
}
#endif
