import Foundation
import CoreMotion
import Combine

struct HeadphoneMotionReading: Sendable {
    var timestamp: TimeInterval
    var attitude: Quaternion
}

enum MotionAuthorization: Equatable, Sendable {
    case notDetermined, restricted, denied, authorized
}

/// Abstraction over `CMHeadphoneMotionManager` so the service can be tested without hardware.
@MainActor
protocol HeadphoneMotionProviding: AnyObject {
    var isDeviceMotionAvailable: Bool { get }
    var authorization: MotionAuthorization { get }
    var onConnectionChange: ((Bool) -> Void)? { get set }
    func startConnectionUpdates()
    func stopConnectionUpdates()
    func startMotion(_ handler: @escaping (HeadphoneMotionReading) -> Void, onError: @escaping (Error) -> Void)
    func stopMotion()
}

/// Real implementation using Core Motion's headphone API (macOS 14+).
@MainActor
final class CoreMotionHeadphoneProvider: NSObject, HeadphoneMotionProviding, CMHeadphoneMotionManagerDelegate {
    private let manager = CMHeadphoneMotionManager()
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.wristdeck.headphone-motion"
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .userInteractive
        return q
    }()
    var onConnectionChange: ((Bool) -> Void)?

    override init() {
        super.init()
        manager.delegate = self
    }

    var isDeviceMotionAvailable: Bool { manager.isDeviceMotionAvailable }

    var authorization: MotionAuthorization {
        switch CMHeadphoneMotionManager.authorizationStatus() {
        case .authorized: return .authorized
        case .denied: return .denied
        case .restricted: return .restricted
        default: return .notDetermined
        }
    }

    func startConnectionUpdates() {
        if !manager.isConnectionStatusActive { manager.startConnectionStatusUpdates() }
    }

    func stopConnectionUpdates() {
        if manager.isConnectionStatusActive { manager.stopConnectionStatusUpdates() }
    }

    func startMotion(_ handler: @escaping (HeadphoneMotionReading) -> Void, onError: @escaping (Error) -> Void) {
        guard !manager.isDeviceMotionActive else { return }
        manager.startDeviceMotionUpdates(to: queue) { motion, error in
            if let error {
                DispatchQueue.main.async { onError(error) }
                return
            }
            guard let motion else { return }
            let q = motion.attitude.quaternion
            let reading = HeadphoneMotionReading(timestamp: motion.timestamp, attitude: Quaternion(x: q.x, y: q.y, z: q.z, w: q.w))
            DispatchQueue.main.async { handler(reading) }
        }
    }

    func stopMotion() {
        if manager.isDeviceMotionActive { manager.stopDeviceMotionUpdates() }
    }

    nonisolated func headphoneMotionManagerDidConnect(_ manager: CMHeadphoneMotionManager) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.onConnectionChange?(true) } }
    }

    nonisolated func headphoneMotionManagerDidDisconnect(_ manager: CMHeadphoneMotionManager) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.onConnectionChange?(false) } }
    }
}

/// AirPods controller: availability, permission, connection, calibration, live orientation and
/// gesture recognition. Recognised gestures are forwarded to the router as `InputEvent`s.
@MainActor
final class AirPodsMotionService: ObservableObject {
    enum Status: Equatable {
        case unsupported
        case permissionDenied
        case waitingForHeadphones
        case connected
        case streaming
    }

    enum CalibrationState: Equatable {
        case uncalibrated
        case calibrating(progress: Double)
        case calibrated(Date)
        case failed(String)
    }

    struct Angles: Equatable { var pitch: Double = 0; var yaw: Double = 0; var roll: Double = 0 }
    struct TracePoint: Equatable { var t: TimeInterval; var pitch: Double; var yaw: Double; var roll: Double }

    @Published private(set) var status: Status = .waitingForHeadphones
    @Published private(set) var authorization: MotionAuthorization = .notDetermined
    @Published private(set) var isConnected = false
    @Published private(set) var isStreaming = false
    @Published private(set) var angles = Angles()
    @Published private(set) var trace: [TracePoint] = []
    @Published private(set) var lastGesture: RecognizedHeadGesture?
    @Published private(set) var lastGestureDate: Date?
    @Published private(set) var lastGestureWasSimulated = false
    @Published private(set) var calibration: CalibrationState = .uncalibrated
    @Published private(set) var lastError: String?
    @Published private(set) var sampleRateHz: Double = 0

    private let provider: HeadphoneMotionProviding
    private var recognizer = HeadGestureRecognizer()
    private var calibrator: HeadCalibrator?
    private var neutral: Quaternion?
    private var lastPublish: TimeInterval = 0
    private var rateWindow: (start: TimeInterval, count: Int) = (0, 0)
    private var liveViewers = 0
    private var gesturesEnabled = false
    private var sessionID = UUID()
    private var sequence: UInt64 = 0
    private let diagnostics: DiagnosticsManager?
    private let defaults: UserDefaults
    var onGesture: ((InputEvent) -> Void)?

    init(provider: HeadphoneMotionProviding, diagnostics: DiagnosticsManager?, defaults: UserDefaults = .standard) {
        self.provider = provider
        self.diagnostics = diagnostics
        self.defaults = defaults
        if let arr = defaults.array(forKey: "airpods.neutral") as? [Double], arr.count == 4 {
            neutral = Quaternion(x: arr[0], y: arr[1], z: arr[2], w: arr[3])
            let date = defaults.object(forKey: "airpods.neutralDate") as? Date ?? Date()
            calibration = .calibrated(date)
        }
        provider.onConnectionChange = { [weak self] connected in self?.handleConnection(connected) }
        authorization = provider.authorization
        if provider.isDeviceMotionAvailable {
            provider.startConnectionUpdates()
        }
        updateStatus()
    }

    var isSupported: Bool { provider.isDeviceMotionAvailable }

    func configure(thresholds: HeadGestureThresholds, enabledGestures: Set<HeadGesture>, gesturesEnabled: Bool) {
        if recognizer.thresholds != thresholds { recognizer.thresholds = thresholds }
        recognizer.enabledGestures = enabledGestures
        if self.gesturesEnabled != gesturesEnabled {
            self.gesturesEnabled = gesturesEnabled
            diagnostics?.log(.airpods, gesturesEnabled ? "AirPods gestures enabled" : "AirPods gestures disabled")
        }
        updateStreaming()
    }

    /// Views showing live motion call this so streaming only runs while needed.
    func addLiveViewer() { liveViewers += 1; updateStreaming() }
    func removeLiveViewer() { liveViewers = max(0, liveViewers - 1); updateStreaming() }

    private var wantsStreaming: Bool { gesturesEnabled || liveViewers > 0 || calibrator != nil }

    private func updateStreaming() {
        guard provider.isDeviceMotionAvailable else { updateStatus(); return }
        if wantsStreaming && !isStreaming {
            isStreaming = true
            recognizer.reset()
            provider.startMotion({ [weak self] r in self?.handle(r) }, onError: { [weak self] e in self?.handleError(e) })
        } else if !wantsStreaming && isStreaming {
            provider.stopMotion()
            isStreaming = false
            sampleRateHz = 0
        }
        updateStatus()
    }

    private func updateStatus() {
        authorization = provider.authorization
        let s: Status
        if !provider.isDeviceMotionAvailable { s = .unsupported }
        else if authorization == .denied || authorization == .restricted { s = .permissionDenied }
        else if !isConnected { s = .waitingForHeadphones }
        else if isStreaming { s = .streaming }
        else { s = .connected }
        if s != status { status = s }
    }

    private func handleConnection(_ connected: Bool) {
        isConnected = connected
        recognizer.reset()
        if !connected { sampleRateHz = 0; angles = Angles() }
        diagnostics?.log(.airpods, connected ? "Headphones connected" : "Headphones disconnected",
                         detail: connected ? "Motion-capable headphones are available." : "Gesture recognition paused until they reconnect.")
        updateStatus()
    }

    private func handleError(_ error: Error) {
        lastError = error.localizedDescription
        authorization = provider.authorization
        diagnostics?.log(.airpods, "Headphone motion error", detail: error.localizedDescription, isError: true)
        provider.stopMotion()
        isStreaming = false
        updateStatus()
    }

    // MARK: Calibration

    func beginCalibration() {
        calibrator = HeadCalibrator()
        calibration = .calibrating(progress: 0)
        updateStreaming()
    }

    func cancelCalibration() {
        calibrator = nil
        calibration = neutral != nil ? .calibrated(Date()) : .uncalibrated
        updateStreaming()
    }

    func clearCalibration() {
        neutral = nil
        defaults.removeObject(forKey: "airpods.neutral")
        calibration = .uncalibrated
        recognizer.reset()
    }

    private func finishCalibration(_ result: Result<Quaternion, HeadCalibrator.Failure>) {
        calibrator = nil
        switch result {
        case .success(let q):
            neutral = q
            defaults.set([q.x, q.y, q.z, q.w], forKey: "airpods.neutral")
            defaults.set(Date(), forKey: "airpods.neutralDate")
            calibration = .calibrated(Date())
            recognizer.reset()
            diagnostics?.log(.airpods, "Neutral head pose calibrated")
        case .failure(.notEnoughSamples):
            calibration = .failed("Not enough motion samples. Make sure your headphones are connected and worn.")
        case .failure(.unstable(let dev)):
            calibration = .failed(String(format: "Hold your head still while calibrating (moved %.0f°).", dev))
        }
        updateStreaming()
    }

    // MARK: Samples

    private func handle(_ reading: HeadphoneMotionReading) {
        if !isConnected { isConnected = true; updateStatus() }
        // Sample-rate measurement.
        if reading.timestamp - rateWindow.start >= 1 {
            if rateWindow.start > 0 { sampleRateHz = Double(rateWindow.count) / (reading.timestamp - rateWindow.start) }
            rateWindow = (reading.timestamp, 0)
        }
        rateWindow.count += 1

        if var cal = calibrator {
            let result = cal.add(reading.attitude, at: reading.timestamp)
            calibrator = cal
            if let result { finishCalibration(result) } else { calibration = .calibrating(progress: cal.progress) }
        }
        if neutral == nil { neutral = reading.attitude } // provisional neutral until the user calibrates
        let rel = reading.attitude.relative(to: neutral!).euler
        let sample = HeadMotionSample(timestamp: reading.timestamp, pitch: rel.pitch.degrees, yaw: rel.yaw.degrees, roll: rel.roll.degrees)
        process(sample, simulated: false)
    }

    /// Feeds a synthetic sample (development simulator). Results are labelled as simulated.
    func injectSynthetic(_ sample: HeadMotionSample) {
        process(sample, simulated: true)
    }

    private func process(_ sample: HeadMotionSample, simulated: Bool) {
        if sample.timestamp - lastPublish >= 1.0 / 20 {
            lastPublish = sample.timestamp
            angles = Angles(pitch: sample.pitch, yaw: sample.yaw, roll: sample.roll)
            trace.append(TracePoint(t: sample.timestamp, pitch: sample.pitch, yaw: sample.yaw, roll: sample.roll))
            if let first = trace.first, sample.timestamp < first.t { trace = [trace[trace.count - 1]] } // time base changed
            while let first = trace.first, sample.timestamp - first.t > 6 || trace.count > 200 { trace.removeFirst() }
        }
        guard let g = recognizer.process(sample) else { return }
        lastGesture = g
        lastGestureDate = Date()
        lastGestureWasSimulated = simulated
        guard gesturesEnabled || simulated else { return }
        sequence += 1
        let event = InputEvent(source: simulated ? .simulator : .airpods, sessionID: sessionID, sequence: sequence,
                               timestamp: Date(), payload: .headGesture(g.gesture, confidence: g.confidence))
        onGesture?(event)
    }
}
