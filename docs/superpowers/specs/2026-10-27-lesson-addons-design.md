# Lesson add-ons: what a lesson needs, installed when the learner reaches it

- **Date:** 2026-10-27
- **Status:** the owner said "clean it and go"; the calls below are the author's
- **Changes:** [Add-ons](./2026-10-12-sandbox-addons-design.md) §5 (what the learner has on) and §7 (the site), whose switches, question and preference go

## Goal

The sandbox is Ubuntu, and nothing else, until a lesson needs more. A lesson names the add-ons it
uses, and reaching the lesson installs them: no question, no switch, no setting. The snapshots and
the add-ons' download caches keep it quick, and a learner who never takes the Docker course never
gets Docker.

The owner, in conversation: tools "get installed when I reach them in the course", which is
"easy for new starters", "small and cached"; "remove the options, they get installed
automatically"; the base is "Ubuntu fully as Linux, the add-ons are per lesson"; and "clean this
in all courses and remove the bloat".

## What changes for the learner

- **Opening a lesson installs what it needs.** A stopped sandbox starts from the snapshot with the
  lesson's add-ons in it. A running one gets them live, while a line over the lesson says so.
- **Nothing is removed while the learner works.** A lesson that needs less than the sandbox has
  leaves the rest alone: removing Docker would throw away the learner's images, and installing it
  again would take minutes.
- **Recreate starts fresh with what the lesson on screen needs**, and nothing more, from the
  snapshot. It is the one way back to plain Ubuntu, and it says so.
- **The sandbox page lists the add-ons that are installed**, with their versions, and streams the
  install while one runs. It has no switches.
- **An install that fails** shows its first line and "Try again" over the lesson, as now.

## What the code does

- **Site.**
  - The gate sends the lesson's whole requirement, add-ons included, to `sandbox.ensure`. It asks
    nothing about add-ons, and asks about the rest only before throwing work away (more memory, a
    recreate) or adding nodes, as now.
  - The gate's add-on question, its checkbox, `addon-pref.ts` and its storage key, the add-ons
    panel's switches, and `runner.setAddons` go. `addonQuestion` and `machineReq` go with them.
  - The panel becomes a read-only list in the machine card: an add-on's title and version, or its
    install's state.
  - `sandbox.ensure` may now carry a live install, so its timeout becomes an hour, as the add-on
    request's was.
- **Runner.**
  - A recreate puts the wanted set back to the last request's add-ons before it starts. The last
    request keeps its add-ons for that.
  - The `addons` message stays: verify sets each lesson's add-ons exactly with it, and puts the
    learner's back at the end. No page sends it any more.
- **The dock.** Its toolbar no longer spills past the edge at its default width: Reset becomes an
  icon with a tooltip, as Recreate and Clear already are.
- **Courses.** A level names only what it adds to the one above it, because add-ons add up down the
  levels. Module lists that repeat the course's add-ons lose the repeats. The SQL course is left
  to its own session, which is writing it now.

## Not in this change

- **Splitting the big add-ons by module**, such as the Docker course's tools into supply chain, CI
  and Kubernetes sets. Each split has to be verified against the lessons it serves, in a node, and
  the node is in use by the SQL course's session. It is the next step, after this change is merged.
- The Linux course, which comes after both.

## Testing

- Web: `needFor` and `addonNeed` unchanged; the gate's request carries the add-ons; the list's
  lines; the dock header at 460 px wide in a screenshot against a stand-in runner.
- Runner, on the fake engine: a recreate after a lesson with Rust, with Docker on as well, starts
  with Rust alone; a recreate after a request without add-ons starts with none.
- `bun run test` and `bun run typecheck` across the workspace, and `biome check`.
