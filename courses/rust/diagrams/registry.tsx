import type { ComponentType } from "react"

import { AsyncStateMachine, PollAndWake } from "./async"
import { BorrowStack } from "./borrows"
import { FeatureUnification, VersionChoice } from "./cargo"
import { HashBuckets, Utf8Bytes, VecGrowth } from "./collections"
import { PoolConnections } from "./databases"
import { ArcMutex, ReleaseAcquire } from "./concurrency"
import { EnumLayout, PatternPlaces } from "./enums"
import { QuestionMarkChain } from "./errors"
import { Monomorphization } from "./generics"
import { IntegerRanges } from "./integers"
import { IteratorPipeline } from "./iterators"
import { PaddingLayout } from "./layout"
import { LongestRegions } from "./lifetimes"
import { ModuleFiles } from "./modules"
import { BoxList, CowLayout, RcCounts, RcCycle, WeakTree } from "./pointers"
import { ThreadPoolFlow } from "./pool"
import { BorrowTimeline, ReferenceLayout, SliceLayout, StringLayout, StringMove } from "./ownership"
import { BytesToTree } from "./parsing"
import { RequestPath } from "./service"
import { MethodReceivers, StructLayout } from "./structs"
import { TestTargets } from "./testing"
import { TokioRuntime } from "./tokio"
import { ToolchainMap } from "./toolchain"
import { TraitObjectLayout } from "./traits"
import { VarianceTable } from "./variance"

/**
 * The diagrams lessons can show with a ```diagram <name>``` block. Add a component here and
 * its name to names.json; the building blocks are in @switchyard/diagrams.
 */
export const DIAGRAMS: Record<string, ComponentType<{ caption?: string }>> = {
  "integer-ranges": IntegerRanges,
  "string-layout": StringLayout,
  "string-move": StringMove,
  "reference-layout": ReferenceLayout,
  "borrow-timeline": BorrowTimeline,
  "slice-layout": SliceLayout,
  "struct-layout": StructLayout,
  "method-receivers": MethodReceivers,
  "enum-layout": EnumLayout,
  "pattern-places": PatternPlaces,
  "module-files": ModuleFiles,
  "vec-growth": VecGrowth,
  "utf8-bytes": Utf8Bytes,
  "hash-buckets": HashBuckets,
  "question-mark-chain": QuestionMarkChain,
  monomorphization: Monomorphization,
  "longest-regions": LongestRegions,
  "iterator-pipeline": IteratorPipeline,
  "box-list": BoxList,
  "rc-counts": RcCounts,
  "rc-cycle": RcCycle,
  "weak-tree": WeakTree,
  "cow-layout": CowLayout,
  "trait-object-layout": TraitObjectLayout,
  "toolchain-map": ToolchainMap,
  "test-targets": TestTargets,
  "version-choice": VersionChoice,
  "feature-unification": FeatureUnification,
  "arc-mutex": ArcMutex,
  "release-acquire": ReleaseAcquire,
  "poll-and-wake": PollAndWake,
  "async-state-machine": AsyncStateMachine,
  "tokio-runtime": TokioRuntime,
  "thread-pool": ThreadPoolFlow,
  "padding-layout": PaddingLayout,
  "variance-table": VarianceTable,
  "borrow-stack": BorrowStack,
  "pool-connections": PoolConnections,
  "bytes-to-tree": BytesToTree,
  "request-path": RequestPath,
}
