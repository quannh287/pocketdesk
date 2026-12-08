use crate::WorkItem;
use std::collections::BTreeSet;

pub struct FocusGroup<'a> {
    pub id: u64,
    pub parent: Option<&'a WorkItem>,
    pub items: Vec<&'a WorkItem>,
}

/// Open items with no open parent. Done tasks are out: the phone and Mac lists hide them, so a
/// parent whose children are all done draws as a leaf row and must be selectable as one.
pub fn roots(tasks: &[WorkItem]) -> Vec<&WorkItem> {
    let open: Vec<&WorkItem> = tasks.iter().filter(|t| !t.is_done()).collect();
    open.iter()
        .filter(|t| t.parent_id.is_none_or(|p| !open.iter().any(|o| o.id == p)))
        .copied()
        .collect()
}

pub fn children_of(tasks: &[WorkItem], id: u64) -> Vec<&WorkItem> {
    tasks
        .iter()
        .filter(|t| t.parent_id == Some(id) && !t.is_done())
        .collect()
}

/// Select every child of the group, or deselect them all when they were all selected.
pub fn toggle_group(tasks: &[WorkItem], selected: &mut BTreeSet<u64>, group_id: u64) {
    let ids: BTreeSet<u64> = children_of(tasks, group_id).iter().map(|t| t.id).collect();
    if ids.is_subset(selected) {
        for id in &ids {
            selected.remove(id);
        }
    } else {
        selected.extend(ids);
    }
}

/// Selected tasks per root; a root without children stands for itself.
pub fn focus_groups<'a>(tasks: &'a [WorkItem], selected: &BTreeSet<u64>) -> Vec<FocusGroup<'a>> {
    roots(tasks)
        .into_iter()
        .filter_map(|root| {
            let kids = children_of(tasks, root.id);
            let leaf = kids.is_empty();
            let pool = if leaf { vec![root] } else { kids };
            let items: Vec<_> = pool
                .into_iter()
                .filter(|t| selected.contains(&t.id))
                .collect();
            (!items.is_empty()).then(|| FocusGroup {
                id: root.id,
                parent: (!leaf).then_some(root),
                items,
            })
        })
        .collect()
}

pub fn focus_tasks<'a>(tasks: &'a [WorkItem], selected: &BTreeSet<u64>) -> Vec<&'a WorkItem> {
    focus_groups(tasks, selected)
        .into_iter()
        .flat_map(|g| g.items)
        .collect()
}
