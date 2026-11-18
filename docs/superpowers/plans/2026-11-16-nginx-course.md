# nginx Course Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship `courses/nginx`, a master-class course on nginx 1.31 mainline with a comparison thread through Apache
httpd, HAProxy, Caddy, Traefik, Envoy, the forks and the cloud load balancers: 46 modules in 9 parts, every docs page
and directive mapped to a module, on the `linux` profile with nginx running on the node.

**Architecture:** Phase A (the lead with three agents): the spec, the course skeleton (head, outline merger, check
script, writer brief), the nginx icon in kit and web, the add-ons (`nginx`, `nginx-apps`, `nginx-compare`, the
`linux-services` guard), the coverage map and tool with a per-module owned list. Phase B: writing agents, at most 3
at a time, one module each, reading only files and the web. Phase C (the lead, per module): merge the outline, kit
check, coverage check and lint, read for the brief's rules, fix, commit. Phase D (the Arch agent): build the add-ons,
capture every console block, fix the prose the output contradicts, smoke every task, whole-course verify, publish, PR.

**Tech Stack:** nginx 1.31.8 from nginx.org's mainline packages and its module packages (njs 1.0, otel, acme,
image-filter, xslt, geoip), Pebble, Python 3 back ends, PHP-FPM, uWSGI, grpcio, Apache httpd 2.4.66, HAProxy 3.2,
Caddy 2.11.9, Traefik 3.7.19, Envoy 1.40.2, Angie, Bun and the kit compiler, Ubuntu 26.04 nodes.

**Spec:** `docs/superpowers/specs/2026-11-16-nginx-course-design.md`. Research with URLs:
`courses/nginx/.outline/research-*.md`. Helpers: `courses/nginx/.helpers/` (agent-brief.md, course-head.yaml,
merge-outline.py, check-set.sh, owned/<module>.md). All of `.outline/` and `.helpers/` stay untracked.

## Global Constraints

- Work only in `.claude/worktrees/nginx-course` on `feat/nginx-course` (no upstream; push with
  `git push -u origin feat/nginx-course`). Never touch the main checkout, `.claude/worktrees/lesson-addons` (the Arch
  agent's Kafka work), the runner on :4839, or any container.
- At most 3 agents at once. Agents never run Docker, git, package managers, nginx or bun (the coverage agent runs bun
  for its own tool only). Agents write only their own paths.
- One commit per module or piece, by the lead, listing paths; no Claude attribution; never stage
  `*.sync-conflict-*`; never bare `git stash`; `git commit -F` with a message file.
- The compiler refuses unknown keys; the brief's task and check rules hold for every module.
- `status: draft` until the Arch agent's verify is green.

## Review Focus

1. **A reload races its check.** `nginx -s reload` returns before the new workers serve. Every check after a reload
   polls with a bound. The lead greps each module for a check right after `-s reload` with no wait.
2. **A lesson leaves something running or configured.** After the reset: only nginx with the stock configuration,
   nothing nlab started, an empty cache and logs. Pinned in the `nginx` add-on's reset.
3. **A self-matching kill.** No reset, setup or check kills by a pattern in its own text; the hook is not named
   `nginx`. The lint and `addon-selfmatch.py` (in the Kafka helpers) check it.
4. **Module packages not loaded.** A lesson using njs, otel, acme, image-filter, xslt or geoip adds `load_module`;
   the lead greps for `js_`, `otel_`, `acme_`, `image_filter`, `xslt_`, `geoip_` without it.
5. **linux-services beside nginx.** Both install nginx; the guards refuse either way.

---

### Task 1: Skeleton, icon, brief (lead)
- [x] Spec, research notes, course head, outline merger, check script, writer brief.
- [x] `nginx` in `CourseIcon` (kit types, compiler ICONS and its test) and in the web app's `course-icon.tsx` and test.
- [ ] Commit with module 1 (the icon test reads `courses/*/course.yaml`).

### Task 2: Add-ons (agent, lead reviews)
- [ ] `nginx`, `nginx-apps`, `nginx-compare`, the `linux-services` guard, per the brief's lab contract.
- [ ] Lead: parse each with kit's `parseAddon`, run `addon-selfmatch.py`, read every script; the runner's addon
  tests pass. Commit. The Arch agent builds and proves them first in Phase D.

### Task 3: Coverage (agent, lead reviews)
- [ ] `coverage.md` (pages, directives, products, owner per module), `tools/coverage.ts` with tests,
  `tools/pages.txt`, `tools/directives.txt`, `.helpers/owned/<module>.md`. Commit.

### Tasks 4-49: Modules 1-46 (one writer each, at most 3 at a time, in module order)
For each module M:
- [ ] Writer: brief + spec scope line + `.helpers/owned/M.md`; writes `modules/M/` and `.outline/M.yaml`.
- [ ] Lead: `python3 -I courses/nginx/.helpers/merge-outline.py`; `NROOT=<scratch> sh courses/nginx/.helpers/check-set.sh M`
  prints OK; `cd courses/nginx && bun tools/coverage.ts check M` and `lint M` exit 0 (or each finding answered);
  grep for Review Focus 1 and 4; read one lesson and the exam in full; fix.
- [ ] Commit `courses/nginx/course.yaml courses/nginx/modules/M` (plus coverage.md owner updates).

### Task 50: Hand-off to the Arch agent
- [ ] Every coverage row owned; every module committed; ledger and a hand-off note listing open capture notes per
  module, the unverified add-on assumptions, and the Phase D steps.

### Phase D (the Arch agent)
- Build a node with the add-ons; prove the reset (sh -c, state cleared) and the guards; capture each module's
  console blocks; reconcile prose; smoke lessons and exams; whole-course `bun run verify nginx` and `--negative`;
  `status: published`; push and PR (the user approves first).
