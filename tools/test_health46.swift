import Foundation
@main struct Checks46 {
 static func main() throws {
  let day="2026-10-29", t=Int64(1793282400)
  var s=Summary();s.activity_daily[day]=DailyStat(active_kcal:40,total_kcal:2040,steps:1234,distance_m:800)
  s.activity_samples=(0..<20).map { ActivitySample(unix:t+Int64($0*60),met:3,kcal:2) }
  let w=ExternalWorkout(id:"p",start:Date(timeIntervalSince1970:Double(t+600)),end:Date(timeIntervalSince1970:Double(t+1200)),label:"Cycling",source:"Peloton",kcal:100)
  let overlay=HealthOverlay(energy:[:],workouts:[w],oxygen:[],breathing:[])
  let merged=overlay.applying(to:s)
  precondition(abs((merged.activity_daily[day]?.active_kcal ?? 0)-120)<0.01,"Keep ring activity outside workouts, replace overlapping energy")
  precondition(merged.movementTotal(for:day).moving == 20,"Union overlapping workout and ring minutes")
  precondition(overlay.applying(to:merged).workouts.count == 1,"Overlay must be idempotent")
  let timed=ExternalEnergy(start:Date(timeIntervalSince1970:Double(t)),end:Date(timeIntervalSince1970:Double(t+600)),kcal:100,source:"A")
  let timed2=ExternalEnergy(start:timed.start,end:timed.end,kcal:100,source:"B")
  let energyOnly=HealthOverlay(energy:[day:200],workouts:[],oxygen:[],breathing:[],energySamples:[timed,timed2]).applying(to:Summary())
  precondition(abs((energyOnly.activity_daily[day]?.active_kcal ?? 0)-100)<0.01,"Daily sum must not undo timestamp deduplication")
  precondition(energyOnly.movementTotal(for:day).moving == 10 && energyOnly.movementTotal(for:day).inactive == 0,"Timed imported movement in a ring gap counts once; gaps are not inactivity")
  let url=URL(fileURLWithPath:"/tmp/health46-overlay-check.json")
  try overlay.save(to:url); let restored=HealthOverlay.load(from:url)!
  precondition(restored.workouts.count == 1,"Health imports survive a restart")
  let blank=HealthOverlay(energy:[:],workouts:[],oxygen:[],breathing:[])
  precondition(blank.retainingMissing(from:restored).workouts.count == 1,"Empty/denied queries must not silently erase saved imports")
  let encoded=try JSONEncoder().encode(HealthGoals());let goals=try JSONDecoder().decode(HealthGoals.self,from:encoded)
  precondition(goals.isValid && !HealthGoals(sleepHours:0,steps:10000,activeCalories:500).isValid)
  var night=NightRow();night.ymd=day;night.wake_ymd=day;night.in_bed_h=8
  night.start_unix=t;night.end_unix=t+120;night.stages=[1,2,3,4];night.staging_source="nssa";night.staging_complete=true;night.rhr=50
  var hr=NightSeries();hr.hr=[60,80];night.series=hr;night.series_t=NightTimedSeries()
  let nightly=Summary(nights:[night])
  precondition(VitalKind.typicalHeartRate.series(in:nightly).first?.value == 70,"Typical heart rate must use observed average, not resting minimum")
  precondition(night.stageMinutes(1) == 0.5 && night.asleepMinutes == 1.5,"Hero duration must preserve actual sleep and stage duration")
  let suite="health46-goals-check"
  let defaults=UserDefaults(suiteName:suite)!;defer { defaults.removePersistentDomain(forName:suite) }
  let customGoals=HealthGoals(sleepHours:7.5,steps:12000,activeCalories:650);customGoals.save(defaults:defaults)
  precondition(HealthGoals.load(defaults:defaults).activeCalories == 650 && HealthGoals.load(defaults:defaults).sleepHours == 7.5,"Goals persist beyond editor state")
  var rest=Summary();rest.activity_samples=[ActivitySample(unix:t,met:1,kcal:0),ActivitySample(unix:t+60,met:1,kcal:0)]
  precondition(rest.movementTotal(for:day).inactive == 2,"Count only observed inactivity")
  try? FileManager.default.removeItem(at:url)
  print("Build46 data checks passed")
 }
}
