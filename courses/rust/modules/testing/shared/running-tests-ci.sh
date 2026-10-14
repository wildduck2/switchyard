# the running-tests lesson's CI task: three packages in /home/learner/lab/ci for test.sh to run, and
# the script to finish, each made only when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/ci/passes/Cargo.toml ]; then
  lib /home/learner/lab/ci/passes
  cat > /home/learner/lab/ci/passes/src/lib.rs <<'RS'
//! Tests that pass when they're run the way the CI job runs them.

/// Doubles `n`.
pub fn double(n: u32) -> u32 {
    n * 2
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn doubles() {
        println!("printed by a passing test");
        assert_eq!(double(21), 42);
    }

    #[test]
    fn runs_on_one_thread() {
        let args: Vec<String> = std::env::args().collect();
        let one = args.iter().any(|a| a == "--test-threads=1")
            || args.windows(2).any(|w| w[0] == "--test-threads" && w[1] == "1");
        assert!(one, "the tests weren't run with --test-threads=1: {args:?}");
    }

    #[test]
    #[ignore = "slow"]
    fn doubles_a_thousand() {
        println!("printed by an ignored test");
        assert_eq!((0..1000).map(double).sum::<u32>(), 999_000);
    }
}
RS
fi
if [ ! -e /home/learner/lab/ci/ignored-fails/Cargo.toml ]; then
  lib /home/learner/lab/ci/ignored-fails
  cat > /home/learner/lab/ci/ignored-fails/src/lib.rs <<'RS'
//! A test that fails, though only when the ignored tests run too.

/// Halves `n`, rounding down.
pub fn half(n: u32) -> u32 {
    n / 2
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn halves() {
        assert_eq!(half(42), 21);
    }

    #[test]
    #[ignore = "slow"]
    fn rounds_up() {
        assert_eq!(half(7), 4);
    }
}
RS
fi
if [ ! -e /home/learner/lab/ci/lib-fails/Cargo.toml ]; then
  lib /home/learner/lab/ci/lib-fails
  mkdir -p /home/learner/lab/ci/lib-fails/tests
  cat > /home/learner/lab/ci/lib-fails/src/lib.rs <<'RS'
//! A unit test that fails, and an integration test that passes.

/// Triples `n`.
pub fn triple(n: u32) -> u32 {
    n * 3
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn triples() {
        assert_eq!(triple(2), 5);
    }
}
RS
  cat > /home/learner/lab/ci/lib-fails/tests/api.rs <<'RS'
#[test]
fn triples_from_outside() {
    assert_eq!(lib_fails::triple(3), 9);
}
RS
fi
if [ ! -e /home/learner/lab/ci/test.sh ]; then
  cat > /home/learner/lab/ci/test.sh <<'SH'
#!/bin/sh
# test.sh FOLDER: runs the tests of the package in FOLDER
cd "$1" || exit 1
cargo test
SH
  chmod +x /home/learner/lab/ci/test.sh
fi
