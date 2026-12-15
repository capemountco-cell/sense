import XCTest
@testable import SenseKit

final class SenseKitTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 2
        return c
    }()

    /// One reading per second following `values`.
    func series(_ values: [Double], start: Date? = nil, step: TimeInterval = 1) -> [HRSample] {
        let s = start ?? t0
        return values.enumerated().map { HRSample(time: s.addingTimeInterval(Double($0.offset) * step), bpm: $0.element) }
    }

    // MARK: Bluetooth parsing

    func testParsesUInt8HeartRate() {
        XCTAssertEqual(HeartRateMeasurementParser.parse([0x00, 72])?.bpm, 72)
    }

    func testParsesUInt16HeartRateWithContactAndRR() throws {
        // flags: uint16 (0x01) + contact supported & detected (0x06) + RR present (0x10)
        let m = try XCTUnwrap(HeartRateMeasurementParser.parse([0x17, 0x2C, 0x01, 0x00, 0x04, 0x00, 0x02]))
        XCTAssertEqual(m.bpm, 300)
        XCTAssertEqual(m.sensorContact, true)
        XCTAssertEqual(m.rrIntervals, [1.0, 0.5])
    }

    func testParsesEnergyAndRejectsShortPackets() throws {
        let m = try XCTUnwrap(HeartRateMeasurementParser.parse([0x08, 60, 0x10, 0x00]))
        XCTAssertEqual(m.energyExpended, 16)
        XCTAssertNil(m.sensorContact)
        XCTAssertNil(HeartRateMeasurementParser.parse([0x01, 0x40]))
        XCTAssertNil(HeartRateMeasurementParser.parse([]))
    }

    // MARK: Alert levels and events

    func testAlertLevels() {
        let t = Thresholds()
        XCTAssertEqual(AlertLevel.of(bpm: 80, baseline: 75, thresholds: t), .none)
        XCTAssertEqual(AlertLevel.of(bpm: 126, baseline: nil, thresholds: t), .high1)
        XCTAssertEqual(AlertLevel.of(bpm: 151, baseline: nil, thresholds: t), .high2)
        XCTAssertEqual(AlertLevel.of(bpm: 100, baseline: 65, thresholds: t), .high1)
        XCTAssertEqual(AlertLevel.of(bpm: 120, baseline: 65, thresholds: t), .high2)
        XCTAssertEqual(AlertLevel.of(bpm: 50, baseline: nil, thresholds: t), .low1)
        XCTAssertEqual(AlertLevel.of(bpm: 40, baseline: nil, thresholds: t), .low2)
    }

    func testDetectsDeltaRiseAgainstRollingBaseline() throws {
        let values = Array(repeating: 70.0, count: 60) + Array(repeating: 105.0, count: 20) + Array(repeating: 72.0, count: 30)
        let events = EventDetector.detect(series(values), thresholds: Thresholds())
        XCTAssertEqual(events.count, 1)
        let e = try XCTUnwrap(events.first)
        XCTAssertEqual(e.level, .high1)
        XCTAssertEqual(e.baseline, 70, accuracy: 0.01)
        XCTAssertEqual(e.peak, 105)
        XCTAssertEqual(e.delta, 35, accuracy: 0.01)
        XCTAssertEqual(e.duration, 19, accuracy: 0.01)
    }

    func testEscalatesToLevelTwoAndIgnoresBlips() {
        var values = Array(repeating: 70.0, count: 30)
        values += [130, 140, 155, 160, 150, 135, 128, 126]
        values += Array(repeating: 70.0, count: 20)
        values += [160] // one-second blip: ignored
        values += Array(repeating: 70.0, count: 5)
        let events = EventDetector.detect(series(values), thresholds: Thresholds())
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.level, .high2)
        XCTAssertEqual(events.first?.peak, 160)
    }

    func testDetectsLowEvents() {
        let values = Array(repeating: 62.0, count: 20) + Array(repeating: 44.0, count: 10) + Array(repeating: 62.0, count: 5)
        let events = EventDetector.detect(series(values), thresholds: Thresholds())
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.level, .low2)
        XCTAssertEqual(events.first?.peak, 44)
    }

    func testNoEventsForSteadyHeartRate() {
        XCTAssertTrue(EventDetector.detect(series(Array(repeating: 75, count: 300)), thresholds: Thresholds()).isEmpty)
        XCTAssertTrue(EventDetector.detect([], thresholds: Thresholds()).isEmpty)
    }

    // MARK: Live stats

    func testLiveStatsMeanDeltaAndAlertCooldown() {
        var live = LiveStats()
        for s in series(Array(repeating: 70, count: 10)) { XCTAssertNil(live.add(s)) }
        XCTAssertEqual(live.mean ?? 0, 70, accuracy: 0.01)
        XCTAssertEqual(live.state, .settled)
        // Rise of 35 above the rolling mean alerts once.
        XCTAssertEqual(live.add(HRSample(time: t0.addingTimeInterval(10), bpm: 105)), .high1)
        XCTAssertGreaterThan(live.delta ?? 0, 25)
        XCTAssertEqual(live.state, .elevated)
        XCTAssertNil(live.add(HRSample(time: t0.addingTimeInterval(11), bpm: 106)))
        // Escalation alerts even inside the cooldown.
        XCTAssertEqual(live.add(HRSample(time: t0.addingTimeInterval(12), bpm: 155)), .high2)
        // Back to normal, then a repeat of level 1 inside the cooldown stays quiet.
        live.add(HRSample(time: t0.addingTimeInterval(13), bpm: 90))
        XCTAssertNil(live.add(HRSample(time: t0.addingTimeInterval(14), bpm: 130)))
    }

    func testRepeatAlertsWhileOutOfRange() {
        var live = LiveStats()
        live.repeatInterval = 120
        XCTAssertEqual(live.add(HRSample(time: t0, bpm: 130)), .high1)
        XCTAssertNil(live.add(HRSample(time: t0.addingTimeInterval(60), bpm: 131)))
        XCTAssertEqual(live.add(HRSample(time: t0.addingTimeInterval(121), bpm: 132)), .high1)
        XCTAssertNil(live.add(HRSample(time: t0.addingTimeInterval(150), bpm: 132)))

        var once = LiveStats()
        once.repeatInterval = nil
        XCTAssertEqual(once.add(HRSample(time: t0, bpm: 130)), .high1)
        XCTAssertNil(once.add(HRSample(time: t0.addingTimeInterval(500), bpm: 131)))
    }

    func testAlertsPause() {
        var s = AppSettings()
        XCTAssertFalse(s.alertsPaused(at: t0))
        s.alertsPausedUntil = t0.addingTimeInterval(3600)
        XCTAssertTrue(s.alertsPaused(at: t0))
        XCTAssertFalse(s.alertsPaused(at: t0.addingTimeInterval(3601)))
        XCTAssertFalse(AlertLevel.high1.advice.isEmpty)
    }

    // MARK: Standing check

    func testOrthostaticRiseMeetsCriterion() throws {
        let lying = series(Array(repeating: 65, count: 120), start: t0)
        let stand = t0.addingTimeInterval(120)
        // Heart rate climbs to ~100 and stays there.
        let standing = series((0..<600).map { 65 + min(Double($0) / 4, 35) }, start: stand)
        let r = try XCTUnwrap(OrthostaticAnalyzer.analyze(samples: lying + standing, standUpAt: stand))
        XCTAssertEqual(r.baseline, 65, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(r.rise, 30)
        XCTAssertTrue(r.meetsCriterion)
        XCTAssertTrue(r.isComplete)
    }

    func testOrthostaticSpikeIsNotSustained() throws {
        let lying = series(Array(repeating: 70, count: 60), start: t0)
        let stand = t0.addingTimeInterval(60)
        var after = Array(repeating: 85.0, count: 300)
        for i in 100..<110 { after[i] = 120 } // 10-second spike
        let r = try XCTUnwrap(OrthostaticAnalyzer.analyze(samples: lying + series(after, start: stand), standUpAt: stand))
        XCTAssertEqual(r.rise, 15, accuracy: 0.01)
        XCTAssertFalse(r.meetsCriterion)
        XCTAssertFalse(r.isComplete)
    }

    func testOrthostaticSustained120CountsEvenWithSmallerRise() throws {
        // Resting 95 (already high), standing holds ~122: rise 27 but sustained ≥120.
        let lying = series(Array(repeating: 95, count: 60), start: t0)
        let stand = t0.addingTimeInterval(60)
        let r = try XCTUnwrap(OrthostaticAnalyzer.analyze(samples: lying + series(Array(repeating: 122, count: 120), start: stand), standUpAt: stand))
        XCTAssertLessThan(r.rise, 30)
        XCTAssertTrue(r.meetsCriterion)
        XCTAssertEqual(r.criterionReason, "Held 120 bpm or more")
    }

    func testOrthostaticNeedsRestingBaseline() {
        let s = series(Array(repeating: 90, count: 60))
        XCTAssertNil(OrthostaticAnalyzer.analyze(samples: s, standUpAt: t0))
    }

    // MARK: Sessions

    func testSessionCodableRoundTripIsCompact() throws {
        let s = SessionRecord(start: t0, end: t0.addingTimeInterval(4), source: .sensor, deviceName: "Polar",
                              samples: series([70, 71.5, 72, 90.25]), symptoms: [Symptom(name: "Dizziness", severity: 2)],
                              notes: "Stood up", standUpAt: t0.addingTimeInterval(2), activities: ["Standing"])
        let data = try JSONEncoder().encode(s)
        let back = try JSONDecoder().decode(SessionRecord.self, from: data)
        XCTAssertEqual(back.id, s.id)
        XCTAssertEqual(back.samples.count, 4)
        XCTAssertEqual(back.samples[3].bpm, 90.3, accuracy: 0.001)
        XCTAssertEqual(back.samples[2].time.timeIntervalSince(t0), 2, accuracy: 0.001)
        XCTAssertEqual(back.symptoms, s.symptoms)
        XCTAssertEqual(back.standUpAt, s.standUpAt)
        XCTAssertEqual(back.activities, ["Standing"])
        XCTAssertEqual(back.duration, 4, accuracy: 0.001)
    }

    func testStatsAndWorstLevel() throws {
        let s = SessionRecord(start: t0, end: t0.addingTimeInterval(60), source: .watch,
                              samples: series(Array(repeating: 70, count: 20) + Array(repeating: 130, count: 10)))
        let st = try XCTUnwrap(s.stats)
        XCTAssertEqual(st.maximum, 130)
        XCTAssertEqual(st.minimum, 70)
        XCTAssertEqual(s.worstLevel(Thresholds()), .high2) // +60 over baseline
    }

    // MARK: Summary

    func testWeekSummary() throws {
        let monday = cal.date(from: DateComponents(year: 2027, month: 1, day: 4, hour: 9))!
        var sessions: [SessionRecord] = []
        for d in 0..<3 {
            let start = monday.addingTimeInterval(Double(d) * 86_400)
            let vals = Array(repeating: 70.0, count: 30) + Array(repeating: 110.0, count: 20) + Array(repeating: 70.0, count: 10)
            sessions.append(SessionRecord(start: start, end: start.addingTimeInterval(60), source: .watch, samples: series(vals, start: start),
                                          symptoms: d == 0 ? [Symptom(name: "Fatigue", severity: 1)] : []))
        }
        // Unfinished, deleted and next-week sessions don't count.
        sessions.append(SessionRecord(start: monday, source: .watch))
        sessions.append(SessionRecord(start: monday, end: monday, source: .watch, deleted: true))
        sessions.append(SessionRecord(start: monday.addingTimeInterval(8 * 86_400), end: monday.addingTimeInterval(8 * 86_400 + 60), source: .watch))
        let ex = [
            ExerciseRecord(date: monday, pattern: "calm", duration: 60, cycles: 4, shift: 3),
            ExerciseRecord(date: monday, pattern: "calm", duration: 60, cycles: 4, shift: 0),
            ExerciseRecord(date: monday, pattern: "calm", duration: 60, cycles: 4, shift: nil),
        ]
        let w = WeekSummary.make(sessions: sessions, exercises: ex, containing: monday.addingTimeInterval(3600), calendar: cal, thresholds: Thresholds())
        XCTAssertEqual(w.completedSessions, 3)
        XCTAssertEqual(w.exercises, 3)
        XCTAssertEqual(try XCTUnwrap(w.shiftNoticedFraction), 0.5, accuracy: 0.001)
        XCTAssertEqual(w.activations, 3)
        XCTAssertEqual(try XCTUnwrap(w.averageActivation), 19, accuracy: 0.01)
        XCTAssertEqual(w.days.count, 7)
        XCTAssertEqual(w.days[0].sessions, 1)
        XCTAssertEqual(w.days[0].symptoms, 1)
        XCTAssertEqual(w.days[0].maxHR, 110)
        XCTAssertEqual(w.days[3].sessions, 0)
    }

    func testStreak() {
        let today = cal.date(from: DateComponents(year: 2027, month: 1, day: 6, hour: 12))!
        let d = { (n: Int) in today.addingTimeInterval(Double(-n) * 86_400) }
        XCTAssertEqual(Streak.current(sessionDates: [d(0), d(1), d(2), d(4)], today: today, calendar: cal), 3)
        XCTAssertEqual(Streak.current(sessionDates: [d(1), d(2)], today: today, calendar: cal), 2)
        XCTAssertEqual(Streak.current(sessionDates: [d(2)], today: today, calendar: cal), 0)
        // Jan 6 2027 is a Wednesday; Monday-first week.
        XCTAssertEqual(Streak.week(sessionDates: [d(0), d(2)], containing: today, calendar: cal), [true, false, true, false, false, false, false])
    }

    // MARK: Reminders

    func testNextReminder() throws {
        let morning = cal.date(from: DateComponents(year: 2027, month: 1, day: 6, hour: 10, minute: 30))!
        let next = try XCTUnwrap(ReminderTime.next(of: ReminderTime.defaults, after: morning, calendar: cal))
        XCTAssertEqual(cal.component(.hour, from: next), 12)
        let late = cal.date(from: DateComponents(year: 2027, month: 1, day: 6, hour: 22))!
        let tomorrow = try XCTUnwrap(ReminderTime.next(of: ReminderTime.defaults, after: late, calendar: cal))
        XCTAssertEqual(cal.component(.day, from: tomorrow), 7)
        XCTAssertEqual(cal.component(.hour, from: tomorrow), 9)
        XCTAssertNil(ReminderTime.next(of: [], after: late, calendar: cal))
        XCTAssertEqual(ReminderTime.adding(ReminderTime(hour: 9, minute: 0), to: ReminderTime.defaults).count, 4)
        XCTAssertEqual(ReminderTime.adding(ReminderTime(hour: 7, minute: 15), to: ReminderTime.defaults).first, ReminderTime(hour: 7, minute: 15))
    }

    // MARK: Settings, formatting, export

    func testSettingsDecodeWithMissingKeys() throws {
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"name":"Jess","thresholds":{"highAbsolute1":110}}"#.utf8))
        XCTAssertEqual(s.name, "Jess")
        XCTAssertEqual(s.thresholds.highAbsolute1, 110)
        XCTAssertEqual(s.thresholds.highAbsolute2, 150)
        XCTAssertEqual(s.reminders, ReminderTime.defaults)
        XCTAssertFalse(s.onboarded)
    }

    func testHealthSamplesAreOrderedDedupedAndOnlyNewer() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        let incoming = [
            HRSample(time: t0.addingTimeInterval(20), bpm: 90),
            HRSample(time: t0.addingTimeInterval(5), bpm: 80),   // older than the last one kept
            HRSample(time: t0.addingTimeInterval(15), bpm: 85),
            HRSample(time: t0.addingTimeInterval(20), bpm: 90),  // repeat
            HRSample(time: t0.addingTimeInterval(25), bpm: 0),   // not a real reading
        ]
        let out = HRSample.newer(incoming, than: t0.addingTimeInterval(10))
        XCTAssertEqual(out.map(\.bpm), [85, 90])
        XCTAssertEqual(HRSample.newer(incoming, than: nil).count, 3)
    }

    func testHealthSourceDecodesAndIsDefault() throws {
        XCTAssertEqual(AppSettings().preferredSource, .health)
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"preferredSource":"health"}"#.utf8))
        XCTAssertEqual(s.preferredSource, .health)
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"preferredSource":"watch"}"#.utf8))
        XCTAssertEqual(old.preferredSource, .watch)
        XCTAssertTrue(SessionSource.health.recordsOnPhone)
        XCTAssertFalse(SessionSource.watch.recordsOnPhone)
    }

    func testThresholdSanitizing() {
        var t = Thresholds()
        t.highAbsolute2 = 100
        t.lowAbsolute2 = 70
        let s = t.sanitized()
        XCTAssertGreaterThan(s.highAbsolute2, s.highAbsolute1)
        XCTAssertLessThan(s.lowAbsolute2, s.lowAbsolute1)
    }

    func testFormatting() {
        XCTAssertEqual(Format.duration(35), "35s")
        XCTAssertEqual(Format.duration(800), "13m 20s")
        XCTAssertEqual(Format.duration(600), "10m")
        XCTAssertEqual(Format.duration(3810), "1h 03m")
        XCTAssertEqual(Format.clock(3810), "1:03:30")
        XCTAssertEqual(Format.clock(65), "1:05")
        XCTAssertEqual(Format.signed(3.46), "+3.5")
        XCTAssertEqual(Format.signed(-2), "-2.0")
        XCTAssertEqual(Format.bpm(nil), "--")
        XCTAssertEqual(Format.percent(0.9), "90%")
    }

    func testCSV() {
        let s = SessionRecord(start: t0, end: t0.addingTimeInterval(2), source: .sensor, samples: series([70, 72, 74]),
                              notes: "Felt \"off\", then ok")
        let csv = CSVExporter.sessions([s], thresholds: Thresholds())
        XCTAssertTrue(csv.contains("\"Felt \"\"off\"\", then ok\""))
        XCTAssertTrue(csv.hasPrefix("session_id,"))
        XCTAssertEqual(CSVExporter.samples(s).split(separator: "\n").count, 4)
    }

    // MARK: Charts and breathing

    func testChartRunsOverlapAndDownsample() {
        let runs = ChartData.runs(series([70, 80, 130, 135, 90]), thresholds: Thresholds())
        XCTAssertEqual(runs.map(\.level), [.none, .high1, .none])
        XCTAssertEqual(runs[1].points.count, 3) // includes the joining point
        let big = series((0..<5000).map { 70 + Double($0 % 7) })
        let small = ChartData.downsample(big, maxPoints: 400)
        XCTAssertLessThanOrEqual(small.count, 401)
        XCTAssertEqual(ChartData.downsample(series([1, 2, 3]), maxPoints: 400).count, 3)
    }

    func testBreathPhases() {
        let p = BreathPattern.calm
        XCTAssertEqual(p.cycleLength, 14)
        XCTAssertEqual(p.phase(at: 1).phase, .inhale)
        XCTAssertEqual(p.phase(at: 5).phase, .hold)
        XCTAssertEqual(p.phase(at: 9).phase, .exhale)
        XCTAssertEqual(p.phase(at: 15).phase, .inhale)
        XCTAssertEqual(BreathPattern.box.phase(at: 13).phase, .rest)
    }

    func testWidgetSnapshot() {
        var settings = AppSettings()
        settings.name = "Jess"
        let now = cal.date(from: DateComponents(year: 2027, month: 1, day: 6, hour: 10))!
        let s = SessionRecord(start: now.addingTimeInterval(-600), end: now.addingTimeInterval(-300), source: .watch,
                              samples: series([70, 80, 90], start: now.addingTimeInterval(-600)))
        let snap = WidgetSnapshot.make(sessions: [s], settings: settings, liveBPM: nil, isLive: false, now: now, calendar: cal)
        XCTAssertEqual(snap.sessionsToday, 1)
        XCTAssertEqual(snap.lastSessionPeak, 90)
        XCTAssertEqual(snap.lastBPM, 90)
        XCTAssertEqual(snap.streak, 1)
        XCTAssertNotNil(snap.nextReminder)
    }
}
