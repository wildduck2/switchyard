import type { ComponentType } from "react"

import { ApiContainerLifecycle, CliPluginDispatch, ContextResolution, CredentialHelpers, LogStreamFrame, ManagedPluginAnatomy, MutualTls } from "./api-plugins"
import { AddSources, BuildCache, BuildFlow } from "./builds"
import { BuildInspection, BuildMounts, BuildxBuilders, Exporters, MultiStage } from "./buildkit"
import { BuildDrivers, CacheBackends, CrossCompile, ImagetoolsMerge, NamedContexts } from "./multi-platform"
import { BakeFiles } from "./bake"
import { CommitSnapshot, ImageAnatomy, PushPull } from "./images"
import { ComposeEnv, ComposeMerge, ComposeModel, StartupOrder } from "./compose"
import {
  ComposeAnchorMerge,
  ComposeBridgeFlow,
  ComposeIncludeExtends,
  ComposeLifecycle,
  ComposeMergeRules,
  ComposeProjectName,
  ComposeReplicas,
  ComposeSecretDelivery,
  ComposeWatchActions,
} from "./compose-in-depth"
import { DebugSidecar, ExitTriage, LogFlow, Metrics } from "./debugging"
import {
  AddressPools,
  DaemonDebugTools,
  DaemonReloadRestart,
  DaemonRestartContainers,
  DataRootMove,
  EngineUpgradePath,
  RegistryMirrorFlow,
} from "./engine-admin"
import {
  AirGapTransfer,
  HubTokenFlow,
  PullThroughCache,
  ReferrersGraph,
  RegistryMarkAndSweep,
  RegistryPushSequence,
  RegistryStorageLayout,
  RegistryTlsAuth,
} from "./registries"
import { DaemonSocket, SecretPaths, SecurityLayers } from "./security"
import { HealthStates, StopSignals, TagScheme } from "./production"
import { CapstoneArch, ReleaseFlow } from "./capstone"
import { EmbeddedDns, MultiNetwork, NetworkDrivers } from "./network"
import { DnsPath, ForwardChains, IpvlanModes, MacvlanLan, NetDebugLadder, PublishPath } from "./advanced-network"
import { CgroupTree, EngineChain, NamespaceViews, OciLayout, OverlayMount } from "./internals"
import { ImageMount, ImageStore, MountTypes, VolumeBackup, VolumeOptions, WritableLayer } from "./storage"
import { RollingUpdate, RoutingMesh, SwarmCluster } from "./swarm"
import { DeviceAccess, EntrypointAndCmd, EnvPrecedence, ResourceLimits, RestartPolicies } from "./run-config"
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
  "device-access": DeviceAccess,
  "image-anatomy": ImageAnatomy,
  "push-pull": PushPull,
  "commit-snapshot": CommitSnapshot,
  "build-flow": BuildFlow,
  "build-cache": BuildCache,
  "add-sources": AddSources,
  "buildx-builders": BuildxBuilders,
  "multi-stage": MultiStage,
  "build-mounts": BuildMounts,
  exporters: Exporters,
  "build-inspection": BuildInspection,
  "writable-layer": WritableLayer,
  "mount-types": MountTypes,
  "volume-backup": VolumeBackup,
  "image-store": ImageStore,
  "volume-options": VolumeOptions,
  "image-mount": ImageMount,
  "network-drivers": NetworkDrivers,
  "embedded-dns": EmbeddedDns,
  "multi-network": MultiNetwork,
  "compose-model": ComposeModel,
  "compose-env": ComposeEnv,
  "startup-order": StartupOrder,
  "compose-merge": ComposeMerge,
  "compose-merge-rules": ComposeMergeRules,
  "compose-include-extends": ComposeIncludeExtends,
  "compose-anchor-merge": ComposeAnchorMerge,
  "compose-secret-delivery": ComposeSecretDelivery,
  "compose-watch-actions": ComposeWatchActions,
  "compose-replicas": ComposeReplicas,
  "compose-lifecycle": ComposeLifecycle,
  "compose-project-name": ComposeProjectName,
  "compose-bridge-flow": ComposeBridgeFlow,
  "log-flow": LogFlow,
  "debug-sidecar": DebugSidecar,
  "exit-triage": ExitTriage,
  metrics: Metrics,
  "daemon-reload-restart": DaemonReloadRestart,
  "data-root-move": DataRootMove,
  "address-pools": AddressPools,
  "registry-mirror-flow": RegistryMirrorFlow,
  "daemon-restart-containers": DaemonRestartContainers,
  "daemon-debug-tools": DaemonDebugTools,
  "engine-upgrade-path": EngineUpgradePath,
  "credential-helpers": CredentialHelpers,
  "context-resolution": ContextResolution,
  "mutual-tls": MutualTls,
  "api-container-lifecycle": ApiContainerLifecycle,
  "log-stream-frame": LogStreamFrame,
  "cli-plugin-dispatch": CliPluginDispatch,
  "managed-plugin-anatomy": ManagedPluginAnatomy,
  "hub-token-flow": HubTokenFlow,
  "registry-storage-layout": RegistryStorageLayout,
  "registry-tls-auth": RegistryTlsAuth,
  "pull-through-cache": PullThroughCache,
  "registry-push-sequence": RegistryPushSequence,
  "registry-mark-and-sweep": RegistryMarkAndSweep,
  "referrers-graph": ReferrersGraph,
  "air-gap-transfer": AirGapTransfer,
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
  "cross-compile": CrossCompile,
  "cache-backends": CacheBackends,
  "imagetools-merge": ImagetoolsMerge,
  "build-drivers": BuildDrivers,
  "named-contexts": NamedContexts,
  "bake-files": BakeFiles,
}
