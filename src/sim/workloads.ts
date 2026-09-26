import type { Workload, WorkloadId } from "./types"

/**
 * Per-request profiles. Numbers are ballpark figures for a typical service:
 * edit them or add your own and they show up in the Workload picker.
 */
export const WORKLOADS: Record<WorkloadId, Workload> = {
  api: {
    id: "api",
    name: "JSON API",
    cpu: 8,
    io: 25,
    mem: 2,
    base: 140,
    max: 1500,
    workers: 64,
    hint: "8 ms CPU · 25 ms DB · 2 MiB per request · 64 workers",
  },
  auth: {
    id: "auth",
    name: "Auth, bcrypt hashing",
    cpu: 90,
    io: 5,
    mem: 1,
    base: 120,
    max: 150,
    workers: 8,
    hint: "90 ms CPU · 1 MiB per request · 8 workers",
  },
  image: {
    id: "image",
    name: "Image resize",
    cpu: 120,
    io: 40,
    mem: 48,
    base: 180,
    max: 120,
    workers: 8,
    hint: "120 ms CPU · 40 ms fetch · 48 MiB per request · 8 workers",
  },
  pdf: {
    id: "pdf",
    name: "PDF export",
    cpu: 300,
    io: 60,
    mem: 96,
    base: 220,
    max: 40,
    workers: 4,
    hint: "300 ms CPU · 60 ms DB · 96 MiB per request · 4 workers",
  },
}
