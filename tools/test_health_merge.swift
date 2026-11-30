import Foundation
@main struct ImportChecks {
 static func main() {
  var s = Summary(); s.activity_daily["2026-10-29"] = DailyStat(active_kcal:167,total_kcal:2258,steps:735,distance_m:500)
  let t=Date(timeIntervalSince1970:1793282400)
  let w=ExternalWorkout(id:"p1",start:t,end:t.addingTimeInterval(600),label:"Cycling",source:"Peloton",kcal:107)
  let overlay=HealthOverlay(energy:["2026-10-29":662],workouts:[w,w],oxygen:[],breathing:[])
  let result=overlay.applying(to:s)
  precondition(result.activity_daily["2026-10-29"]?.active_kcal == 662)
  precondition(result.activity_daily["2026-10-29"]?.total_kcal == 2753)
  precondition(s.activity_daily["2026-10-29"]?.active_kcal == 167, "Do not export imported calories back to Apple Health")
  precondition(result.workouts.count == 1,"Deduplicate workout UUIDs")
  let duplicate=ExternalWorkout(id:"watch1",start:t,end:t.addingTimeInterval(600),label:"Cycling",source:"Apple Watch",kcal:107)
  let multiple=HealthOverlay(energy:[:],workouts:[w,duplicate],oxygen:[],breathing:[]).applying(to:s)
  precondition(multiple.workouts.count == 1,"Do not duplicate the same workout from Peloton and Watch")
  precondition(multiple.workouts[0].externalID != nil,"Imported workouts must be identifiable for export exclusion")
  let only=HealthOverlay(energy:["2026-10-25":100],workouts:[],oxygen:[],breathing:[]).applying(to:Summary())
  precondition(only.days.contains("2026-10-25"),"Imported-only dates must be navigable")
  let stamp=DateFormatter();stamp.locale=Locale(identifier:"en_US_POSIX");stamp.dateFormat="yyyy-MM-dd HH:mm"
  let hm=DateFormatter();hm.dateFormat="HH:mm"
  var classified=s;classified.workouts=[WorkoutSession(start:stamp.string(from:t),end:hm.string(from:t.addingTimeInterval(600)),durationMin:10,label:"cycling",isWorkout:1)]
  let reconciled=HealthOverlay(energy:[:],workouts:[w],oxygen:[],breathing:[]).applying(to:classified)
  precondition(reconciled.workouts.count == 1,"Imported workout must replace overlapping model classification for display")
  let empty=HealthOverlay(energy:[:],workouts:[],oxygen:[],breathing:[]).applying(to:s)
  precondition(empty.activity_daily["2026-10-29"]?.active_kcal == 167)
  print("Health source merge passed: active energy replacement, no feedback, workout dedup, empty-source fallback")
 }
}
