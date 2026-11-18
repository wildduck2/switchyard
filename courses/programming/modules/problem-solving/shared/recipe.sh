# the design-recipe lesson's packages, in /home/learner/lab/problem-solving
@include lib.sh
if [ ! -e /home/learner/lab/problem-solving/fitness/src/lib.rs ]; then
  lib /home/learner/lab/problem-solving/fitness
  cat > /home/learner/lab/problem-solving/fitness/src/lib.rs <<'RS'
// A fitness tracker gives points for each day's activity:
//   a walk: 1 point for every 10 whole minutes;
//   a run: 1 point for every 10 whole minutes, and 2 more for each kilometre;
//   a swim: 1 point for every 4 whole lengths of the pool;
//   a rest day: no points.

// Step 1, the data: one day's activity.
#[derive(Debug)]
pub enum Activity {
    Walk { minutes: u32 },
    Run { minutes: u32, km: u32 },
    Swim { lengths: u32 },
    Rest,
}

// The points one day's activity earns, by the tracker's rule above.
pub fn points(activity: &Activity) -> u32 {
    todo!("the points for {activity:?}")
}

// The points a week of activities earns: each day's points added up. An empty
// week earns 0.
pub fn week_points(week: &[Activity]) -> u32 {
    todo!("the points for {} days", week.len())
}

// How many days of `week` were active: every day that was not a rest day.
pub fn active_days(week: &[Activity]) -> u32 {
    todo!("the active days in {} days", week.len())
}
RS
fi
if [ ! -e /home/learner/lab/problem-solving/traffic_light/src/lib.rs ]; then
  lib /home/learner/lab/problem-solving/traffic_light
  cat > /home/learner/lab/problem-solving/traffic_light/src/lib.rs <<'RS'
// A traffic light in the UK shows red, then red and amber together, then
// green, then amber, and then red again, round and round.
RS
fi
