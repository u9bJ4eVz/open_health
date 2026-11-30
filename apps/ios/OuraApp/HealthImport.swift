import Foundation
import HealthKit
import Combine

/// Read access is requested only by the explicit profile action. No network service.
@MainActor final class HealthImport: ObservableObject {
    static let shared=HealthImport()
    @Published private(set) var enabled=UserDefaults.standard.bool(forKey:"health.import.enabled")
    @Published private(set) var status=""
    private let store=HKHealthStore()
    private var types:Set<HKObjectType> {
        var result:Set<HKObjectType>=[HKObjectType.workoutType()]
        for id:HKQuantityTypeIdentifier in [.activeEnergyBurned,.oxygenSaturation,.respiratoryRate] {
            if let t=HKQuantityType.quantityType(forIdentifier:id) { result.insert(t) }
        }
        return result
    }
    func connect() async {
        guard HKHealthStore.isHealthDataAvailable() else { status="Apple Health is unavailable."; return }
        do {
            try await store.requestAuthorization(toShare:[],read:types)
            enabled=true; UserDefaults.standard.set(true,forKey:"health.import.enabled")
            status="Reading available workouts, active energy and overnight readings."
        } catch { status="Couldn’t request Health access: \(error.localizedDescription)" }
    }
    func disconnect() { try? FileManager.default.removeItem(at:HealthOverlay.cacheURL); enabled=false; UserDefaults.standard.set(false,forKey:"health.import.enabled");status="Import is off." }
    private func predicate(start:Date,end:Date) -> NSPredicate {
        NSCompoundPredicate(andPredicateWithSubpredicates:[
            HKQuery.predicateForSamples(withStart:start,end:end,options:[]),
            NSCompoundPredicate(notPredicateWithSubpredicate:HKQuery.predicateForObjects(from:HKSource.default()))
        ])
    }
    private func samples(_ type:HKSampleType,start:Date,end:Date) async throws -> [HKSample] {
        try await withCheckedThrowingContinuation { continuation in
            let q=HKSampleQuery(sampleType:type,predicate:predicate(start:start,end:end),limit:HKObjectQueryNoLimit,
                sortDescriptors:[NSSortDescriptor(key:HKSampleSortIdentifierStartDate,ascending:true)]) { _,values,error in
                if let error { continuation.resume(throwing:error) }
                else { continuation.resume(returning:values ?? []) }
            }
            store.execute(q)
        }
    }
    private func dailyEnergy(start:Date,end:Date) async throws -> [String:Double] {
        guard let type=HKQuantityType.quantityType(forIdentifier:.activeEnergyBurned) else { return [:] }
        return try await withCheckedThrowingContinuation { continuation in
            let anchor=Calendar.current.startOfDay(for:start)
            let q=HKStatisticsCollectionQuery(quantityType:type,quantitySamplePredicate:predicate(start:start,end:end),
                options:.cumulativeSum,anchorDate:anchor,intervalComponents:DateComponents(day:1))
            q.initialResultsHandler={ _,collection,error in
                if let error { continuation.resume(throwing:error);return }
                var result:[String:Double]=[:]
                collection?.enumerateStatistics(from:start,to:end) { stats,_ in
                    if let value=stats.sumQuantity()?.doubleValue(for:.kilocalorie()) {
                        result[HealthDisplay.dayKey(stats.startDate)]=value
                    }
                }
                continuation.resume(returning:result)
            }
            store.execute(q)
        }
    }
    func augment(_ summary:Summary) async -> Summary {
        guard enabled else { return summary }
        let end=Date(),start=Calendar.current.startOfDay(for:Calendar.current.date(byAdding:.day,value:-90,to:end)!)
        let workoutResult = try? await samples(HKObjectType.workoutType(),start:start,end:end)
            let values = workoutResult ?? []
            let type=HKQuantityType.quantityType(forIdentifier:.activeEnergyBurned)!
            let workouts=values.compactMap { value -> ExternalWorkout? in
                guard let w=value as? HKWorkout else { return nil }
                let kcal=w.statistics(for:type)?.sumQuantity()?.doubleValue(for:.kilocalorie())
                    ?? w.totalEnergyBurned?.doubleValue(for:.kilocalorie())
                let label:String
                switch w.workoutActivityType {
                case .cycling:label="Cycling"
                case .running:label="Running"
                case .walking:label="Walking"
                case .traditionalStrengthTraining,.functionalStrengthTraining:label="Strength training"
                default:label="Workout"
                }
                return ExternalWorkout(id:w.uuid.uuidString,start:w.startDate,end:w.endDate,label:label,source:w.sourceRevision.source.name,kcal:kcal)
            }
            let energyResult = try? await dailyEnergy(start:start,end:end)
            let energy = energyResult ?? [:]
            func quantities(_ id:HKQuantityTypeIdentifier,unit:HKUnit) async throws -> [ExternalReading] {
                guard let t=HKQuantityType.quantityType(forIdentifier:id) else { return [] }
                return try await samples(t,start:start,end:end).compactMap { value in
                    guard let q=value as? HKQuantitySample else { return nil }
                    return ExternalReading(date:q.endDate,value:q.quantity.doubleValue(for:unit))
                }
            }
            let oxygenResult = try? await quantities(.oxygenSaturation,unit:.percent())
            let oxygen = (oxygenResult ?? []).map { ExternalReading(date:$0.date,value:$0.value*100) }
            let breathingResult = try? await quantities(.respiratoryRate,unit:HKUnit.count().unitDivided(by:.minute()))
            let breathing = breathingResult ?? []
            status="Read \(workouts.count) workouts, \(energy.count) energy days, \(oxygen.count) oxygen and \(breathing.count) breathing readings. Empty results can mean no saved samples or denied read access."
            if workoutResult == nil || energyResult == nil || oxygenResult == nil || breathingResult == nil {
                status += " Some queries failed; available results were kept."
            }
            let energySamples = try? await samples(type,start:start,end:end).compactMap { value -> ExternalEnergy? in
                guard let q=value as? HKQuantitySample else { return nil }
                return ExternalEnergy(start:q.startDate,end:q.endDate,kcal:q.quantity.doubleValue(for:.kilocalorie()),source:q.sourceRevision.source.bundleIdentifier)
            }
            guard enabled else { return summary }
            let overlay=HealthOverlay(energy:energy,workouts:workouts,oxygen:oxygen,breathing:breathing,energySamples:energySamples)
                .retainingMissing(from:HealthOverlay.load())
            do { try overlay.save() } catch { status += " Couldn’t save imports locally." }
            return overlay.applying(to:summary)
    }
}
