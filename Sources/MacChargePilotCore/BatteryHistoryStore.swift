import Foundation

/// Daily battery longevity record persisted locally (zero cloud sync).
public struct DailyHealthRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: String { dayKey }
    public let dayKey: String
    public let timestamp: Date
    public let healthPercent: Double
    public let rawMaxCapacityMAh: Int
    public let designCapacityMAh: Int
    public let cycleCount: Int

    public init(
        dayKey: String,
        timestamp: Date,
        healthPercent: Double,
        rawMaxCapacityMAh: Int,
        designCapacityMAh: Int,
        cycleCount: Int
    ) {
        self.dayKey = dayKey
        self.timestamp = timestamp
        self.healthPercent = healthPercent
        self.rawMaxCapacityMAh = rawMaxCapacityMAh
        self.designCapacityMAh = designCapacityMAh
        self.cycleCount = cycleCount
    }
}

/// High-resolution local telemetry sample for session power and temperature charts.
public struct SessionTelemetryPoint: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let batteryPercent: Int
    public let powerWatts: Double
    public let averageTempC: Double?
    public let isCharging: Bool
    public let externalConnected: Bool

    public init(
        id: UUID = UUID(),
        timestamp: Date,
        batteryPercent: Int,
        powerWatts: Double,
        averageTempC: Double?,
        isCharging: Bool,
        externalConnected: Bool
    ) {
        self.id = id
        self.timestamp = timestamp
        self.batteryPercent = batteryPercent
        self.powerWatts = powerWatts
        self.averageTempC = averageTempC
        self.isCharging = isCharging
        self.externalConnected = externalConnected
    }
}

/// Local-only JSON history container with bounded storage footprint.
public struct BatteryHistorySnapshot: Codable, Equatable, Sendable {
    public static let maxDailyRecords = 730
    public static let maxSessionPoints = 360
    public static let minSessionIntervalSeconds: TimeInterval = 60

    public var dailyHealth: [DailyHealthRecord]
    public var sessionPoints: [SessionTelemetryPoint]

    public init(
        dailyHealth: [DailyHealthRecord] = [],
        sessionPoints: [SessionTelemetryPoint] = []
    ) {
        self.dailyHealth = dailyHealth
        self.sessionPoints = sessionPoints
    }

    public mutating func record(telemetry: BatteryTelemetry, now: Date = Date()) {
        // 1. Upsert daily health snapshot when capacity readings are valid.
        if telemetry.designCapacityMAh > 0 && telemetry.rawMaxCapacityMAh > 0 {
            let key = Self.dayKey(for: now)
            let record = DailyHealthRecord(
                dayKey: key,
                timestamp: now,
                healthPercent: telemetry.rawHealthPercent,
                rawMaxCapacityMAh: telemetry.rawMaxCapacityMAh,
                designCapacityMAh: telemetry.designCapacityMAh,
                cycleCount: telemetry.cycleCount
            )
            if let existingIdx = dailyHealth.firstIndex(where: { $0.dayKey == key }) {
                dailyHealth[existingIdx] = record
            } else {
                dailyHealth.append(record)
                dailyHealth.sort { $0.dayKey < $1.dayKey }
                if dailyHealth.count > Self.maxDailyRecords {
                    dailyHealth.removeFirst(dailyHealth.count - Self.maxDailyRecords)
                }
            }
        }

        // 2. Append session telemetry point with 60s throttle.
        let shouldAppend: Bool
        if let last = sessionPoints.last {
            shouldAppend = now.timeIntervalSince(last.timestamp) >= Self.minSessionIntervalSeconds
        } else {
            shouldAppend = true
        }

        if shouldAppend {
            let point = SessionTelemetryPoint(
                timestamp: now,
                batteryPercent: telemetry.macOSPercent,
                powerWatts: telemetry.batteryPowerWatts,
                averageTempC: telemetry.averageTempC,
                isCharging: telemetry.isCharging,
                externalConnected: telemetry.externalConnected
            )
            sessionPoints.append(point)
            if sessionPoints.count > Self.maxSessionPoints {
                sessionPoints.removeFirst(sessionPoints.count - Self.maxSessionPoints)
            }
        }
    }

    public func exportJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    public static func decode(from data: Data) throws -> BatteryHistorySnapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(BatteryHistorySnapshot.self, from: data)
    }

    public static func dayKey(for date: Date, calendar: Calendar = Calendar(identifier: .gregorian)) -> String {
        let utc = TimeZone(secondsFromGMT: 0) ?? .current
        var cal = calendar
        cal.timeZone = utc
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        let y = comps.year ?? 1970
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", y, m, d)
    }
}
