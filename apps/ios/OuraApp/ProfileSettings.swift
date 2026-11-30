import SwiftUI
import HealthKit

private struct EditableProfile {
    var sex: String
    var age: Double
    var measurements: USProfileMeasurements
    var ringSize: Double

    init(_ profile: Profile?) {
        sex = profile?.sex ?? "M"
        age = profile?.age ?? 30
        measurements = USProfileMeasurements(heightM: profile?.height_m ?? 1.78, weightKg: profile?.weight_kg ?? 75)
        ringSize = profile?.ring_size ?? 10
    }
}

private enum ProfileStore {
    static var url: URL { DB.url.deletingLastPathComponent().appendingPathComponent("profile.json") }

    static func save(_ p: EditableProfile) throws {
        let object: [String: Any] = [
            "sex": p.sex, "age": p.age, "height_m": p.measurements.heightM,
            "weight_kg": p.measurements.weightKg, "ring_size": p.ringSize,
        ]
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: .atomic)
    }
}

private struct HealthProfile {
    var sex: String?
    var age: Double?
    var heightCm: Double?
    var weightKg: Double?
}

private enum HealthProfileImporter {
    static func load(completion: @escaping (Result<HealthProfile, Error>) -> Void) {
        guard HKHealthStore.isHealthDataAvailable() else {
            completion(.failure(NSError(domain: "open_oura", code: 1,
                                        userInfo: [NSLocalizedDescriptionKey: "Apple Health is unavailable on this device."])))
            return
        }
        let store = HKHealthStore()
        let dob = HKObjectType.characteristicType(forIdentifier: .dateOfBirth)!
        let biologicalSex = HKObjectType.characteristicType(forIdentifier: .biologicalSex)!
        let height = HKObjectType.quantityType(forIdentifier: .height)!
        let mass = HKObjectType.quantityType(forIdentifier: .bodyMass)!
        let read: Set<HKObjectType> = [dob, biologicalSex, height, mass]
        store.requestAuthorization(toShare: [], read: read) { granted, error in
            if let error { DispatchQueue.main.async { completion(.failure(error)) }; return }
            guard granted else {
                let e = NSError(domain: "open_oura", code: 2,
                                userInfo: [NSLocalizedDescriptionKey: "Apple Health access was not granted."])
                DispatchQueue.main.async { completion(.failure(e)) }
                return
            }

            var result = HealthProfile()
            if let birth = try? store.dateOfBirthComponents().date {
                result.age = Double(Calendar.current.dateComponents([.year], from: birth, to: Date()).year ?? 0)
            }
            if let value = try? store.biologicalSex().biologicalSex {
                switch value {
                case .female: result.sex = "F"
                case .male: result.sex = "M"
                case .other: result.sex = "O"
                default: break
                }
            }

            let group = DispatchGroup()
            func latest(_ type: HKQuantityType, unit: HKUnit, assign: @escaping (Double) -> Void) {
                group.enter()
                let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
                let query = HKSampleQuery(sampleType: type, predicate: nil, limit: 1,
                                          sortDescriptors: [sort]) { _, samples, _ in
                    if let sample = samples?.first as? HKQuantitySample {
                        assign(sample.quantity.doubleValue(for: unit))
                    }
                    group.leave()
                }
                store.execute(query)
            }
            latest(height, unit: .meterUnit(with: .centi)) { result.heightCm = $0 }
            latest(mass, unit: .gramUnit(with: .kilo)) { result.weightKg = $0 }
            group.notify(queue: .main) { completion(.success(result)) }
        }
    }
}

struct ProfileSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var profile: EditableProfile
    @State private var goals=HealthGoals.load()
    @State private var importing = false
    @State private var message: String?
    @ObservedObject private var health = HealthExport.shared
    @ObservedObject private var imports = HealthImport.shared
    let onSaved: () -> Void

    init(profile: Profile?, onSaved: @escaping () -> Void) {
        _profile = State(initialValue: EditableProfile(profile))
        self.onSaved = onSaved
    }

    private func profileField(_ title: String, unit: String, value: Binding<Double>) -> some View {
        HStack {
            Text(title).foregroundStyle(Obs.ink)
            Spacer(minLength: 16)
            TextField(title, value: value, format: .number.precision(.fractionLength(0...2)))
                .multilineTextAlignment(.trailing).keyboardType(.decimalPad)
                .accessibilityLabel("\(title), \(unit)")
            Text(unit).foregroundStyle(Obs.ink2).frame(minWidth: 32, alignment: .leading)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Biological sex", selection: $profile.sex) {
                        Text("Female").tag("F")
                        Text("Male").tag("M")
                        Text("Other").tag("O")
                    }
                    profileField("Age", unit: "years", value: $profile.age)
                    profileField("Height", unit: "ft", value: $profile.measurements.feet)
                    profileField("Height", unit: "in", value: $profile.measurements.inches)
                    profileField("Weight", unit: "lb", value: $profile.measurements.pounds)
                    profileField("Ring size", unit: "US", value: $profile.ringSize)
                } header: {
                    Text("About you").font(Obs.serif(24,.semibold))
                } footer: {
                    Text("Stored only on this iPhone and used by the cardiovascular and activity calculations.")
                }

                Section {
                    Button {
                        importing = true; message = nil
                        HealthProfileImporter.load { result in
                            importing = false
                            switch result {
                            case .success(let health):
                                if let v = health.sex { profile.sex = v }
                                if let v = health.age, v > 0 { profile.age = v }
                                if let v = health.heightCm {
                                    let converted = USProfileMeasurements(heightM: v / 100, weightKg: profile.measurements.weightKg)
                                    profile.measurements.feet = converted.feet; profile.measurements.inches = converted.inches
                                }
                                if let v = health.weightKg { profile.measurements.pounds = v / 0.45359237 }
                                message = "Imported available values from Apple Health."
                            case .failure(let error): message = error.localizedDescription
                            }
                        }
                    } label: {
                        HStack {
                            Label("Import from Apple Health", systemImage: "heart.text.square")
                            Spacer()
                            if importing { ProgressView() }
                        }
                    }
                    .disabled(importing)
                    if let message { Text(message).font(.footnote).foregroundStyle(Obs.ink2) }
                }

                Section("Daily goals") {
                    profileField("Sleep",unit:"hours",value:$goals.sleepHours)
                    profileField("Steps",unit:"steps",value:$goals.steps)
                    profileField("Active Calories",unit:"kcal",value:$goals.activeCalories)
                    if !goals.isValid { Text("Enter sleep from 1–16 hours, steps from 100–100,000 and active calories from 10–10,000.").font(.footnote).foregroundStyle(Obs.alert) }
                }
                Section("Workouts and missing readings") {
                    Button(imports.enabled ? "Refresh Apple Health connection" : "Connect Apple Health workouts and metrics") {
                        Task { await imports.connect(); onSaved() }
                    }
                    Text("Read Peloton and other saved workouts, active calories, blood oxygen and breathing. This app’s own exports are excluded.")
                        .font(.footnote).foregroundStyle(Obs.ink2)
                    if !imports.status.isEmpty { Text(imports.status).font(.footnote).foregroundStyle(Obs.ink2) }
                    if imports.enabled { Button("Turn off import") { imports.disconnect(); onSaved() } }
                }

                Section {
                    Toggle("Write ring data to Apple Health", isOn: Binding(
                        get: { health.enabled },
                        set: { health.setEnabled($0, summary: SummaryCache.load()) }
                    ))
                    if !health.status.isEmpty {
                        Text(health.status).font(.footnote).foregroundStyle(Obs.ink2)
                    }
                    if health.enabled {
                        Button("Review Apple Health write access") { health.setEnabled(true,summary:SummaryCache.load()) }
                            .disabled(health.requestingAccess)
                        Button("Remove Open Oura samples from Health") {
                            health.removeExportedSamples()
                        }
                        .foregroundStyle(Obs.bad)
                    }
                } header: {
                    Text("Apple Health")
                } footer: {
                    Text("Exports workouts (and removes ones the ring no longer detects), sleep stages, heart rate, HRV, resting HR, steps, active calories, and distance. Data stays on this iPhone.")
                }
            }
            .listRowBackground(Obs.background)
            .scrollContentBackground(.hidden)
            .background(Obs.canvas.ignoresSafeArea())
            .tint(Obs.link)
            .navigationTitle("Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do {
                            guard goals.isValid, profile.measurements.isValid, profile.age.isFinite, (1...120).contains(profile.age),
                                  profile.ringSize.isFinite, (1...20).contains(profile.ringSize) else {
                                message = "Check age, height, weight and ring size before saving."; return
                            }
                            try ProfileStore.save(profile)
                            goals.save()
                            onSaved()
                            dismiss()
                        } catch { message = "Could not save: \(error.localizedDescription)" }
                    }
                }
            }
        }
    }
}
