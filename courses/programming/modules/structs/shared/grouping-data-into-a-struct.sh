# the grouping-data-into-a-struct lesson's programs, one package each in /home/learner/lab/structs
@include mk.sh
mk /home/learner/lab/structs/recipe <<'RS'
struct Recipe {
    name: String,
    serves: u32,
    minutes: u32,
}

fn main() {
    let soup = Recipe {
        name: "Tomato soup",
        serves: 4,
    };

    println!("{} for {} people takes {} minutes", soup.name, soup.serves, soup.minutes);
    println!("{:#?}", soup);
}
RS
mk /home/learner/lab/structs/weather <<'RS'
// write the Reading struct here

fn main() {
    let today = Reading {
        city: String::from("Oslo"),
        celsius: -3.5,
        rain_mm: 2,
    };
    let tomorrow = Reading {
        city: String::from("Oslo"),
        celsius: 1.5,
        rain_mm: 0,
    };

    println!("{}: {} C, {} mm of rain", today.city, today.celsius, today.rain_mm);
    println!("{}: {} C, {} mm of rain", tomorrow.city, tomorrow.celsius, tomorrow.rain_mm);
    println!("{:?}", today);
}
RS
