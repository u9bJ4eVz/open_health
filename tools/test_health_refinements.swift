import Foundation
@main struct RefinementChecks {
 static func main() {
  precondition(HealthDisplay.fahrenheit(0) == 32)
  precondition(abs(HealthDisplay.fahrenheit(35.4)! - 95.72) < 0.00001)
  precondition(HealthDisplay.fahrenheit(nil) == nil)
  precondition(HealthDisplay.fahrenheit(.nan) == nil)
  precondition(HealthDisplay.fahrenheitDelta(1) == 1.8)
  precondition(abs(HealthDisplay.miles(1609.344)! - 1) < 0.00001)
  precondition(HealthDisplay.sleepDuration(535) == "8 h 55 min")
  precondition(HealthDisplay.sleepDuration(nil) == "—")
  precondition(HealthDisplay.value(15237) == "15,237")
  let p = USProfileMeasurements(heightM: 1.778, weightKg: 81.6466266)
  precondition(p.feet == 5 && abs(p.inches - 10) < 0.0001)
  precondition(abs(p.heightM - 1.778) < 0.000001 && abs(p.weightKg - 81.6466266) < 0.000001)
  var night = NightRow(); night.in_bed_h = 8; night.start_unix = 0; night.end_unix = 28800
  precondition(night.asleepMinutes == nil, "Missing stages cannot become time in bed")
  night.stages_full = Array(repeating: 2, count: 840) + Array(repeating: 4, count: 120)
  night.staging_source = "ring"; night.staging_complete = true
  precondition(night.asleepMinutes == 420)
  night.stages_full = Array(repeating: 4, count: 960)
  precondition(night.asleepMinutes == 0, "Recorded wake throughout the window is measured zero sleep")
  night.stages_full![0] = 0; night.staging_complete = false
  precondition(night.asleepMinutes == nil, "Incomplete staging cannot yield total sleep")
  night.stages_full = nil; night.staging_complete = nil
  night.series_t = NightTimedSeries(hr: (0..<96).map { [Double($0)*300, 55 + sin(Double($0))*5] }, motion: (0..<960).map { [Double($0)*30, $0 < 20 ? 10 : 0] })
  var s = Summary(nights: [night]); s.applySignalSleepEstimates()
  precondition(s.nights[0].staging_source == "signals")
  precondition(s.nights[0].asleepMinutes != nil)
  precondition(s.nights[0].asleepMinutes! < 480, "Wake motion must not count as sleep")
  var noMotion = night; noMotion.series_t?.motion = []
  var noMotionSummary = Summary(nights: [noMotion]); noMotionSummary.applySignalSleepEstimates()
  precondition(!noMotionSummary.nights[0].hasHypnogram, "Missing motion cannot be assumed to be quiet sleep")
  var sparse = night; sparse.series_t = NightTimedSeries(hr: (0..<12).map { [Double($0)*30, 55] })
  var sparseSummary = Summary(nights: [sparse]); sparseSummary.applySignalSleepEstimates()
  precondition(!sparseSummary.nights[0].hasHypnogram, "A few minutes cannot invent a whole night")
  var authoritative = night; authoritative.stages_full = [1,2,3,4]; authoritative.staging_source = "ring"
  var preserved = Summary(nights: [authoritative]); preserved.applySignalSleepEstimates()
  precondition(preserved.nights[0].stages_full == [1,2,3,4] && preserved.nights[0].staging_source == "ring")
  var gap = night; gap.series_t = NightTimedSeries(hr: [[0,55],[300,56],[600,55],[900,56],[1200,55],[1500,56],[27000,55],[27300,56],[27600,55],[27900,56],[28200,55],[28500,56]])
  var gapSummary = Summary(nights: [gap]); gapSummary.applySignalSleepEstimates()
  precondition(!gapSummary.nights[0].hasHypnogram, "Long missing intervals cannot be interpolated into staging")
  precondition(Summary().activityAmounts(for: "2026-10-28") == nil, "No saved activity cannot become zero minutes and 1 MET")
  var rest = Summary(); rest.activity_minutes["2026-10-28"] = ActivityMinutes(active_min: 0, light_min: 0, peak_met: 1)
  precondition(rest.activityAmounts(for: "2026-10-28")?.peak_met == 1)
  print("Health refinements passed: US units, profile round trips, sleep duration, fallback coverage and source preservation")
 }
}
