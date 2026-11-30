//! Daily sleep selection shared by debt and symptom baselines. Naps are sessions,
//! not additional baseline nights, and cannot invalidate a recorded main sleep.
use serde_json::Value;
use std::collections::BTreeMap;

pub fn day_number(ymd: &str) -> Option<i64> {
    let p: Vec<_> = ymd.split('-').collect();
    (p.len() == 3).then_some(())?;
    Some(super::days_from_civil(p[0].parse().ok()?, p[1].parse().ok()?, p[2].parse().ok()?))
}

fn duration(n: &Value) -> i64 {
    n["end_unix"].as_i64().unwrap_or(0) - n["start_unix"].as_i64().unwrap_or(0)
}

pub fn mains(nights: &[Value]) -> BTreeMap<&str, &Value> {
    let mut out: BTreeMap<&str, &Value> = BTreeMap::new();
    for n in nights {
        let Some(day) = n["wake_ymd"].as_str() else { continue };
        if out.get(day).map_or(true, |old| duration(n) > duration(old)) { out.insert(day, n); }
    }
    out
}

pub fn totals(nights: &[Value]) -> BTreeMap<i64, i32> {
    let mut out = BTreeMap::new();
    for (day, main) in mains(nights) {
        if main["staging_complete"] != true { continue; }
        let Some(day_idx) = day_number(day) else { continue };
        let mut intervals = Vec::new();
        for n in nights.iter().filter(|n| n["wake_ymd"] == day && n["staging_complete"] == true) {
            let (Some(start), Some(stages)) = (n["start_unix"].as_i64(), n["stages_full"].as_array()) else { continue };
            if stages.is_empty() { continue; }
            let step = duration(n) as f64 / stages.len() as f64;
            for (i, s) in stages.iter().enumerate().filter(|(_, s)| matches!(s.as_i64(), Some(1..=3))) {
                let a = start as f64 + i as f64 * step;
                let _ = s;
                intervals.push((a, a + step));
            }
        }
        intervals.sort_by(|a, b| a.0.total_cmp(&b.0));
        let mut end = f64::NEG_INFINITY;
        let mut total = 0.0;
        for (a, b) in intervals { total += (b - a.max(end)).max(0.0); end = end.max(b); }
        if total > 0.0 { out.insert(day_idx, total.round() as i32); }
    }
    out
}

pub fn symptoms(nights: &[Value]) -> Value {
    let main = mains(nights);
    let Some((&date, tonight)) = main.last_key_value() else { return Value::Null };
    let Some(anchor) = day_number(date) else { return Value::Null };
    let marks = |n: &Value| super::symptoms::NightBiomarkers {
        skin_temp: n["skin_temp"].as_f64(), lowest_hr: n["rhr"].as_f64(),
        hrv_ms: n["hrv_ms"].as_f64(), breath_rate: n["breath_rate"].as_f64(),
    };
    let history: Vec<_> = main.iter().filter_map(|(day, n)| {
        let age = anchor - day_number(day)?;
        (age > 0 && age <= 30 && ["skin_temp", "rhr", "hrv_ms", "breath_rate"].iter().any(|k| n[k].as_f64().is_some())).then(|| marks(n))
    }).collect();
    super::symptoms::symptom_signs(marks(tonight), &history, date)
}

/// A terminal awake run is not another two hours in bed when sustained movement
/// confirms the person is up. Keep manual bounds and missing/quiet tails intact.
pub fn active_wake_end(start: i64, end: i64, stages: &[i64], motion: &[(i64, f64)]) -> Option<i64> {
    if stages.is_empty() || end <= start || stages.iter().any(|s| !(1..=4).contains(s)) { return None; }
    let last = stages.iter().rposition(|s| (1..=3).contains(s))?;
    let step = (end - start) as f64 / stages.len() as f64;
    let awake = start + ((last + 1) as f64 * step).round() as i64;
    if end - awake < 18_000 || awake - start < 72_000 { return None; }
    // Ten observed minutes, with at least six moving minutes. Work on minute bins
    // so dense packet sampling cannot masquerade as sustained activity.
    let mut minutes: BTreeMap<i64, f64> = BTreeMap::new();
    for &(t, v) in motion.iter().filter(|(t, v)| *t >= awake && *t <= end && v.is_finite()) {
        let entry = minutes.entry(t.div_euclid(600)).or_insert(0.0);
        *entry = entry.max(v);
    }
    for (&minute, &value) in &minutes {
        if value < 4.0 { continue; }
        let window: Vec<_> = minutes.range(minute..minute + 10).collect();
        if window.len() >= 8 && window.iter().filter(|(_, v)| **v >= 4.0).count() >= 6 {
            let boundary = (minute * 600).max(awake);
            if end - boundary >= 18_000 { return Some(boundary); }
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    #[test]
    fn recorded_main_survives_unknown_nap_and_overlap() {
        let main = json!({"wake_ymd":"2026-10-10","start_unix":0,"end_unix":28800,"staging_complete":true,"stages_full":[2,2,2,2]});
        let nap = json!({"wake_ymd":"2026-10-10","start_unix":50000,"end_unix":52000,"staging_complete":false});
        let overlap = json!({"wake_ymd":"2026-10-10","start_unix":3600,"end_unix":7200,"staging_complete":true,"stages_full":[2]});
        assert_eq!(totals(&[main, nap, overlap]).values().copied().collect::<Vec<_>>(), vec![28800]);
    }
    #[test]
    fn baseline_is_thirty_distinct_prior_main_nights() {
        let mut nights = Vec::new();
        for d in 1..=31 {
            for (hours, hr) in [(8, 50), (1, 90)] {
                nights.push(json!({"wake_ymd":format!("2026-10-{d:02}"),"start_unix":0,"end_unix":hours*3600,"rhr":hr,"hrv_ms":40,"skin_temp":35}));
            }
        }
        let result = symptoms(&nights);
        assert_eq!(result["daysWithData"], 30);
        assert_eq!(result["date"], "2026-10-31");
        assert_eq!(mains(&nights)["2026-10-31"]["rhr"], 50);
    }
    #[test]
    fn terminal_awake_requires_observed_sustained_movement() {
        let stages: Vec<_> = (0..1200).map(|i| if i < 960 { 2 } else { 4 }).collect();
        let motion: Vec<_> = (0..600).map(|m| (m*600, if m >= 510 { 8.0 } else { 0.0 })).collect();
        assert_eq!(active_wake_end(0,360000,&stages,&motion), Some(306000));
        assert_eq!(active_wake_end(0,360000,&stages,&[]), None);
        let quiet: Vec<_> = motion.iter().map(|(t,_)| (*t,0.0)).collect();
        assert_eq!(active_wake_end(0,360000,&stages,&quiet), None);
    }
}
