//! Movement periods, not sport/workout classification. Input is local minute -> MET above rest.
use std::collections::BTreeMap;

#[derive(Debug, PartialEq)]
pub struct MovementPeriod {
    pub start_minute: i64,
    pub end_minute: i64, // exclusive
    pub mean_met: f64, // TOTAL MET
}

pub fn periods(minutes: &BTreeMap<i64, f64>) -> Vec<MovementPeriod> {
    let mut out = Vec::new();
    let mut run: Vec<(i64, f64)> = Vec::new();
    fn finish(run: &mut Vec<(i64, f64)>, out: &mut Vec<MovementPeriod>) {
        if run.len() >= 10 {
            out.push(MovementPeriod {
                start_minute: run[0].0,
                end_minute: run.last().unwrap().0 + 1,
                mean_met: 1.0 + run.iter().map(|p| p.1).sum::<f64>() / run.len() as f64,
            });
        }
        run.clear();
    }
    for (&minute, &above_rest) in minutes {
        if let Some(&(last, _)) = run.last() {
            if minute != last + 1 || minute.div_euclid(1440) != last.div_euclid(1440) {
                finish(&mut run, &mut out);
            }
        }
        if above_rest.is_finite() && above_rest >= 0.5 {
            run.push((minute, above_rest));
        } else {
            finish(&mut run, &mut out);
        }
    }
    finish(&mut run, &mut out);
    out
}

pub fn counts(minutes: &BTreeMap<i64, f64>) -> BTreeMap<i64, (usize, usize, f64)> {
    let mut days = BTreeMap::new();
    for (&minute, &above_rest) in minutes {
        if !above_rest.is_finite() { continue; }
        let e = days.entry(minute.div_euclid(1440)).or_insert((0, 0, 1.0_f64));
        let met = 1.0 + above_rest;
        if met >= 3.0 { e.0 += 1; }
        else if met >= 1.5 { e.1 += 1; }
        e.2 = e.2.max(met);
    }
    days
}

/// Average overlapping observations of the same minute before deriving any totals.
/// Repeated packets must not turn light/rest readings into more intense activity.
pub fn canonical(samples: &BTreeMap<i64, (f64, u32)>) -> BTreeMap<i64, f64> {
    samples.iter().filter_map(|(&minute, &(sum, count))| {
        (count > 0 && sum.is_finite()).then(|| (minute, sum / count as f64))
    }).collect()
}

pub fn step_estimate(steps: f64) -> u32 { steps.max(0.0).round() as u32 }

#[cfg(test)]
mod tests {
    use super::*;
    #[test] fn overlapping_readings_are_averaged_not_summed() {
        let samples = (0..20).map(|i| (i, (0.25 + 0.25, 2))).collect();
        let minutes = canonical(&samples);
        assert!(periods(&minutes).is_empty());
        assert_eq!(counts(&minutes)[&0], (0, 0, 1.25));
    }
    #[test] fn steps_keep_single_step_precision() { assert_eq!(step_estimate(15237.0), 15237); }
    #[test] fn thresholds_use_total_met() {
        let minutes = [(0, 2.0), (1, 0.5), (2, 0.49), (3, 6.0)].into_iter().collect();
        assert_eq!(counts(&minutes)[&0], (2, 1, 7.0));
    }
    #[test] fn sustained_light_movement_is_visible() {
        let minutes = (1080..1120).map(|i| (i, 1.0)).collect();
        assert_eq!(periods(&minutes), vec![MovementPeriod { start_minute:1080, end_minute:1120, mean_met:2.0 }]);
    }
    #[test] fn missing_minutes_and_rest_break_periods() {
        let minutes = (0..9).chain(10..19).chain(20..30).map(|i| (i, 2.0)).collect();
        assert_eq!(periods(&minutes).len(), 1);
        let rest = (0..19).map(|i| (i, if i==9 {0.0} else {2.0})).collect();
        assert!(periods(&rest).is_empty());
    }
    #[test] fn midnight_does_not_join_different_days() {
        let minutes = (1435..1445).map(|i| (i, 2.0)).collect();
        assert!(periods(&minutes).is_empty());
    }
    #[test] fn invalid_readings_do_not_make_activity() {
        let minutes = (0..30).map(|i| (i, f64::NAN)).collect();
        assert!(periods(&minutes).is_empty()); assert!(counts(&minutes).is_empty());
    }
}
