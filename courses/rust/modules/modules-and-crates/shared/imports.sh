# the use-and-re-exports lesson's packages, one each in /home/learner/lab/crates
@include mk.sh
if [ ! -e /home/learner/lab/crates/geometry/Cargo.toml ]; then
  mk /home/learner/lab/crates/geometry <<'RS'
fn main() {
    println!("circle area {:.2}", geometry::shapes::circle::area(1.5));
    println!(
        "circle circumference {:.2}",
        geometry::shapes::circle::circumference(1.5)
    );
    println!("square area {:.2}", geometry::shapes::square::area(3.0));
    println!(
        "square perimeter {:.2}",
        geometry::shapes::square::perimeter(3.0)
    );
}
RS
  cat > /home/learner/lab/crates/geometry/src/lib.rs <<'RS'
pub mod shapes {
    pub mod circle {
        pub fn area(r: f64) -> f64 {
            std::f64::consts::PI * r * r
        }

        pub fn circumference(r: f64) -> f64 {
            2.0 * std::f64::consts::PI * r
        }
    }

    pub mod square {
        pub fn area(side: f64) -> f64 {
            side * side
        }

        pub fn perimeter(side: f64) -> f64 {
            4.0 * side
        }
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/measure/Cargo.toml ]; then
  mk /home/learner/lab/crates/measure <<'RS'
use measure::imperial::*;
use measure::metric::*;

fn main() {
    let track = Length { meters: 400.0 };
    let in_feet = from_metric(&track);
    println!("{}", describe(&track));
    println!("{}", describe(&in_feet));
}
RS
  cat > /home/learner/lab/crates/measure/src/lib.rs <<'RS'
pub mod metric {
    pub struct Length {
        pub meters: f64,
    }

    pub fn describe(length: &Length) -> String {
        format!("{:.1} m", length.meters)
    }
}

pub mod imperial {
    pub struct Length {
        pub feet: f64,
    }

    pub fn describe(length: &Length) -> String {
        format!("{:.1} ft", length.feet)
    }

    pub fn from_metric(length: &super::metric::Length) -> Length {
        Length {
            feet: length.meters * 3.28084,
        }
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/recipes/Cargo.toml ]; then
  mk /home/learner/lab/crates/recipes <<'RS'
fn main() {
    let bread = recipes::Ingredient {
        name: String::from("bread"),
    };
    println!("{}", recipes::bake(&bread, 30));
}
RS
  cat > /home/learner/lab/crates/recipes/src/lib.rs <<'RS'
mod internal {
    pub mod oven {
        pub fn bake(item: &crate::pantry::Ingredient, minutes: u32) -> String {
            format!("{} baked for {minutes} minutes", item.name)
        }
    }
}

pub mod pantry {
    pub struct Ingredient {
        pub name: String,
    }
}
RS
fi
