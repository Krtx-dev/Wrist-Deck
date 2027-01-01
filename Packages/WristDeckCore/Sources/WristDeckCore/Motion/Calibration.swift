import Foundation

public struct Calibration: Codable, Hashable, Sendable {
    public var neutral: Orientation
    /// Residual rotation while the wearer held still, rad/s.
    public var restingNoise: Double
    public var date: Date
    public init(neutral: Orientation, restingNoise: Double, date: Date) { self.neutral = neutral; self.restingNoise = restingNoise; self.date = date }
    /// Dead zone sitting comfortably above the wearer's own tremor.
    public var suggestedDeadZone: Double { (restingNoise * 1.6).clamped(0.01...0.12) }
}

public enum CalibrationError: Error, Equatable, Sendable { case notEnoughSamples, movedTooMuch }

/// Averages a short still period into a neutral orientation.
public struct Calibrator: Sendable {
    public static let requiredDuration: TimeInterval = 1.5
    public static let maximumNoise = 0.6
    private var angles: [Orientation] = [], rates: [Double] = []
    private var first: TimeInterval?, last: TimeInterval = 0
    public init() {}
    public var progress: Double { first.map { ((last - $0) / Self.requiredDuration).clamped(0...1) } ?? 0 }
    public mutating func add(_ s: MotionSample, mount: Mount) {
        guard s.isPlausible else { return }
        if first == nil { first = s.timestamp }
        last = s.timestamp
        angles.append(Orientation(sample: s, mount: mount)); rates.append(s.rotationRate.length)
    }
    public func finish(date: Date = Date()) throws(CalibrationError) -> Calibration {
        guard progress >= 1, angles.count >= 10 else { throw .notEnoughSamples }
        let rms = (rates.map { $0 * $0 }.reduce(0, +) / Double(rates.count)).squareRoot()
        guard rms < Self.maximumNoise else { throw .movedTooMuch }
        func circularMean(_ v: [Double]) -> Double { atan2(v.map(sin).reduce(0, +), v.map(cos).reduce(0, +)) }
        return Calibration(neutral: Orientation(pitch: circularMean(angles.map(\.pitch)), roll: circularMean(angles.map(\.roll)),
                                                yaw: circularMean(angles.map(\.yaw))), restingNoise: rms, date: date)
    }
}
