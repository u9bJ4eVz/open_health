import Foundation
@main struct Checks47 {
 static func main() throws {
  let f=DateFormatter();f.timeZone=TimeZone(secondsFromGMT:0);f.dateFormat="yyyy-MM-dd"
  let base=f.date(from:"2026-10-01")!
  func night(_ offset:Int,_ hours:Double)->NightRow {
   var n=NightRow();let day=base.addingTimeInterval(Double(offset)*86400)
   n.ymd=f.string(from:day);n.wake_ymd=f.string(from:day);n.start="00:00";n.end="08:00"
   n.start_unix=Int64(day.timeIntervalSince1970);n.end_unix=n.start_unix!+Int64(hours*3600)
   n.in_bed_h=hours;n.stages=Array(repeating:2,count:120);n.staging_source="nssa";n.staging_complete=true;return n
  }
  let ns=(0..<15).map{night($0,7.5)}
  let debt=Summary(nights:ns).stagedSleepDebt()!
  precondition(debt.need_h == 7.5,"Personal baseline after fourteen prior days")
  let duplicated=Summary(nights:ns+[ns[2]]).stagedSleepDebt()!
  precondition(duplicated.need_h == debt.need_h && duplicated.debt_min == debt.debt_min,"Duplicate nights cannot distort personal average/debt")
  precondition(debt.personal_average_h == 7.5 && debt.baseline_days == 14)
  let short=Summary(nights:(0..<5).map{night($0,7)}).stagedSleepDebt()!
  // Fourteen calendar-day weights for the five recent days sum to4.4230769. 60min deficit ->265.3846 ->270min after45min rounding.
  precondition(short.need_h == 8 && short.debt_min == 270 && short.valid_days == 5)
  let zero=Summary(nights:(0..<5).map{night($0,8)}).stagedSleepDebt()!
  precondition(zero.debt_min == 0)
  let sparse=Summary(nights:[0,2,4,6,8].map{night($0,7)}).stagedSleepDebt()!
  precondition(sparse.debt_min == 225 && sparse.valid_days == 5,"Missing dates are omitted from shortfall, not counted as zero sleep")
  let surplus=Summary(nights:(0..<5).map{night($0,$0 == 4 ? 9 : 7)}).stagedSleepDebt()!
  precondition(surplus.debt_min == 135,"Longer sleep offsets prior shortfall with dated weights")
  let few=Summary(nights:(0..<4).map{night($0,7)}).stagedSleepDebt()!
  precondition(!few.valid && few.need_personalized == false && few.personal_average_h == 7 && few.need_h == 8)
  let floor=Summary(nights:(0..<15).map{night($0,5)}).stagedSleepDebt()!
  precondition(floor.need_h == 7 && floor.personal_average_h == 5,"Adjusted need must not masquerade as raw average")
  var outliers=ns;outliers[5]=night(5,13)
  let filtered=Summary(nights:outliers).stagedSleepDebt()!
  precondition(filtered.need_h == 7.5 && (filtered.personal_average_h ?? 0) > 7.5,"Outlier filtering affects need, not the observed average")
  let decodedDebt=try JSONDecoder().decode(SleepDebtSummary.self,from:JSONEncoder().encode(debt))
  precondition(decodedDebt.days.last?.cumulative_debt_min == decodedDebt.debt_min && decodedDebt.personal_average_h == 7.5)
  let plot=DebtChartData(debt:short,totalSleep:false)
  precondition(plot.points.count == 1 && plot.upper > 270,"One debt observation remains visible inside padded axes")
  let t=Int64(1793282400),day=HealthDisplay.dayKey(Date(timeIntervalSince1970:Double(t)))
  var s=Summary();s.activity_samples=(0..<20).map{ActivitySample(unix:t+Int64($0*60),met:3,kcal:2)}
  s.activity_daily[day]=DailyStat(active_kcal:40,total_kcal:2040,steps:2000,distance_m:1000)
  let w=ExternalWorkout(id:"p",start:Date(timeIntervalSince1970:Double(t+600)),end:Date(timeIntervalSince1970:Double(t+1200)),label:"Cycling",source:"Peloton",kcal:100)
  let result=HealthOverlay(energy:[:],workouts:[w,w],oxygen:[],breathing:[]).applying(to:s)
  precondition(result.workouts[0].activeKcal == 100)
  precondition(abs(result.workoutEnergy(on:day)-100)<0.01 && abs(result.otherEnergy(on:day)!-20)<0.01,"Workout + other activity reconciles without adding overlap twice")
  let restored=try JSONDecoder().decode([WorkoutSession].self,from:JSONEncoder().encode(result.workouts))
  precondition(restored[0].activeKcal == 100 && restored[0].contributionByDay?[day] == 100)
  let stamp=DateFormatter();stamp.dateFormat="yyyy-MM-dd HH:mm"
  let midnight=stamp.date(from:"2026-11-06 23:55")!
  let cross=ExternalWorkout(id:"cross",start:midnight,end:midnight.addingTimeInterval(600),label:"Walking",source:"Health",kcal:100)
  let crossing=HealthOverlay(energy:[:],workouts:[cross],oxygen:[],breathing:[]).applying(to:Summary())
  precondition(abs(crossing.workoutEnergy(on:"2026-11-06")-50)<0.01 && abs(crossing.workoutEnergy(on:"2026-11-07")-50)<0.01,"Cross-midnight calories split across actual local dates")
  precondition(crossing.workoutsOn("2026-11-07").count == 1,"Second date must show its share of a midnight-spanning workout")
  let overlapped=ExternalWorkout(id:"overlap",start:w.start,end:w.end,label:"Running",source:"Other",kcal:50)
  let overlap=HealthOverlay(energy:[:],workouts:[w,overlapped],oxygen:[],breathing:[]).applying(to:s)
  precondition(overlap.workouts.first{$0.externalID == "overlap"}?.contributionByDay?[day] == 0,"Fully overlapped workout must explicitly show zero additional daily credit")
  let unknown=ExternalWorkout(id:"unknown",start:w.start,end:w.end,label:"Cycling",source:"Health",kcal:nil)
  let unavailable=HealthOverlay(energy:[:],workouts:[unknown],oxygen:[],breathing:[]).applying(to:s)
  precondition(unavailable.workouts[0].activeKcal == nil)
  let allSleep=DebtChartData(debt:sparse,totalSleep:true)
  precondition(allSleep.points.count == 5 && allSleep.upper > 480)
  print("Build47 baseline, debt, chart and workout calorie checks passed")
 }
}
