import HealthKit
import SwiftUI

@main
struct SeederApp: App {
    @State private var status = "starting"
    var body: some Scene {
        WindowGroup {
            Text(status).padding().accessibilityIdentifier("status").task {
                do { status = try await seed() } catch { status = "failed: \(error)" }
            }
        }
    }

    private func seed() async throws -> String {
        let store = HKHealthStore()
        let ids: [SeedPlan.Kind: (HKQuantityTypeIdentifier, HKUnit)] = [
            .heartRate: (.heartRate, HKUnit.count().unitDivided(by: .minute())),
            .hrv: (.heartRateVariabilitySDNN, .secondUnit(with: .milli)),
            .restingHR: (.restingHeartRate, HKUnit.count().unitDivided(by: .minute())),
            .respiratoryRate: (.respiratoryRate, HKUnit.count().unitDivided(by: .minute())),
            .spo2: (.oxygenSaturation, .percent()),
            .vo2Max: (.vo2Max, HKUnit(from: "ml/kg*min")),
            .steps: (.stepCount, .count()),
            .energy: (.activeEnergyBurned, .kilocalorie()),
        ]
        var share = Set<HKSampleType>(ids.values.map { HKQuantityType($0.0) })
        share.insert(HKCategoryType(.sleepAnalysis)); share.insert(HKObjectType.workoutType())
        try await store.requestAuthorization(toShare: share, read: [])

        var deleted = 0   // start over: remove what this app wrote before
        for type in share {
            deleted += (try? await store.deleteObjects(of: type, predicate: HKQuery.predicateForObjects(from: Set([HKSource.default()])))) ?? 0
        }
        let nights = Int(ProcessInfo.processInfo.environment["NIGHTS"] ?? "") ?? 25
        let plan = SeedPlan(now: .now, nights: nights)
        var objects: [HKObject] = plan.samples.map { s in
            let (id, unit) = ids[s.kind]!
            return HKQuantitySample(type: HKQuantityType(id), quantity: HKQuantity(unit: unit, doubleValue: s.value), start: s.start, end: s.end)
        }
        objects += plan.sleep.map { s in
            let value: HKCategoryValueSleepAnalysis = switch s.stage {
            case .awake: .awake
            case .rem: .asleepREM
            case .core: .asleepCore
            case .deep: .asleepDeep
            case .asleep: .asleepUnspecified
            }
            return HKCategorySample(type: HKCategoryType(.sleepAnalysis), value: value.rawValue, start: s.start, end: s.end)
        }
        objects += plan.workouts.filter { $0.end < .now }.map { HKWorkout(activityType: .running, start: $0.start, end: $0.end) }
        for i in stride(from: 0, to: objects.count, by: 2000) {
            try await store.save(Array(objects[i..<min(i + 2000, objects.count)]))
        }
        let scores = ScoreEngine.score(plan.expected, profile: UserProfile())
        func line(_ d: DayScores) -> String { "\(d.recovery.map { "\(Int($0.rounded()))" } ?? "-")/\(d.raw.hrv.map { "\(Int($0))" } ?? "-")/\(d.sleepPerformance.map { "\(Int($0.rounded()))" } ?? "-")" }
        return "done \(objects.count) samples, \(deleted) deleted; today and back: " + scores.suffix(6).reversed().map(line).joined(separator: " ")
    }
}
