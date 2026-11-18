# netsim feasibility spike — findings

**Date:** 2026-11-12
**Gate for:** the System Design course plan (Task 1).

## Result: NETSIM_BACKEND = netem

Run on a fresh runner node (profile linux, addon docker, Docker 29.6.2, shared VM kernel).

- **netem works** inside a container launched with `--cap-add NET_ADMIN`:
  `tc qdisc add dev lo root netem delay 100ms` succeeds and `tc qdisc show` reports
  `qdisc netem ... delay 100ms`. So `sch_netem` is available in the VM kernel and loads on demand.
- **iptables works** inside a `--cap-add NET_ADMIN` container: an `OUTPUT ... -j DROP` rule installs.
- **Docker pulls work** from the node (alpine pulled fine).

The Rust TCP-proxy fallback is NOT needed.

## The load-bearing design fact

The runner execs commands in the node as the **learner**, who has **no capabilities**
(`CapEff: 0000000000000000`). So `tc`/`iptables` in the node's own root netns are refused
("Operation not permitted"). Network shaping must run **inside the learner's cluster
containers**, which get NET_ADMIN via `--cap-add NET_ADMIN` at `docker run`. Therefore:

- Every lab whose cluster will be shaped launches its containers with `--cap-add NET_ADMIN`.
- `netsim` shapes a link by `docker exec`ing `tc`/`iptables` **inside** the named containers,
  not on the node.

## Note

The first full spike hung ~20 min — cumulative image pulls + repeated `apk add` across several
containers, not netem. Keep node-side tests lean; pin and pre-pull images (Task 5).
