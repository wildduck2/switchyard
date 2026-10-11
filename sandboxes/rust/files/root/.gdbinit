# A container cannot switch off address space randomization (its seccomp filter refuses the
# personality call): leave it on, rather than warn on every run
set disable-randomization off
