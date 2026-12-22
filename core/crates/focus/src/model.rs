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
    /// The area the person chose; absent means automatic, `NO_AREA` means none on purpose (ADR 0030).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub area: Option<u64>,
    /// Bumped on every edit; a client sends the one it saw so stale writes are refused.
    #[serde(default)]
    pub rev: u64,
    /// Absent means the task was made in Focus, and a sync never touches it.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub ado: Option<AdoLink>,
    /// ADO's own revision counter, as of the sync that produced this task. Input only: `apply`
    /// moves it into `AdoLink.remote_rev` and it is never part of what a client sees.
    #[serde(default, skip_serializing)]
    pub ado_rev: u64,
    /// Input only, like `ado_rev`: `apply` moves it into `AdoLink.area_hint`.
    #[serde(default, skip_serializing)]
    pub area_hint: Option<String>,
}

/// What Focus remembers about the Azure DevOps work item a task mirrors.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AdoLink {
    /// Hours already settled with ADO; what is owed is `completed_work` minus this.
    pub pushed_work: f64,
    /// `CompletedWork` as of the last read or write.
    pub remote_work: f64,
    /// `System.State` as of the last read.
    pub remote_state: String,
    /// `Priority` as of the last pull accepted or push settled; `None` only until the first
    /// pull, so a `focus.json` written before this field existed still reads as "nothing owed".
    #[serde(default)]
    pub remote_priority: Option<u32>,
    /// ADO's `rev` as of the last read or write; the `test /rev` guard on the next push.
    #[serde(default)]
    pub remote_rev: u64,
    /// What ADO suggests the area is called, as of the last sync that returned the item.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub area_hint: Option<String>,
    /// Last sync the item came back in; an older value means it fell out of the query.
    pub last_seen: i64,
}

pub(crate) fn is_done_state(state: &str) -> bool {
    ["Done", "Closed", "Removed"].contains(&state)
}

impl WorkItem {
    pub fn is_active(&self) -> bool {
        ["Active", "In Progress", "Doing", "Committed"].contains(&self.state.as_str())
    }

    pub fn is_done(&self) -> bool {
        is_done_state(&self.state)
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
