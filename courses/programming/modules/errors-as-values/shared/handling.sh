# the handling-a-result lesson's packages, one each in /home/learner/lab/errors-as-values
@include mk.sh
mk /home/learner/lab/errors-as-values/averages <<'RS'
fn main() {
    // hourly readings from a weather station; a broken sensor sends text that is not a number
    let readings = ["14", "15", "n/a", "17", "", "18"];
    let mut total = 0;
    let mut count = 0;

    for text in readings {
        let degrees = text.parse::<i32>().unwrap();
        total += degrees;
        count += 1;
    }

    println!("average of {count} readings: {}", total / count);
}
RS
mk /home/learner/lab/errors-as-values/timer <<'RS'
fn main() {
    // each step of a recipe and its minutes, as written on the card; a step whose minutes are
    // missing or are not a number takes the usual 5 minutes
    let steps = [
        ("boil the water", "8"),
        ("cook the pasta", "11"),
        ("make the sauce", ""),
        ("stir in the cheese", "a few"),
    ];

    for (step, minutes) in steps {
        let minutes = minutes.parse::<u32>().unwrap();
        println!("{step}: {minutes} minutes");
    }
}
RS
