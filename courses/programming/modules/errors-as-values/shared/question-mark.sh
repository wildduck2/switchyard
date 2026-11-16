# the question-mark lesson's packages, one each in /home/learner/lab/errors-as-values
@include mk.sh
@include lib.sh
mk /home/learner/lab/errors-as-values/timetable <<'RS'
use std::num::ParseIntError;

// minutes since midnight for a time written as hours and minutes, such as "07" and "45"
fn minutes_of_day(hours: &str, minutes: &str) -> Result<u32, ParseIntError> {
    let hours = match hours.parse::<u32>() {
        Ok(number) => number,
        Err(error) => return Err(error),
    };
    let minutes = match minutes.parse::<u32>() {
        Ok(number) => number,
        Err(error) => return Err(error),
    };
    Ok(hours * 60 + minutes)
}

// how many minutes a train takes, from its departure to its arrival on the same day
fn journey_minutes(depart: (&str, &str), arrive: (&str, &str)) -> Result<u32, ParseIntError> {
    let start = match minutes_of_day(depart.0, depart.1) {
        Ok(number) => number,
        Err(error) => return Err(error),
    };
    let end = match minutes_of_day(arrive.0, arrive.1) {
        Ok(number) => number,
        Err(error) => return Err(error),
    };
    Ok(end - start)
}

fn main() {
    // each train's departure and arrival, as hours and minutes; one was typed wrong
    let trains = [
        (("07", "45"), ("09", "10")),
        (("12", "05"), ("13", "x0")),
        (("18", "30"), ("21", "00")),
    ];

    for (depart, arrive) in trains {
        let route = format!("{}:{} to {}:{}", depart.0, depart.1, arrive.0, arrive.1);
        match journey_minutes(depart, arrive) {
            Ok(minutes) => println!("{route} takes {minutes} minutes"),
            Err(error) => println!("{route}: the timetable has a bad time ({error})"),
        }
    }
}
RS
if [ ! -e /home/learner/lab/errors-as-values/playlist/src/lib.rs ]; then
  lib /home/learner/lab/errors-as-values/playlist
  cat > /home/learner/lab/errors-as-values/playlist/src/lib.rs <<'RS'
use std::num::ParseIntError;

// the length in seconds of one track, written as minutes and seconds, such as "3" and "25"
pub fn track_seconds(minutes: &str, seconds: &str) -> Result<u32, ParseIntError> {
    todo!("parse both, and give back the length in seconds")
}

// the length in seconds of a whole playlist: every track's length, added up; the first track
// whose length is not a number makes it fail with that track's error
pub fn playlist_seconds(tracks: &[(&str, &str)]) -> Result<u32, ParseIntError> {
    todo!("add up track_seconds for every track")
}
RS
fi
