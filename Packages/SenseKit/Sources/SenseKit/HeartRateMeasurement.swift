import Foundation

/// A decoded Bluetooth Heart Rate Measurement (characteristic 0x2A37).
public struct HeartRateMeasurement: Equatable, Sendable {
    public var bpm: Int
    /// nil when the sensor doesn't report skin contact.
    public var sensorContact: Bool?
    public var energyExpended: Int?
    /// RR intervals in seconds.
    public var rrIntervals: [Double]
}

public enum HeartRateMeasurementParser {
    public static func parse(_ bytes: [UInt8]) -> HeartRateMeasurement? {
        guard bytes.count >= 2 else { return nil }
        let flags = bytes[0]
        var i = 1
        func u16() -> Int? {
            guard i + 1 < bytes.count else { return nil }
            defer { i += 2 }
            return Int(bytes[i]) | (Int(bytes[i + 1]) << 8)
        }
        let bpm: Int
        if flags & 0x01 != 0 {
            guard let v = u16() else { return nil }
            bpm = v
        } else {
            bpm = Int(bytes[i])
            i += 1
        }
        let contact: Bool? = flags & 0x04 != 0 ? (flags & 0x02 != 0) : nil
        var energy: Int?
        if flags & 0x08 != 0 { energy = u16() }
        var rr: [Double] = []
        if flags & 0x10 != 0 {
            while let v = u16() { rr.append(Double(v) / 1024.0) }
        }
        return HeartRateMeasurement(bpm: bpm, sensorContact: contact, energyExpended: energy, rrIntervals: rr)
    }
}
