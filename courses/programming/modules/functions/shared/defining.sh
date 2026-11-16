# the defining-functions lesson's programs, one package each in /home/learner/lab/functions
@include mk.sh
mk /home/learner/lab/functions/ticket <<'RS'
fn main() {
    print_border();
    println!("Return ticket");
    println!("Riverside to Hilltop");
    print_bordr();
    println!("Adult      12.40");
    print_border;
}

fn print_border() {
    println!("+------------------+");
}
RS
mk /home/learner/lab/functions/labels <<'RS'
fn main() {
    println!("Parcel 1 of 2");
    println!("From: Corner Shop");
    println!("12 Station Road");
    println!("Hilltop");
    println!("Parcel 2 of 2");
    println!("From: Corner Shop");
    println!("12 Station Road");
    println!("Hilltop");
}
RS
