import Foundation

/// What a Series 7 leaves in Apple Health: no wrist temperature, a handful of HRV readings per night,
/// heart rate every five minutes, and a nap now and then.
struct SeedPlan {
    enum Kind: CaseIterable { case heartRate, hrv, restingHR, respiratoryRate, spo2, vo2Max, steps, energy }
    struct Sample { var kind: Kind; var start: Date; var end: Date; var value: Double }

    var samples: [Sample] = []
    var sleep: [SleepSegment] = []
    var workouts: [(start: Date, end: Date)] = []
    /// The same data as the app should read it back, built without HealthKit.
    var expected: [RawDay] = []

    init(now: Date, nights: Int, history: Int = 60, detailed: Int = 14) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        var rng = LCG(state: 42)
        var hrByDay: [Date: [HeartRatePoint]] = [:]

        for i in stride(from: history - 1, through: 0, by: -1) {
            let day = cal.date(byAdding: .day, value: -i, to: today)!
            var raw = RawDay(date: day)
            defer { expected.append(raw) }
            guard i < nights else { continue }
            func t(_ h: Double) -> Date { day.addingTimeInterval((h * 3600).rounded()) }

            // Night
            var clock = -0.6 + rng.noise(0.5)
            let wake = clock + 7.1 + rng.noise(0.6)
            let bed = clock
            var night: [SleepSegment] = []
            let cycle: [(SleepStage, Double)] = [(.core, 0.5), (.deep, 0.45), (.core, 0.4), (.rem, 0.35), (.awake, 0.05)]
            while clock < wake {
                for (stage, hours) in cycle where clock < wake {
                    let next = min(clock + hours, wake)
                    if next - clock > 0.001 { night.append(SleepSegment(stage: stage, start: t(clock), end: t(next))) }
                    clock = next
                }
            }
            sleep += night
            raw.sleep = SleepSession(segments: night)
            let readiness = rng.noise(1)

            var hrvs: [Double] = []
            for h in [0.8, 2.6, 4.4, 6.1] {
                let v = 48 + readiness * 9 + rng.noise(5)
                hrvs.append(v); samples.append(.init(kind: .hrv, start: t(bed + h), end: t(bed + h + 1.0 / 60), value: v))
            }
            raw.hrv = hrvs.reduce(0, +) / Double(hrvs.count)
            var resp: [Double] = []
            for k in 0..<12 { let v = 14.6 + rng.noise(0.5); resp.append(v); samples.append(.init(kind: .respiratoryRate, start: t(bed + 0.3 + Double(k) * 0.5), end: t(bed + 0.3 + Double(k) * 0.5), value: v)) }
            raw.respiratoryRate = resp.reduce(0, +) / Double(resp.count)
            var ox: [Double] = []
            for k in 0..<5 { let v = 0.96 + rng.noise(0.01); ox.append(v); samples.append(.init(kind: .spo2, start: t(bed + 0.5 + Double(k)), end: t(bed + 0.5 + Double(k)), value: v)) }
            raw.spo2 = ox.reduce(0, +) / Double(ox.count)

            let rhr = (58 - readiness * 2 + rng.noise(1)).rounded()
            raw.restingHR = rhr
            samples.append(.init(kind: .restingHR, start: t(0), end: min(t(23.9), now), value: rhr))

            // Awake readings that must not count towards the night
            for h in [10.6, 13.3, 18.2] where t(h) < now { samples.append(.init(kind: .hrv, start: t(h), end: t(h + 1.0 / 60), value: 24 + rng.noise(4))) }

            // Naps: early afternoon yesterday, late afternoon three days ago
            if i == 1 { for (s, a, b) in [(SleepStage.core, 14.2, 14.6), (.deep, 14.6, 14.9), (.core, 14.9, 15.0)] { sleep.append(SleepSegment(stage: s, start: t(a), end: t(b))) } }
            if i == 3 { sleep.append(SleepSegment(stage: .core, start: t(16), end: t(17.2))) }

            if i % 4 == 2 { workouts.append((t(18.5), t(19.25))) }
            var hr: [HeartRatePoint] = []
            for m in stride(from: 0, to: 1440, by: 5) {
                let h = Double(m) / 60
                let at = t(h)
                guard at < now.addingTimeInterval(-120) else { break }
                let training = i % 4 == 2 && h >= 18.5 && h < 19.25
                let bpm = (training ? 150 + rng.noise(8) : h < wake ? rhr - 3 + rng.noise(3) : rhr + 17 + rng.noise(12)).rounded()
                samples.append(.init(kind: .heartRate, start: at, end: at, value: bpm))
                hr.append(HeartRatePoint(date: at, bpm: bpm))
            }
            hrByDay[day] = hr
            if i < detailed { raw.heartRate = hr }
            for h in 8..<22 where t(Double(h) + 0.9) < now {
                samples.append(.init(kind: .steps, start: t(Double(h)), end: t(Double(h) + 0.9), value: 600)); raw.steps += 600
                samples.append(.init(kind: .energy, start: t(Double(h)), end: t(Double(h) + 0.9), value: 35)); raw.activeEnergy += 35
            }
            if i % 7 == 3 { samples.append(.init(kind: .vo2Max, start: t(19), end: t(19), value: 43)) }
            if i < detailed, i % 4 == 2 { raw.workouts = [WorkoutSummary(name: "Running", symbol: "figure.run", start: t(18.5), end: t(19.25), isStrength: false)] }
        }
    }
}

struct LCG {
    var state: UInt64
    mutating func noise(_ scale: Double) -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return (Double(state >> 33) / Double(1 << 31) * 2 - 1) * scale
    }
}
