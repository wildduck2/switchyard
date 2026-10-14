# the lesson's project, made once: main.rs has an error, shapes.rs is not formatted
if [ ! -e /home/learner/lab/editor_tour/Cargo.toml ]; then
  mkdir -p /home/learner/lab
  cd /home/learner/lab && cargo new -q editor_tour
  cat > /home/learner/lab/editor_tour/src/main.rs <<'RS'
mod shapes;

fn main() {
    let width = 30;
    let height = 50;
    let total = shapes::calc(width, height);
    println!("The area is {total} square pixels.");

    let visits = 0;
    visits += 1;
    println!("Visits: {visits}");
}
RS
  cat > /home/learner/lab/editor_tour/src/shapes.rs <<'RS'
/// The area of a rectangle `w` wide and `h` high.
pub fn calc(w:u32,h:u32)->u32{
w*h }
RS
  cd /home/learner/lab/editor_tour && cargo generate-lockfile --offline -q
fi
