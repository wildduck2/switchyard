# the Designing conditions lesson's programs, one package each in /home/learner/lab/decisions
@include mk.sh
mk /home/learner/lab/decisions/free_delivery <<'RS'
fn main() {
    let total = 80;
    let is_member = false;
    let is_bulky = true;

    if total >= 50 || is_member && !is_bulky {
        println!("free delivery");
    } else {
        println!("delivery costs 5");
    }
}
RS
mk /home/learner/lab/decisions/shop_hours <<'RS'
fn main() {
    let is_sunday = true;
    let is_holiday = false;

    if !(!is_sunday && !is_holiday) == true {
        println!("closed today");
    } else {
        println!("open from 9 to 6");
    }
}
RS
