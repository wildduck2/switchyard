# the fn-traits lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/calls/src/lib.rs ]; then
  lib /home/learner/lab/crates/calls
  cat > /home/learner/lab/crates/calls/src/lib.rs <<'RS'
/// Calls `f` with each number from 0 up to, not including, `n`.
pub fn repeat<F: Fn(u32)>(n: u32, f: F) {
    for i in 0..n {
        f(i);
    }
}

/// The squares of the numbers from 0 up to, not including, `n`.
pub fn squares(n: u32) -> Vec<u32> {
    let mut out = Vec::new();
    repeat(n, |i| out.push(i * i));
    out
}

/// Calls `attempt` until it returns `Some`, at most `tries` times. Returns the value with the
/// number of calls it took, or `None` if every call returned `None`.
pub fn retry<T, F: Fn() -> Option<T>>(tries: u32, attempt: F) -> Option<(T, u32)> {
    for n in 1..=tries {
        if let Some(value) = attempt() {
            return Some((value, n));
        }
    }
    None
}

/// The first of `numbers` that is at least `min`, with its position, counting from 1.
pub fn first_at_least(numbers: &[u32], min: u32) -> Option<(u32, u32)> {
    let mut next = 0;
    retry(numbers.len() as u32, || {
        let n = numbers[next];
        next += 1;
        if n >= min { Some(n) } else { None }
    })
}

/// `value`, or what `make` returns when `value` is `None`. Calls `make` at most once.
pub fn or_make<T, F: Fn() -> T>(value: Option<T>, make: F) -> T {
    match value {
        Some(v) => v,
        None => make(),
    }
}

/// `name`, or `fallback` when `name` is `None`, without cloning `fallback`.
pub fn name_or(name: Option<String>, fallback: String) -> String {
    or_make(name, move || fallback)
}
RS
fi
if [ ! -e /home/learner/lab/crates/ops/src/lib.rs ]; then
  lib /home/learner/lab/crates/ops
  cat > /home/learner/lab/crates/ops/src/lib.rs <<'RS'
/// A function that applies `first`, then `second`: `compose(f, g)(x)` is `g(f(x))`.
pub fn compose<A, B>(first: A, second: B) -> impl Fn(i32) -> i32
where
    A: Fn(i32) -> i32,
    B: Fn(i32) -> i32,
{
    |x| second(first(x))
}

/// One step for each word of `spec` that is `+`, `-` or `*` followed by a number: `"+3"` adds 3,
/// `"*2"` multiplies by 2. Other words are skipped.
pub fn steps(spec: &str) -> Vec<impl Fn(i32) -> i32> {
    let mut steps = Vec::new();
    for word in spec.split_whitespace() {
        let mut chars = word.chars();
        let op = chars.next();
        let Ok(n) = chars.as_str().parse::<i32>() else {
            continue;
        };
        match op {
            Some('+') => steps.push(move |x| x + n),
            Some('-') => steps.push(move |x| x - n),
            Some('*') => steps.push(move |x| x * n),
            _ => {}
        }
    }
    steps
}

/// `x` put through the steps of `spec`, in order: `run("+3 *2", 1)` is 8.
pub fn run(spec: &str, x: i32) -> i32 {
    let mut value = x;
    for step in steps(spec) {
        value = step(value);
    }
    value
}
RS
fi
if [ ! -e /home/learner/lab/crates/rules/src/lib.rs ]; then
  lib /home/learner/lab/crates/rules
  cat > /home/learner/lab/crates/rules/src/lib.rs <<'RS'
/// Named checks on a piece of text.
pub struct Validator<F: Fn(&str) -> bool> {
    rules: Vec<(String, F)>,
}

impl<F: Fn(&str) -> bool> Validator<F> {
    /// A validator with no rules.
    pub fn new() -> Self {
        Validator { rules: Vec::new() }
    }

    /// Adds a rule named `name`: `check` returns `true` for text that passes it.
    pub fn add(&mut self, name: &str, check: F) {
        self.rules.push((name.to_string(), check));
    }

    /// The names of the rules that `text` fails, in the order they were added.
    pub fn failures(&self, text: &str) -> Vec<String> {
        let mut failed = Vec::new();
        for (name, check) in &self.rules {
            if !check(text) {
                failed.push(name.clone());
            }
        }
        failed
    }
}

/// The rules for a user name: "not empty", "short enough" (at most `max` characters) and
/// "no spaces".
pub fn username_rules(max: usize) -> Validator<impl Fn(&str) -> bool> {
    let mut rules = Validator::new();
    rules.add("not empty", |s: &str| !s.is_empty());
    rules.add("short enough", move |s: &str| s.chars().count() <= max);
    rules.add("no spaces", |s: &str| !s.contains(' '));
    rules
}
RS
fi
