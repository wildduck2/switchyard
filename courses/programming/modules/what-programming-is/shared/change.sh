# the last lesson's projects in /home/learner/lab/what-programming-is: a postcard to change and three
# programs with mistakes to fix; a project that is already there is kept as it is
@include mk.sh
mk /home/learner/lab/what-programming-is/postcard <<'RS'
fn main() {
    println!("Hello, world!");
}
RS
mk /home/learner/lab/what-programming-is/weather_report <<'RS'
fn main() {
    println!("Weather for the week");
    println!("Monday: sunny")
    println!("Tuesday: cloudy");
    println!("Wednesday: rain");
}
RS
mk /home/learner/lab/what-programming-is/pancakes <<'RS'
fn main() {
    println!("Pancakes for four");
    println!("200 g flour);
    println!("2 eggs");
    println!("300 ml milk");
}
RS
mk /home/learner/lab/what-programming-is/train_times <<'RS'
fn main() {
    println!("Trains from platform 1");
    printline!("08:20 to Bristol");
    println!("10:45 to Bath");
RS
