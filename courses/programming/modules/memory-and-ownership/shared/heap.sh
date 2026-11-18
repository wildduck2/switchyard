# the stack-and-heap lesson's programs, one package each in /home/learner/lab/memory-and-ownership
@include mk.sh
mk /home/learner/lab/memory-and-ownership/shopping_list <<'RS'
fn main() {
    // the list starts with two items and has to grow
    let mut list = ["milk", "eggs"];
    list.push("bread");
    list.push("apples");
    println!("{} items:", list.len());
    for item in list {
        println!("- {item}");
    }
}
RS
mk /home/learner/lab/memory-and-ownership/hourly_readings <<'RS'
fn main() {
    // one temperature reading for every hour of a day: always 24 of them
    let mut readings = Vec::new();
    let mut capacity = readings.capacity();
    let mut grew = 0;
    for hour in 0..24 {
        readings.push(12 + hour / 2);
        if readings.capacity() != capacity {
            grew += 1;
            capacity = readings.capacity();
        }
    }
    println!("{} readings, capacity {}", readings.len(), readings.capacity());
    println!("the list grew {grew} times");
}
RS
