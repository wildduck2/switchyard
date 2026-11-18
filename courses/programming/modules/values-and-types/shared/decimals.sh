# the decimal-numbers lesson's programs, one package each in /home/learner/lab/values-and-types
@include mk.sh
mk /home/learner/lab/values-and-types/thermometer <<'RS'
fn main() {
    println!("Thermometer log");
    println!("06:00 {} C", -2,5);
    println!("12:00 {} C", .5);
    println!("18:00 {} C", 11.25);
    println!("Hottest ever: {} C", 56.7_i32);
}
RS
mk /home/learner/lab/values-and-types/earth_facts <<'RS'
fn main() {
    println!("Around the Equator: {} km", 40075.017_f32);
    println!("From the centre to the surface: {} km", 6371.0088_f32);
    println!("From the Sun: {} km", 149597870.7_f32);
}
RS
