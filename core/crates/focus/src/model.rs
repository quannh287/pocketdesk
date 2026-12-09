use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct WorkItem {
    pub id: u64,
    pub title: String,
    #[serde(rename = "type")]
    pub kind: String,
    pub state: String,
    pub priority: u32,
    pub completed_work: f64,
    pub iteration: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub parent_id: Option<u64>,
    #[serde(default, skip_serializing_if = "String::is_empty")]
    pub notes: String,
    /// Hours, like `completed_work` and ADO.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub estimate: Option<f64>,
    /// Day the task is planned for, `yyyy-MM-dd` in the planner's own calendar; the board column.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub planned_on: Option<String>,
    /// Bumped on every edit; a client sends the one it saw so stale writes are refused.
    #[serde(default)]
    pub rev: u64,
}

impl WorkItem {
    pub fn is_active(&self) -> bool {
        ["Active", "In Progress", "Doing", "Committed"].contains(&self.state.as_str())
    }

    pub fn is_done(&self) -> bool {
        ["Done", "Closed", "Removed"].contains(&self.state.as_str())
    }

    /// Last segment of the iteration path, e.g. `KAI\Sprint 42` -> `Sprint 42`.
    pub fn sprint(&self) -> &str {
        self.iteration.rsplit('\\').next().unwrap_or("")
    }
}

/// Active first, then priority (lower is more urgent), then id.
pub fn sorted_for_focus(mut items: Vec<WorkItem>) -> Vec<WorkItem> {
    items.sort_by_key(|t| (!t.is_active(), t.priority, t.id));
    items
}
