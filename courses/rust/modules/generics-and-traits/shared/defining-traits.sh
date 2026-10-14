# the defining-traits lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/shapes/src/lib.rs ]; then
  lib /home/learner/lab/crates/shapes
  cat > /home/learner/lab/crates/shapes/src/lib.rs <<'RS'
/// A circle, by its radius.
pub struct Circle {
    pub radius: f64,
}

/// A rectangle, by its sides.
pub struct Rect {
    pub width: f64,
    pub height: f64,
}
RS
fi
if [ ! -e /home/learner/lab/crates/alerts/src/lib.rs ]; then
  lib /home/learner/lab/crates/alerts
  cat > /home/learner/lab/crates/alerts/src/lib.rs <<'RS'
/// Something wrong that a person should hear about.
pub trait Alert {
    /// How bad it is, from 1, a note, to 5, an emergency.
    fn level(&self) -> u8;

    /// What is wrong, in a few words.
    fn message(&self) -> String;

    /// The alert as one line of a report, such as `[4] /home is 97% full`.
    fn line(&self) -> String {
        format!("[{}] {}", self.level(), self.message())
    }
}

/// A disk filling up.
pub struct DiskFull {
    pub mount: String,
    pub percent: u8,
}

impl Alert for DiskFull {
    fn level(&self) -> u8 {
        if self.percent >= 95 { 4 } else { 2 }
    }

    fn message(&self) -> String {
        format!("{} is {}% full", self.mount, self.percent)
    }
}

/// A service that took too long to answer.
pub struct Timeout {
    pub service: String,
    pub seconds: u32,
}

impl Alert for Timeout {
    fn level(&self) -> u8 {
        if self.seconds >= 30 { 5 } else { 3 }
    }

    fn message(&self) -> String {
        format!("{} did not answer in {}s", self.service, self.seconds)
    }
}

/// The disk alert with the highest level, the first one on a tie, or `None` for no alerts.
pub fn worst_disk(alerts: &[DiskFull]) -> Option<&DiskFull> {
    let mut worst: Option<&DiskFull> = None;
    for alert in alerts {
        match worst {
            Some(w) if w.level() >= alert.level() => {}
            _ => worst = Some(alert),
        }
    }
    worst
}

/// The timeout with the highest level, the first one on a tie, or `None` for no alerts.
pub fn worst_timeout(alerts: &[Timeout]) -> Option<&Timeout> {
    let mut worst: Option<&Timeout> = None;
    for alert in alerts {
        match worst {
            Some(w) if w.level() >= alert.level() => {}
            _ => worst = Some(alert),
        }
    }
    worst
}

/// The disk alerts as a report, one line each.
pub fn report_disks(alerts: &[DiskFull]) -> String {
    let mut report = String::new();
    for alert in alerts {
        report.push_str(&alert.line());
        report.push('\n');
    }
    report
}

/// The timeouts as a report, one line each.
pub fn report_timeouts(alerts: &[Timeout]) -> String {
    let mut report = String::new();
    for alert in alerts {
        report.push_str(&alert.line());
        report.push('\n');
    }
    report
}
RS
fi
if [ ! -e /home/learner/lab/crates/outbox/src/lib.rs ]; then
  lib /home/learner/lab/crates/outbox
  cat > /home/learner/lab/crates/outbox/src/lib.rs <<'RS'
/// Something that delivers messages.
pub trait Notifier {
    /// Delivers one message.
    fn send(&mut self, message: &str);

    /// How many messages this notifier has delivered.
    fn sent(&self) -> usize;

    /// Delivers each message, in order.
    fn send_all(&mut self, messages: &[&str]) {
        for message in messages {
            self.send(message);
        }
    }
}

/// Keeps every message it is sent, for a test or a log.
pub struct Outbox {
    pub messages: Vec<String>,
}

/// Counts messages without keeping them.
pub struct Tally {
    pub count: usize,
}
RS
fi
