import type { ComponentType } from "react"

import { BuildCache, BuildFlow } from "./builds"
import { BuildMounts, BuildxBuilders, Exporters, MultiStage } from "./buildkit"
import { CommitSnapshot, ImageAnatomy, PushPull } from "./images"
import { ComposeEnv, ComposeMerge, ComposeModel, StartupOrder } from "./compose"
import { DebugSidecar, ExitTriage, LogFlow } from "./debugging"
import { DaemonSocket, SecretPaths, SecurityLayers } from "./security"
import { HealthStates, StopSignals, TagScheme } from "./production"
import { CapstoneArch, ReleaseFlow } from "./capstone"
import { EmbeddedDns, MultiNetwork, NetworkDrivers } from "./network"
import { DnsPath, ForwardChains, IpvlanModes, MacvlanLan, NetDebugLadder, PublishPath } from "./advanced-network"
import { CgroupTree, EngineChain, NamespaceViews, OciLayout, OverlayMount } from "./internals"
import { MountTypes, VolumeBackup, WritableLayer } from "./storage"
import { RollingUpdate, RoutingMesh, SwarmCluster } from "./swarm"
import { EntrypointAndCmd, EnvPrecedence, ResourceLimits, RestartPolicies } from "./run-config"
import { ClientDaemon, ContainerLifecycle, ContainerVsVm, DockerRunSteps, ImageLayers, ImageReference, LogsAndExec, PortPublishing } from "./docker-basics"

/** diagrams lessons can use with ```diagram <name> */
export const DIAGRAMS: Record<string, ComponentType<{ caption?: string }>> = {
  "container-vs-vm": ContainerVsVm,
  "client-daemon": ClientDaemon,
  "image-layers": ImageLayers,
  "image-reference": ImageReference,
  "docker-run-steps": DockerRunSteps,
  "container-lifecycle": ContainerLifecycle,
  "port-publishing": PortPublishing,
  "logs-and-exec": LogsAndExec,
  "entrypoint-and-cmd": EntrypointAndCmd,
  "env-precedence": EnvPrecedence,
  "restart-policies": RestartPolicies,
  "resource-limits": ResourceLimits,
  "image-anatomy": ImageAnatomy,
  "push-pull": PushPull,
  "commit-snapshot": CommitSnapshot,
  "build-flow": BuildFlow,
  "build-cache": BuildCache,
  "buildx-builders": BuildxBuilders,
  "multi-stage": MultiStage,
  "build-mounts": BuildMounts,
  exporters: Exporters,
  "writable-layer": WritableLayer,
  "mount-types": MountTypes,
  "volume-backup": VolumeBackup,
  "network-drivers": NetworkDrivers,
  "embedded-dns": EmbeddedDns,
  "multi-network": MultiNetwork,
  "compose-model": ComposeModel,
  "compose-env": ComposeEnv,
  "startup-order": StartupOrder,
  "compose-merge": ComposeMerge,
  "log-flow": LogFlow,
  "debug-sidecar": DebugSidecar,
  "exit-triage": ExitTriage,
  "security-layers": SecurityLayers,
  "daemon-socket": DaemonSocket,
  "secret-paths": SecretPaths,
  "health-states": HealthStates,
  "stop-signals": StopSignals,
  "tag-scheme": TagScheme,
  "capstone-arch": CapstoneArch,
  "release-flow": ReleaseFlow,
  "swarm-cluster": SwarmCluster,
  "routing-mesh": RoutingMesh,
  "rolling-update": RollingUpdate,
  "engine-chain": EngineChain,
  "oci-layout": OciLayout,
  "namespace-views": NamespaceViews,
  "cgroup-tree": CgroupTree,
  "overlay-mount": OverlayMount,
  "publish-path": PublishPath,
  "forward-chains": ForwardChains,
  "macvlan-lan": MacvlanLan,
  "ipvlan-modes": IpvlanModes,
  "dns-path": DnsPath,
  "net-debug-ladder": NetDebugLadder,
}
