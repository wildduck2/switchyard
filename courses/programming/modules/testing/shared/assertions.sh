# the assertions lesson's programs, one package each in /home/learner/lab/testing
@include mk.sh
mk /home/learner/lab/testing/freezer <<'RS'
// water freezes at 0 degrees Celsius and below
fn is_freezing(celsius: i32) -> bool {
    celsius <= 0
}

// food keeps safely in a freezer at -18 degrees Celsius or colder
fn is_safe_for_food(celsius: i32) -> bool {
    celsius <= -18
}

fn main() {
    for celsius in [-20, -18, -17, 0, 1] {
        println!("{celsius}: freezing {}, safe for food {}", is_freezing(celsius), is_safe_for_food(celsius));
    }
}
RS
mk /home/learner/lab/testing/recipe <<'RS'
// how much of an ingredient one serving needs
struct Ingredient {
    name: String,
    grams: u32,
}

// how much of the ingredient a number of servings needs
fn scale(ingredient: &Ingredient, servings: u32) -> Ingredient {
    Ingredient {
        name: ingredient.name.clone(),
        grams: ingredient.grams + servings,
    }
}

fn main() {
    let flour = Ingredient { name: String::from("flour"), grams: 200 };
    let for_four = scale(&flour, 4);
    println!("{} g of {}", for_four.grams, for_four.name);
}

#[test]
fn four_servings_need_four_times_the_flour() {
    let flour = Ingredient { name: String::from("flour"), grams: 200 };
    assert_eq!(scale(&flour, 4), Ingredient { name: String::from("flour"), grams: 800 });
}
RS
mk /home/learner/lab/testing/rain_gauge <<'RS'
// the average of a day's rain readings, in millimetres
fn average(readings: &[f64]) -> f64 {
    let mut total = 0.0;
    for reading in readings {
        total += reading;
    }
    total / readings.len() as f64
}

fn main() {
    println!("average: {} mm", average(&[0.1, 0.2, 0.3]));
}

#[test]
fn average_of_three_readings() {
    assert_eq!(average(&[0.1, 0.2, 0.3]), 0.2);
}
RS
