# the tuples lesson's programs, one package each in /home/learner/lab/structs
@include mk.sh
mk /home/learner/lab/structs/departures <<'RS'
fn main() {
    // each departure is (destination, hour, minute)
    let departures = [("Leeds", 9, 5), ("York", 9, 40), ("Hull", 10, 15)];

    for (hour, minute, destination) in departures {
        println!("{hour}:{minute:02} {destination}");
    }
}
RS
mk /home/learner/lab/structs/steps <<'RS'
// the fewest steps, the most steps and the total steps of one week
fn week_summary(week: [u32; 7]) -> (u32, u32, u32) {
    todo!()
}

fn main() {
    let week = [4200, 8100, 6500, 12000, 3100, 9050, 7000];
    let (fewest, most, total) = week_summary(week);

    println!("fewest: {fewest}");
    println!("most: {most}");
    println!("total: {total}");
}
RS
