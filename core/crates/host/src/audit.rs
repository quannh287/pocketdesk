use std::path::Path;

/// Reads the last `limit` lines of the log, newest first; unreadable lines are skipped.
pub fn tail(path: &Path, limit: usize) -> Vec<serde_json::Value> {
    let text = std::fs::read_to_string(path).unwrap_or_default();
    // ponytail: reads the whole file; rotate or seek from the end if the log grows past a few MB.
    text.lines()
        .rev()
        .filter_map(|l| serde_json::from_str(l).ok())
        .take(limit)
        .collect()
}
