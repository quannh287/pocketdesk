use std::collections::{HashMap, HashSet};

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub enum Principal {
    LocalUser,
    /// Authenticated device id (TLS fingerprint), never the self-reported `hello.id`.
    Device(String),
    Agent(String),
}

/// Risk tier (docs/adr/0004). High and Top need a human on the host each time.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub enum Tier {
    Read,
    Low,
    High,
    Top,
}

#[derive(Clone, Debug, Default)]
pub struct Grant {
    pub tiers: HashSet<Tier>,
    pub commands: HashSet<(String, String)>,
    /// Lets this principal's High actions run without asking the person at the host.
    pub unattended: bool,
}

impl Grant {
    pub fn tiers(t: impl IntoIterator<Item = Tier>) -> Self {
        Grant {
            tiers: t.into_iter().collect(),
            ..Default::default()
        }
    }

    pub fn command(mut self, module: &str, action: &str) -> Self {
        self.commands.insert((module.into(), action.into()));
        self
    }

    pub fn unattended(mut self) -> Self {
        self.unattended = true;
        self
    }
}

/// Everything is off by default; `LocalUser` is always allowed.
#[derive(Default)]
pub struct Grants(HashMap<Principal, Grant>);

impl Grants {
    pub fn set(&mut self, p: Principal, g: Grant) {
        self.0.insert(p, g);
    }

    pub fn revoke(&mut self, p: &Principal) {
        self.0.remove(p);
    }

    /// Whether High actions may skip the approval dialog for this principal. Top never does.
    pub fn unattended(&self, p: &Principal) -> bool {
        self.0.get(p).is_some_and(|g| g.unattended)
    }

    pub fn allows(&self, p: &Principal, module: &str, action: &str, tier: Tier) -> bool {
        if *p == Principal::LocalUser {
            return true;
        }
        self.0.get(p).is_some_and(|g| {
            g.tiers.contains(&tier)
                || g.commands
                    .contains(&(module.to_string(), action.to_string()))
        })
    }
}
