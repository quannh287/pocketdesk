use pocketdesk_focus::{plan_days, today_view, DayMove};
use serde_json::{json, Value};

/// The Swift copy of these rules (`AreaState.swift`) runs the same file.
#[test]
fn the_view_matches_the_shared_vector() {
    let path = format!(
        "{}/../../testvectors/today.json",
        env!("CARGO_MANIFEST_DIR")
    );
    let mut file: Value = serde_json::from_str(&std::fs::read_to_string(&path).unwrap()).unwrap();
    let base = file["base"].clone();
    let rewrite = std::env::var_os("UPDATE_VECTORS").is_some();
    for case in file["cases"].as_array_mut().unwrap() {
        let mut state = base.clone();
        for (k, v) in case["state"].as_object().unwrap() {
            state[k] = v.clone();
        }
        let got = today_view(
            &state,
            case["now"].as_str().unwrap(),
            case["filter"].as_str().unwrap(),
        )
        .unwrap();
        if rewrite {
            case["expect"] = got;
        } else {
            assert_eq!(got, case["expect"], "{}", case["name"]);
        }
    }
    if rewrite {
        std::fs::write(path, serde_json::to_string_pretty(&file).unwrap() + "\n").unwrap();
    }
}

#[test]
fn an_old_or_broken_snapshot_does_not_panic() {
    let v = today_view(&json!({"tasks": [{"id": 1}]}), "2026-12-22T10:00", "auto").unwrap();
    assert_eq!(v["undated"], json!([1]));
    assert!(today_view(&json!({"tasks": 3}), "2026-12-22T10:00", "auto").is_none());
    for now in ["", "2026-12-22", "2026-13-01T10:00", "không phải ngày"] {
        assert!(today_view(&json!({}), now, "auto").is_none(), "{now}");
    }
}

#[test]
fn taking_a_child_off_the_week_moves_the_parents_day_to_its_siblings() {
    let s = json!({"tasks": [
        {"id": 1, "plannedOn": "2026-12-21"}, {"id": 2, "parentId": 1}, {"id": 3, "parentId": 1},
        {"id": 4, "parentId": 1, "plannedOn": "2026-12-24"},
    ]});
    let op = |id: u64, day: Value| json!({"action": "editTask", "args": {"taskId": id, "plannedOn": day}});
    let plan = |id, day: Option<&str>| {
        let day = day.map(str::to_string);
        plan_days(&s, &[DayMove { id, day }]).unwrap()
    };
    assert_eq!(
        plan(2, None),
        json!([op(1, Value::Null), op(3, json!("2026-12-21"))])
    );
    assert_eq!(
        plan(4, Some("2026-12-24")),
        json!([]),
        "already on that day"
    );
}
