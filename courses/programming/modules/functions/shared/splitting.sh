# the breaking-a-program-into-functions lesson's programs, one package each in /home/learner/lab/functions
@include mk.sh
mk /home/learner/lab/functions/grades <<'RS'
fn main() {
    let maths = 93;
    let maths_grade = if maths >= 90 {
        'A'
    } else if maths >= 80 {
        'B'
    } else if maths >= 70 {
        'C'
    } else if maths >= 60 {
        'D'
    } else {
        'F'
    };
    println!("Maths: {} ({})", maths, maths_grade);

    let science = 78;
    let science_grade = if science >= 90 {
        'A'
    } else if science >= 80 {
        'B'
    } else if science >= 70 {
        'C'
    } else if science >= 60 {
        'D'
    } else {
        'F'
    };
    println!("Science: {} ({})", science, science_grade);

    let history = 61;
    let history_grade = if history >= 90 {
        'A'
    } else if history >= 80 {
        'B'
    } else if science >= 70 {
        'C'
    } else if history >= 60 {
        'D'
    } else {
        'F'
    };
    println!("History: {} ({})", history, history_grade);
}
RS
mk /home/learner/lab/functions/bill <<'RS'
fn main() {
    let previous_reading = 10250;
    let current_reading = 10530;
    let days = 30;

    // the meter counts units of electricity
    let units = current_reading - previous_reading;

    // the first 100 units cost 15 cents each, and every unit after that 20 cents
    let energy = if units <= 100 {
        units * 15
    } else {
        100 * 15 + (units - 100) * 20
    };

    // 25 cents for every day of the bill, however much is used
    let standing = days * 25;

    println!("Units used: {}", units);
    println!("Energy: {} cents", energy);
    println!("Standing charge: {} cents", standing);
    println!("Total: {} cents", energy + standing);
}
RS
