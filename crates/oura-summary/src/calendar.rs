//! Foundation exports private civil-time intervals; Rust uses those exact offsets
//! without a second timezone database or changes to the existing FFI ABI.
use serde_json::Value;
use std::path::Path;

#[derive(Default)]
pub struct CalendarOffsets(Vec<(i64, i64, i64, String)>);

impl CalendarOffsets {
    pub fn read(db: &Path) -> Self {
        let value = std::fs::read(db.with_file_name("calendar_offsets.json")).ok()
            .and_then(|data| serde_json::from_slice::<Value>(&data).ok()).unwrap_or(Value::Null);
        Self::from_json(&value)
    }
    fn from_json(value: &Value) -> Self {
        let mut rows: Vec<_> = value.as_array().into_iter().flatten().filter_map(|v| {
            let (from, until, seconds) = (v["from"].as_i64()?, v["until"].as_i64()?, v["seconds"].as_i64()?);
            (until > from && seconds.abs() <= 86400).then(|| (from, until, seconds, v["zone"].as_str().unwrap_or("").to_owned()))
        }).collect();
        rows.sort_by_key(|v| v.0);
        if rows.windows(2).any(|w| w[0].1 > w[1].0) { return Self::default(); }
        Self(rows)
    }
    fn at(&self, unix: f64) -> Option<&(i64, i64, i64, String)> {
        let t = unix.floor() as i64;
        let i = self.0.partition_point(|v| v.0 <= t).checked_sub(1)?;
        self.0.get(i).filter(|v| t < v.1)
    }
    pub fn hours(&self, unix: f64, fallback: f64) -> f64 {
        self.at(unix).map_or(fallback, |v| v.2 as f64 / 3600.0)
    }
    pub fn zone(&self, unix: f64) -> Option<&str> { self.at(unix).map(|v| v.3.as_str()) }
    pub fn json(&self) -> Value {
        Value::Array(self.0.iter().map(|(from,until,seconds,zone)| serde_json::json!({"from":from,"until":until,"seconds":seconds,"zone":zone})).collect())
    }
}

#[cfg(test)] mod tests {
    use super::*;
    use serde_json::json;
    #[test] fn offsets_preserve_boundary_and_fractional_zones() {
        let clock = CalendarOffsets::from_json(&json!([
            {"from":0,"until":3600,"seconds":-14400,"zone":"A"},
            {"from":3600,"until":7200,"seconds":-18000,"zone":"A"},
            {"from":7200,"until":10800,"seconds":20700,"zone":"B"}
        ]));
        assert_eq!(clock.hours(3599.0,0.0),-4.0);
        assert_eq!(clock.hours(3600.0,0.0),-5.0);
        assert_eq!(clock.hours(7200.0,0.0),5.75);
        assert_eq!(clock.hours(10800.0,2.0),2.0);
    }
}
