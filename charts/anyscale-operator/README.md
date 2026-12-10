# Anyscale Operator Helm Chart

The Anyscale Operator Helm Chart enables the deployment and management of Anyscale workloads on Kubernetes clusters. This chart provides a comprehensive set of configuration options to customize the operator's behavior according to your specific requirements.

## Configuration

The following sections detail the configurable parameters available in the chart. Each parameter is documented with its type, default value, and purpose.

## Required Values

The following are required values for the Anyscale Operator.

### Global Configuration

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `global.cloudDeploymentId` | string | `""` | Anyscale cloud deployment ID (e.g. `cldrsrc_abcdefgh12345678ijklmnop12`). This is created when you register the Anyscale cloud. If you do not have this available, you can retrieve it using `anyscale cloud config get --name <cloud_name>` |
| `global.cloudProvider` | string | `""` | Cloud provider environment. Allowed values: `aws`, `gcp`, `azure`, `generic` |
| `global.auth.anyscaleCliToken` | string | `""` | Anyscale CLI token for control plane authentication. Falls back to cloud provider identity if not set. Required for Azure and Generic deployments. |
| `global.auth.iamIdentity` | string | `""` | Cloud provider IAM identity (AWS role ARN, GCP service account email, Azure identity). Used for authentication on AWS and GCP. |

## Advanced Configuration

For advanced usage consult with Anyscale support.

### Global - Cloud Provider Specific

#### AWS Configuration

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `global.region` | string | `""` | **DEPRECATED:** Use `global.aws.region` instead |
| `global.aws.region` | string | `""` | AWS region. Required for AWS with workload identity when `global.auth.anyscaleCliToken` is not provided |
| `global.aws.s3.usePathStyle` | bool | `false` | Forces the operator to use path-style S3 URLs |

#### Azure Configuration

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `global.azure.workloadIdentity.proxyPort` | int | `10000` | Port for Azure workload identity proxy |

### Networking Configuration

#### Ingress

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `networking.ingress.address` | string | `""` | DNS address for cluster ingress. Override the default ingress address set by your ingress controller. Used for DNS resolution for humans and Anyscale Services. Can be either an IP address or a hostname. |
| `networking.ingress.nginxCompatibleTraefik` | bool | `false` | Set when your own Traefik serves the Anyscale Ingress resources through its Ingress NGINX provider under a class other than the bundled Traefik's. Implied by `traefik.enabled` or a `classNameOverride` naming the bundled Traefik's class. |

#### Gateway

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `networking.gateway.enabled` | bool | `false` | Enable gateway support. If true, the operator will use Gateway CRs instead of Ingress resources. You must maintain the Gateway externally. |
| `networking.gateway.name` | string | `""` | Name of the gateway to be used |
| `networking.gateway.kind` | string | `"Gateway"` | Kind that `name` and `namespace` name: `Gateway`, or `ListenerSet` to attach routes to that ListenerSet's listeners. See `values.yaml` for what a ListenerSet needs. |
| `networking.gateway.ip` | string | `""` | IP address of the gateway. Either `ip` or `hostname` should be provided when using gateway. |
| `networking.gateway.hostname` | string | `""` | Hostname of the gateway. Either `ip` or `hostname` should be provided when using gateway. |
| `networking.gateway.apiVersion` | string | `"gateway.networking.k8s.io/v1"` | API version of the gateway. Supported values: `gateway.networking.k8s.io/v1`, `networking.istio.io/v1alpha3` |
| `networking.gateway.bundled.enabled` | bool | `false` | Create a Gateway named `networking.gateway.name` in the release namespace on the AKS application routing Gateway API class (`approuting-istio`), behind a public load balancer. AKS runs the controller; enable application routing with Gateway API on the cluster first, or the install fails. Requires `networking.gateway.enabled`, apiVersion `gateway.networking.k8s.io/v1`, kind `Gateway`, and `hostname` (not `ip`) set to the load balancer's DNS-label hostname. The Gateway serves HTTPS only and accepts routes from the release namespace plus `workloads.managedNamespaces` when cross-namespace management is on (not supported with `discoverManagedNamespaces`). Mutually exclusive with `traefik.enabled` and `ingress-nginx.enabled`. |
| `networking.gateway.bundled.domain` | string | `""` | The Anyscale user-data domain. The Gateway serves `*.i.<domain>` (sessions), `*.s.<domain>` (services) and `*.n.<domain>` (clouds with `per_cloud_domain`). Required when bundled. |
| `networking.gateway.bundled.dnsLabel` | string | `""` | Azure DNS label on the load balancer's public IP, giving it the hostname `<dnsLabel>.<region>.cloudapp.azure.com`. Defaults to the cloud deployment ID, lowercased with `_` replaced by `-`. |
| `networking.gateway.bundled.className` | string | `"approuting-istio"` | The GatewayClass AKS creates for application routing with Gateway API. |

### Workloads Configuration

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `workloads.targetNamespace` | string | `""` | Namespace to launch workloads in when a workload's compute config does not set the `target_kubernetes_namespace` flag; a set flag wins. Unset means the operator's own namespace. Requires `workloads.enableCrossNamespaceResourceManagement: true`; the namespace must exist and, unless it is the operator's own, be listed in `workloads.managedNamespaces` (membership drives secret sync and, with `createPerNamespaceRoleBindings: true`, the operator's permissions and reads) — the chart refuses to render otherwise. Not supported with `workloads.discoverManagedNamespaces: true`. Binds at workload launch; changes affect only workloads launched afterward. |

#### Service Account

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `workloads.serviceAccount.name` | string | `""` | Service account the operator attaches to workload pods. If not set, pods get their namespace's `default` service account. Must exist in every namespace workload pods run in unless `workloads.serviceAccount.create` is `true`. |
| `workloads.serviceAccount.create` | bool | `false` | Create the service account in the release namespace and each `workloads.managedNamespaces` entry. The namespaces must already exist and the cloud IAM trust must cover each `system:serviceaccount:<namespace>:<name>`. Leave `false` if it already exists. |
| `workloads.serviceAccount.annotations` | object | `{}` | Annotations on the created service account, e.g. `eks.amazonaws.com/role-arn`, `iam.gke.io/gcp-service-account`, `azure.workload.identity/client-id`. |
| `workloads.serviceAccount.iamMappingAnnotation` | string | `"anyscale.com/iam-mapping"` | Annotation key used to identify pods that use IAM mapping. If present, the operator will skip applying `workloads.serviceAccount.name` to the pod. |

#### Image Pull Secrets

Use these to pull workload container images from a private registry (e.g. a self-hosted registry in your own cloud project).

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `workloads.imagePullSecrets` | array | `[]` | Secrets added to every Anyscale workload pod's `spec.imagePullSecrets`. Each entry's `name` is injected into the pod. Multiple entries are supported. By default the referenced secret must already exist in the pod's namespace. Set `create: true` on an entry to have the chart also create the secret in the operator namespace and sync it into every managed namespace (via the `anyscale.com/sync-to-managed-namespaces: "true"` label); the entry's `data` (rendered as-is under the Secret's `data`) and optional `type` (default `kubernetes.io/dockerconfigjson`) are used to build it. See values.yaml for an example. |

#### Instance Types

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `workloads.instanceTypes.enableDefaults` | bool | `true` | Whether to enable default instance types provided by the chart |
| `workloads.instanceTypes.defaults` | object | See values.yaml | Default instance types (2CPU-8GB, 4CPU-16GB, 8CPU-32GB, 8CPU-32GB-1xT4). These provide Pod shapes that can be used in Anyscale workloads. |
| `workloads.instanceTypes.additional` | object | `{}` | Additional user-defined instance types. If `enableDefaults` is true, these merge with defaults. If false, these replace defaults. See values.yaml for schema and examples. |
| `workloads.instanceTypes.configMap.format` | string | `"yaml"` | Serialization format of the instance-types ConfigMap data. Allowed values: `yaml`, `json`. Set to `json` if a GitOps controller such as Argo CD reports this ConfigMap as permanently out of sync due to non-deterministic ordering on serialization. |
| `workloads.instanceTypes.validationHook.enabled` | bool | `true` | Run the pre-install/pre-upgrade Helm hook that validates the instance-types ConfigMap against the Anyscale Control Plane before the release is applied. Set to `false` to skip this pre-flight check (e.g. when the Control Plane is not reachable from the cluster at install time). Does not affect the runtime validating webhook, which still validates instance-types ConfigMap changes. |

#### Workload Features

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `workloads.enableAnyscaleRayHeadNodePDB` | bool | `true` | Create a PodDisruptionBudget to avoid head node evictions. This could block k8s cluster upgrade or maintenance. |
| `workloads.enableZoneSelector` | bool | `false` | Enable zone-based node selection using "topology.kubernetes.io/zone" nodeSelector. Disabled by default as many cluster autoscalers don't respect zone node selectors. |
| `workloads.enableKarpenterSupport` | bool | `false` | Enable Karpenter support. If true, the operator will use Karpenter node selectors and tolerations for market type. |
| `workloads.enableNodeReads` | bool | `true` | Let workload pods read the Node they are scheduled on, for node facts the downward API does not expose. Renders a ClusterRole and ClusterRoleBinding granting `get` on Nodes to the service accounts of the release namespace and each `workloads.managedNamespaces` entry (Nodes are cluster-scoped, so this cannot be a Role). Today this backs the `ray.io/gpu-domain` label taken from the node's `nvidia.com/gpu.clique`; with it `false`, Ray starts without that label and topology-aware scheduling is unavailable. Set `false` where cluster-scoped grants to workload service accounts are not permitted. Does not cover namespaces found by `workloads.discoverManagedNamespaces`, which are unknown at template time. |

#### Managed Namespaces

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `workloads.enableCrossNamespaceResourceManagement` | bool | `false` | Let the operator manage workload resources outside its own namespace. Required by `workloads.managedNamespaces` and `workloads.discoverManagedNamespaces`. |
| `workloads.managedNamespaces` | array | `[]` | Static list of namespaces the operator manages: secrets from the operator namespace are synced into them and workloads are looked up there. Rendered into the `anyscale-managed-namespaces` ConfigMap. With `workloads.discoverManagedNamespaces: true` the labels are the source and this list is only compared against them: the operator refuses to start unless both name the same namespaces, so keep it while migrating to prove parity, then empty it. |
| `workloads.createPerNamespaceRoleBindings` | bool | `false` | With `enableCrossNamespaceResourceManagement: true`, grant the operator its workload permissions per `managedNamespaces` entry through namespaced RoleBindings instead of the cluster-wide grant, and read across exactly those namespaces. The namespaces must already exist. Incompatible with `discoverManagedNamespaces`. |
| `workloads.discoverManagedNamespaces` | bool | `false` | Discover the managed namespaces at runtime: every Namespace matching `workloads.managedNamespacesLabelSelector` is managed while the label is present (picked up within about 90 seconds). Removing the label removes it from the set and deletes the synced secrets; a selector that matches no namespace is an empty set and does the same everywhere, so relabel before changing the selector. Requires `enableCrossNamespaceResourceManagement: true` with the cluster-wide grant (incompatible with `createPerNamespaceRoleBindings`) and grants the operator cluster-wide get/list/watch on Namespaces. If `workloads.managedNamespaces` is also set, the operator refuses to start unless that list and the labelled namespaces are the same set (a migration check, skippable with `MANAGED_NAMESPACES` in `operator.config.status.excludeComponentVerification`); empty the list once they agree. With Gateway API networking, whether the gateway namespace is managed is decided at operator start. Discovered namespaces are invisible at render time, so `workloads.serviceAccount.create` and the workload node-reader binding cover only the release namespace: create the ServiceAccount alongside each namespace if needed, and for GPU clique labels a ClusterRoleBinding from `system:serviceaccounts:<namespace>` to the `anyscale-workload-node-reader-<release namespace>` ClusterRole (Nodes are cluster-scoped, so a RoleBinding cannot grant them). With `workloads.dcgmExporter.namespace` set, GPU pods in a discovered namespace also need a RoleBinding in the exporter namespace from `system:serviceaccounts:<namespace>` to the `anyscale-workload-dcgm-exporter-reader-<release namespace>` Role, or they report no DCGM metrics. |
| `workloads.managedNamespacesLabelSelector` | string | `"anyscale-managed=true"` | Label selector (Kubernetes syntax) used by `discoverManagedNamespaces`. Give each operator in a shared cluster its own selector to shard namespaces between them, e.g. `anyscale-managed=team-a`. |

#### Market Type Configuration

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `workloads.marketType.enableDefaults` | bool | `true` | Enable default market type patches for each cloud provider. If false, only values in `additional` will be applied. |
| `workloads.marketType.generic` | object | See values.yaml | Market type patches for any cloud provider (all, ondemand, spot) |
| `workloads.marketType.aws` | object | See values.yaml | AWS-specific market type patches (ondemand, spot) |
| `workloads.marketType.karpenter` | object | See values.yaml | Karpenter-specific market type patches (overrides cloud provider defaults when `enableKarpenterSupport` is true) |
| `workloads.marketType.gcp` | object | See values.yaml | GCP-specific market type patches (ondemand, spot) |
| `workloads.marketType.azure` | object | See values.yaml | Azure-specific market type patches (ondemand, spot) |
| `workloads.marketType.additional` | object | `{all: [], ondemand: [], spot: []}` | Additional user-defined market type patches. Merged with defaults if `enableDefaults` is true. |

#### Accelerator Configuration

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `workloads.accelerator.enableDefaults` | bool | `true` | Enable default accelerator patches for each cloud provider. If false, only values in `additional` will be applied. |
| `workloads.accelerator.tolerations.default` | array | See values.yaml | Tolerations applied to all GPU/accelerator workloads |
| `workloads.accelerator.tolerations.additional` | object | `{}` | Additional user-defined accelerator tolerations. Merged with defaults if `enableDefaults` is true. |
| `workloads.accelerator.customNodeSelectorKey` | string | `""` | Custom node selector key instead of cloud provider defaults (AWS: "nvidia.com/gpu.product", GCP: "cloud.google.com/gke-accelerator", Azure: "nvidia.com/gpu.product") |
| `workloads.accelerator.nodeSelectors.aws` | object | See values.yaml | AWS accelerator type to node selector value mappings (V100, T4, L4, A10G, L40S, A100-40G, A100-80G, H100) |
| `workloads.accelerator.nodeSelectors.gcp` | object | See values.yaml | GCP accelerator type to node selector value mappings (T4, L4, A100-40G, A100-80G, H100, H100-MEGA) |
| `workloads.accelerator.nodeSelectors.azure` | object | See values.yaml | Azure accelerator type to node selector value mappings (T4, A10, A100, H100) |
| `workloads.accelerator.nodeSelectors.additional` | object | `{}` | Additional user-defined accelerator mappings (cloud provider agnostic). Merged with cloud provider defaults if `enableDefaults` is true. |

#### GPU Metrics

Anyscale does not install dcgm-exporter. Run it yourself (the NVIDIA GPU Operator does), set the namespace below, and ask Anyscale to enable the scrape for your cloud. The exporter must run in Kubernetes mode (`DCGM_EXPORTER_KUBERNETES=true`, the GPU Operator default): it labels each series with its pod, and anyscaled forwards only its own pod's series (an exporter without it yields nothing). Each GPU pod finds the exporter on its node and proxies it onto `localhost:9400` for the same DCGM scrape the VM stack runs, so GPU telemetry reaches the Anyscale console and your Grafana.

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `workloads.dcgmExporter.namespace` | string | `""` | Namespace of the dcgm-exporter Service and pods (`gpu-operator` by default with the GPU Operator). Empty disables GPU metrics. When set, the namespace must already exist, and the chart grants workload pods `list` on EndpointSlices in it (endpoint IP, node, readiness and port; no pod specs) for the release namespace and each `workloads.managedNamespaces` entry; a namespace found by `workloads.discoverManagedNamespaces` needs the manual RoleBinding described there. |
| `workloads.dcgmExporter.serviceName` | string | `""` | The exporter's Service name. Empty means `nvidia-dcgm-exporter`, the GPU Operator's; the standalone dcgm-exporter chart names it after the release. Requires `workloads.dcgmExporter.namespace`; set alone, the render fails. |

dcgm-exporter is unauthenticated and serves every GPU on its node to anything that reaches its port, so code in a Ray pod can read the node's GPU telemetry labelled with the other pods on that node (pod and namespace names, utilization, memory, power; not workload data). A NetworkPolicy on the exporter port keeps other pods out but cannot separate Ray pods from one another, since the proxy and user code share a pod: tenants who must not see each other's GPU telemetry need separate GPU nodes.

### Additional Patches

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `patches` | array | `[]` | Additional patches to apply to any resources managed by the Anyscale Operator. See values.yaml for examples. |

### Operator Configuration

#### Deployment

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `operator.name` | string | `"anyscale-operator"` | Name of the operator. Used to identify resources in the Kubernetes cluster (deployment, service account, role, validating webhook, etc.) |
| `operator.imagePullSecrets` | array | `[]` | Image pull secrets for the operator |
| `operator.replicas` | int | `1` | Number of operator replicas. If > 1, leader election will be enabled. |
| `operator.nodeSelector` | object | `{}` | Node selector for the operator pod. Takes precedence over `affinity` if both are specified. |
| `operator.affinity` | object | `{}` | Affinity for the operator pod. Allows more complex node selection rules. |
| `operator.tolerations` | array | `[]` | Tolerations for the operator pod |
| `operator.labels` | object | `{}` | Labels for the operator pods |
| `operator.annotations` | object | `{}` | Annotations for the operator pods |

#### Container Images and Resources

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `operator.container.image.registry` | string | `"us-docker.pkg.dev"` | Operator container image registry |
| `operator.container.image.image` | string | `"anyscale-artifacts/public/kubernetes_manager"` | Operator container image name |
| `operator.container.image.tag` | string | `ci-adbd85dfe85d6e209111f5715e2ba13ba1c11dbb` | Operator container image tag. Updated with helm releases. Anyscale support may provide preview versions. |
| `operator.container.resources.requests.memory` | string | `"512Mi"` | Operator container memory request |
| `operator.container.resources.requests.cpu` | int | `1` | Operator container CPU request |
| `operator.container.resources.limits.memory` | string | `"2Gi"` | Operator container memory limit |
| `operator.container.additionalEnv` | array | `[]` | Extra env vars appended to the operator container (standard k8s `env` schema: name/value or name/valueFrom), after the built-in env vars, so a colliding name overrides the built-in. Also applied to the pre-install/pre-upgrade instance-types validation hook, which runs the operator image and calls the control plane, so proxy settings take effect during `helm install`/`upgrade` too. For pod-wide env such as an HTTP proxy (HTTP_PROXY/HTTPS_PROXY/NO_PROXY), also set `operator.vector.additionalEnv`. |
| `operator.vector.image.registry` | string | `"us-docker.pkg.dev"` | Vector sidecar image registry |
| `operator.vector.image.image` | string | `"anyscale-artifacts/public/vector_sidecar"` | Vector sidecar image name |
| `operator.vector.image.tag` | string | `"0.57.0-81dce8e325ad"` | Vector sidecar image tag. Names the image's content, so it changes only when the image does. |
| `operator.vector.resources.requests.cpu` | string | `"100m"` | Vector sidecar CPU request |
| `operator.vector.resources.requests.memory` | string | `"512Mi"` | Vector sidecar memory request |
| `operator.vector.resources.limits.memory` | string | `"512Mi"` | Vector sidecar memory limit |
| `operator.vector.additionalEnv` | array | `[]` | Extra env vars appended to the vector sidecar (same schema as `operator.container.additionalEnv`). Set both for env every container in the pod must share. |

#### Operator Configuration

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `operator.config.kubernetesClient.kubeConfigPath` | string | `""` | Path to kubeconfig file. If not provided, in-cluster configuration will be used. |
| `operator.config.kubernetesClient.rateLimiter.qps` | int | `1000` | Kubernetes API server QPS rate limit |
| `operator.config.kubernetesClient.rateLimiter.burst` | int | `2000` | Kubernetes API server burst rate limit |
| `operator.config.unscheduledPodReaper.reconcileInterval` | duration | `"1m"` | Interval at which the unscheduled pod reaper should reconcile |
| `operator.config.unscheduledPodReaper.terminationThreshold` | duration | `"10m"` | Threshold after which an unscheduled Pod should be considered leaked and terminated |
| `operator.config.status.reportingEnabled` | bool | `true` | Whether to enable status reporting to the Anyscale Control Plane |
| `operator.config.status.excludeComponentVerification` | array | `[]` | Components to skip verification for during startup and status checks. Valid values: STORAGE_BUCKET, KUBERNETES_VERSION, GATEWAY_RESOURCES, CLOUD_RESOURCES, IAM_IDENTITY, KUBERNETES_PERMISSIONS, INSTANCE_TYPES, MANAGED_NAMESPACES. INSTANCE_TYPES is auto-appended by the chart when no instance types are defined. |
| `operator.config.status.checkInterval` | duration | `"5m"` | Interval for status checks |
| `operator.config.status.reportInterval` | duration | `"30s"` | Interval for status reporting |

### Credential Mount Configuration

**Note:** Not encouraged. Should only be used if workload identity federation is not available.

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `credentialMount.aws.enabled` | bool | `false` | Enable AWS credential secret mounting |
| `credentialMount.aws.fromSecret.name` | string | `"anyscale-aws-credentials"` | Name of the credential secret |
| `credentialMount.aws.fromSecret.operatorMountPath` | string | `"/root/.aws"` | Mount path for AWS credential secret in the operator pod |
| `credentialMount.aws.fromSecret.podMountPath` | string | `"/tmp/.aws"` | Mount path for AWS credential secret in workload pods |
| `credentialMount.aws.createSecret.create` | bool | `false` | Whether to create the credential secret. If false, the secret must already exist with the name specified above. |
| `credentialMount.aws.createSecret.accessKeyId` | string | `""` | AWS access key ID |
| `credentialMount.aws.createSecret.secretAccessKey` | string | `""` | AWS secret access key |
| `credentialMount.aws.createSecret.endpointUrl` | string | `""` | AWS endpoint URL (optional) |

### NGINX Ingress Controller

**Optional:** If enabled, the NGINX Ingress Controller will be installed as a dependency.

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `ingress-nginx.enabled` | bool | `false` | Whether to install the NGINX Ingress Controller as a dependency |
| `ingress-nginx.controller.image` | object | Anyscale build of controller `v1.15.15-anyscale.1` on `public.ecr.aws`, pinned by digest | Controller image with the fixes for CVE-2026-123007 and CVE-2026-123633. Override `registry`, `image`, `tag` and `digest` together to mirror it. |
| `ingress-nginx.controller.ingressClass` | string | `"anyscale-nginx"` | Ingress class that this controller should watch |
| `ingress-nginx.controller.service.type` | string | `"LoadBalancer"` | Service type for the ingress controller |
| `ingress-nginx.controller.service.annotations` | object | `{}` | Service annotations (cloud provider specific). See values.yaml for examples. |
| `ingress-nginx.controller.allowSnippetAnnotations` | bool | `true` | Required for authorization snippets to work with Anyscale Services |
| `ingress-nginx.controller.config.enable-underscores-in-headers` | bool | `true` | Enable underscores in headers |
| `ingress-nginx.controller.config.annotations-risk-level` | string | `"Critical"` | Required for authorization snippets to work with Anyscale Services |
| `ingress-nginx.controller.autoscaling.enabled` | bool | `false` | Enable autoscaling for the ingress controller |
| `ingress-nginx.controller.ingressClassResource.name` | string | `"anyscale-nginx"` | Name of the ingress class resource |
| `ingress-nginx.controller.ingressClassResource.default` | bool | `false` | Whether this is the default ingress class |
| `ingress-nginx.controller.ingressClassResource.controllerValue` | string | `"k8s.io/anyscale-nginx"` | Controller value for the ingress class |

### Traefik Ingress Controller

**Optional:** If enabled, Traefik will be installed as a dependency, running its Ingress NGINX provider so the `nginx.ingress.kubernetes.io` annotations Anyscale sets on its Ingresses keep working. Enable at most one of `ingress-nginx` and `traefik`; the chart refuses to render with both.

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `traefik.enabled` | bool | `false` | Whether to install Traefik as a dependency |
| `traefik.ingressClass.name` | string | `"anyscale-traefik"` | Name of the IngressClass resource; the operator points every Ingress it creates at it |
| `traefik.ingressClass.isDefaultClass` | bool | `false` | Whether this is the default ingress class |
| `traefik.providers.kubernetesIngressNGINX.ingressClass` | string | `"anyscale-traefik"` | Class the Ingress NGINX provider serves; must equal `traefik.ingressClass.name` |
| `traefik.providers.kubernetesIngressNGINX.publishService.enabled` | bool | `true` | Copy the controller Service's address onto each Ingress; Anyscale reads it to publish DNS |
| `traefik.providers.kubernetesIngressNGINX.allowSnippetAnnotations` | bool | `true` | Required for authorization snippets to work with Anyscale Services |
| `traefik.providers.kubernetesIngress.enabled` | bool | `false` | Standard Ingress provider, off so each Ingress gets one router |
| `traefik.providers.kubernetesCRD.enabled` | bool | `false` | Traefik CRD provider, off |
| `traefik.service.type` | string | `"LoadBalancer"` | Service type for the ingress controller |
| `traefik.service.annotations` | object | `{}` | Service annotations (cloud provider specific). See values.yaml for examples. |

## Installation

For detailed installation instructions, please refer to the [Anyscale Operator Documentation](https://docs.anyscale.com/admin/cloud/kubernetes).
