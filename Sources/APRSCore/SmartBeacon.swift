/// SmartBeaconing (HamHUD's algorithm): beacon often when fast, rarely when slow or parked, and straight away
/// after a turn ("corner pegging"). Speeds in mph, times in seconds.
public struct SmartBeacon: Equatable, Sendable {
    public var fastSpeed: Double = 60.0
    public var fastRate: Int = 90
    public var slowSpeed: Double = 5.0
    public var slowRate: Int = 1800
    public var minTurnAngle: Double = 28.0
    /// Degrees × mph: the turn needed shrinks as speed rises.
    public var turnSlope: Double = 240.0
    public var minTurnTime: Int = 30

    public init(fastSpeed: Double = 60.0, fastRate: Int = 90, slowSpeed: Double = 5.0, slowRate: Int = 1800,
                minTurnAngle: Double = 28.0, turnSlope: Double = 240.0, minTurnTime: Int = 30) {
        self.fastSpeed = fastSpeed; self.fastRate = fastRate; self.slowSpeed = slowSpeed; self.slowRate = slowRate
        self.minTurnAngle = minTurnAngle; self.turnSlope = turnSlope; self.minTurnTime = minTurnTime
    }

    /// Seconds between beacons at this speed.
    public func rate(_ speedMph: Double) -> Int {
        if speedMph <= slowSpeed { return slowRate }
        if speedMph >= fastSpeed { return fastRate }
        return Int(Double(fastRate) * fastSpeed / speedMph)
    }

    /// Should we beacon now? [lastCourse] is the course sent in the last beacon.
    public func due(secondsSinceLast: Int, speedMph: Double, course: Double?, lastCourse: Double?) -> Bool {
        if secondsSinceLast >= rate(speedMph) { return true }
        if speedMph > slowSpeed, let course, secondsSinceLast >= minTurnTime {
            // The last beacon was sent while stopped: moving off counts as a turn.
            guard let lastCourse else { return true }
            let turned = abs((course - lastCourse + 540).truncatingRemainder(dividingBy: 360) - 180)
            if turned > minTurnAngle + turnSlope / speedMph { return true }
        }
        return false
    }

    public static let CAR = SmartBeacon()
    public static let BIKE = SmartBeacon(fastSpeed: 18.0, fastRate: 120, slowSpeed: 3.0, slowRate: 1200, minTurnAngle: 25.0, turnSlope: 120.0, minTurnTime: 20)
    public static let WALK = SmartBeacon(fastSpeed: 5.0, fastRate: 180, slowSpeed: 1.0, slowRate: 1800, minTurnAngle: 30.0, turnSlope: 40.0, minTurnTime: 30)
    public static func preset(_ name: String) -> SmartBeacon {
        switch name { case "bike": return BIKE; case "walk": return WALK; default: return CAR }
    }
}
