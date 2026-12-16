# anyscale-connector

> **Private preview; contact Anyscale before use.** Not self-service: Anyscale supplies your
> values and tells you when to upgrade. Versions below 1.0 may change incompatibly in any
> release, including patch releases, so pin an exact `--version`.

Connects a Kubernetes cluster to Anyscale: a connector Deployment with the KubeRay telemetry
webhook, plus the optional Cluster Telemetry Gateway and Observability API. Every value is
documented in `values.yaml`. This file covers what those comments cannot: how to get access,
the optional subcharts, and how to upgrade.

## Before you install

- **Contact Anyscale first.** Your Anyscale account team enables the connector for your cloud
  and gives you the values this chart needs: `global.cloudId`, `global.cloudResourceId` and
  the release to install. Without an account team contact, write to support@anyscale.com.
- **Pin the version.** Add the repo and always pass `--version`. Without it, `helm upgrade`
  moves to the newest release, which may be incompatible with your values:

  ```sh
  helm repo add anyscale https://anyscale.github.io/helm-charts
  helm install anyscale-connector anyscale/anyscale-connector --version <version> \
    --namespace anyscale-connector --create-namespace -f your-values.yaml
  ```

- **Upgrade only when Anyscale tells you to.** Until 1.0 a new release may rename values,
  change resources, or need a manual step first. Anyscale tells you what to do before you move.

## Install order

A pre-install hook (`connector.setupHook`, on by default) runs the connector image once with
`--setup-config`: it asks Anyscale to apply the release's ConfigMaps before the gateway and the
Observability API are created, so those pods start with their config present instead of waiting
in `CreateContainerConfigError`. When Anyscale cannot deliver the config (the cloud is not
registered, the token audience does not match the control plane you registered with), the hook
fails the install within `connector.setupHook.timeoutSeconds` (3 minutes by default, under helm's
own 5 minute `--timeout` so that the Job's log, not helm's timeout, reports the failure) and its
pod log carries the reason:

```sh
kubectl -n anyscale-connector logs job/anyscale-connector-setup
```

The hook runs as a ServiceAccount of the connector's registered name and replaces its own leftovers
from a failed attempt. If a ServiceAccount of that name already exists and is not such a leftover
(another release of this chart in the namespace, or one an uninstall left behind), the install
stops before touching it. `helm upgrade` renders none of this: the hook is install-only, and the
running connector keeps the config current. On a successful run the log may show one failed
operation for the gateway Deployment, which does not exist yet; the running connector applies it
later.

## Optional subcharts

The chart can install the three things a KubeRay cluster needs that the connector itself does
not provide, and NVSentinel for GPU fault detection. All are off by default: most clusters
already run them, and a second copy collides with the first.

| Subchart | Enable with | Use instead of |
|---|---|---|
| [kuberay-operator](https://github.com/ray-project/kuberay) | `kuberay-operator.enabled=true` | an operator you already run |
| [dcgm-exporter](https://github.com/NVIDIA/dcgm-exporter) | `dcgm-exporter.enabled=true` | the NVIDIA GPU Operator's exporter, or your own |
| [traefik](https://github.com/traefik/traefik-helm-chart) ingress controller | `traefik.enabled=true` | an ingress controller you already run |
| [NVSentinel](https://github.com/NVIDIA/NVSentinel) GPU fault detection | `nvsentinel.enabled=true` | an NVSentinel you already run |

The versions pinned in `Chart.yaml` are the ones this chart release is tested with. Each block in
`values.yaml` is the subchart's own values file, so any upstream value can be set there: for
example `kuberay-operator.watchNamespace` to scope the operator, or `dcgm-exporter.affinity`
to match the labels your GPU nodes carry.

### One install on a bare cluster

```sh
helm install anyscale-connector anyscale/anyscale-connector --version <version> \
  --namespace anyscale-connector --create-namespace \
  --set global.cloudId=cld_... --set global.cloudResourceId=cldrsrc_... \
  --set kuberay-operator.enabled=true \
  --set dcgm-exporter.enabled=true
```

With `dcgm-exporter.enabled=true` and `clusterTelemetry.dcgmNamespace` left empty, the gateway
scrapes the subchart's exporter automatically. Leave the exporter off on a cluster without GPU
nodes.

### Using what you already run

Leave both off (the default). Point GPU metrics at your exporter with
`clusterTelemetry.dcgmNamespace` and, if its Service is not named `nvidia-dcgm-exporter`,
`clusterTelemetry.dcgmServiceName`. An operator you already run needs no configuration.

### Ingress controller

This chart's Observability API Ingress and the Ingresses Anyscale creates for your workloads and
services need one ingress controller on the cluster. If the cluster already runs one that meets the
contract below, for example the Anyscale operator's bundled traefik (class `anyscale-traefik`),
reuse it: leave `traefik.enabled` off and set both `global.ingressClassName` and
`observabilityApi.ingress.className` to its class. A second controller adds a second load balancer,
and two controllers that serve one Ingress overwrite each other's address on its status, which is
the address Anyscale registers in DNS.

The controller must:

- serve the Ingresses that name its class and honor their `spec.tls` Secret (nginx, traefik and
  haproxy do);
- honor the `nginx.ingress.kubernetes.io/canary*` annotations Anyscale uses to shift traffic between
  service versions (ingress-nginx does; traefik does through its Ingress NGINX provider);
- accept the `nginx.ingress.kubernetes.io/server-snippet` Anyscale puts on a service's Ingresses to
  require the service's bearer token. On ingress-nginx that is `allow-snippet-annotations: "true"`
  together with `annotations-risk-level: Critical` in the controller's ConfigMap, both off by
  default; without them ingress-nginx refuses the Ingress and the service never receives traffic.
  Traefik's Ingress NGINX provider needs `allowSnippetAnnotations` and skips the Ingress without it.
  It reads a quoted operand only up to its first whitespace; the gate the connector applies has none
  inside its quotes (`"^Bearer\x20<token>$"`). An Anyscale operator whose Ingresses go to the same
  traefik needs its `networking.ingress.nginxCompatibleTraefik` on (implied when that traefik is the
  operator's bundled one);
- publish its load balancer's address on each Ingress's status (ingress-nginx does; traefik's
  provider does with `publishService`), unless you set that address in `global.ingressAddress`. A
  workload or service can name its own with an `anyscale.com/ingress-address` annotation.

On a traefik you run, select the class by name (`ingressClassByName: true`) under a
`controllerClass` that no IngressClass carries: the Ingress NGINX provider also serves every
IngressClass whose controller equals `controllerClass`, so its default, `k8s.io/ingress-nginx`, also
serves ingress-nginx's Ingresses, and `traefik.io/ingress-controller` every other traefik's.

Every IngressClass the upstream traefik chart creates, the bundled one included, carries
`traefik.io/ingress-controller`, and a traefik whose standard Ingress provider has no
`providers.kubernetesIngress.ingressClass` serves all of them: it ignores the nginx annotations, so
Anyscale's Ingresses get no token check or canary split through it, and it writes its own address
on their status. Set that value on such a traefik before you enable the bundled one or reuse
another beside it.

### GPU fault detection (NVSentinel)

[NVSentinel](https://github.com/NVIDIA/NVSentinel) watches GPU nodes for hardware faults (ECC
and XID errors, thermal and power events, a GPU that drops off the bus) and reports each as a
node condition and as metrics. Anyscale reads the metrics through the Cluster Telemetry Gateway,
and the node conditions through kube-state-metrics, so set
`clusterTelemetry.kubeStateMetricsNamespace` in either case below. It can also keep every
fault and recovery as a log line; see [Health events](#health-events).

Expect about 50 series for each healthy single-GPU node: about 32 from the scrape (some 14 of
NVSentinel's own, the rest what a scrape records about its three pods on the node) and 17 node
conditions. kube-state-metrics exports three series per condition, one for each status; for
the conditions NVSentinel writes the gateway keeps only `status="true"`, which is 1 while the
condition holds and 0 while it does not, so 17 arrive rather than 51. The chart's own install
adds about 17 more (`health_events_total`, one per check).

**You already run NVSentinel.** Leave `nvsentinel.enabled` off and point the gateway at it:

```sh
helm upgrade anyscale-connector anyscale/anyscale-connector --version <version> \
  --namespace anyscale-connector -f your-values.yaml \
  --set clusterTelemetry.nvsentinelNamespace=nvsentinel
```

Nothing is installed and your NVSentinel configuration is untouched, including any quarantine,
drain or remediation you have turned on. The gateway scrapes the metrics port of NVSentinel's
pods in that namespace; if a NetworkPolicy of yours restricts ingress there, allow the gateway.
One metric depends on a setting of your NVSentinel: `health_events_total`, its count of every
health event, exists only with `platformConnector.promConnector.enabled=true`, which
NVSentinel's chart leaves off (the install below turns it on).

To send its health events to Anyscale as well, turn on the gRPC sink of your NVSentinel's
platform connector and aim it at the receiver this chart runs (use your connector's namespace):

```sh
helm upgrade <your-nvsentinel-release> <its-chart> --namespace nvsentinel --reuse-values \
  --set platformConnector.grpcSinkConnector.enabled=true \
  --set platformConnector.grpcSinkConnector.target=anyscale-connector-nvsentinel-events.anyscale-connector.svc:50051 \
  --set platformConnector.grpcSinkConnector.tokenPath=/var/run/secrets/kubernetes.io/serviceaccount/token \
  --set platformConnector.grpcSinkConnector.maxRetries=40
```

`maxRetries` is how often NVSentinel sends a batch of events again before it drops them. Its
own default of 3 gives up within seconds; 40 keeps trying for about two minutes, long enough
for the gateway pod to restart.

`tokenPath` is required: the receiver accepts events only from a service account in your
NVSentinel's namespace, and that file is the platform connector's own token. To accept only
the platform connector's service account rather than any in that namespace, also set
`clusterTelemetry.nvsentinelEvents.senderServiceAccount` on this chart to its name (`kubectl
get daemonset platform-connectors -n nvsentinel -o jsonpath='{.spec.template.spec.serviceAccountName}'`).

The sink takes one target, so this is not possible if yours already sends elsewhere. If a
NetworkPolicy restricts egress from NVSentinel's namespace, allow that Service.

**You do not run NVSentinel.** `nvsentinel.enabled=true` installs the version pinned in
`Chart.yaml` into the release namespace, monitoring only: it reports faults and never cordons,
drains or reboots a node. It runs the GPU and kernel-log health monitors, the labeler and the
metadata collector, plus the NIC health monitor if you turn it on. The chart refuses to render
with any other NVSentinel module enabled, a datastore configured, or the platform connector's
Deployment form on. Those act on nodes or need a database or cert-manager, so run your own
NVSentinel for them and use `clusterTelemetry.nvsentinelNamespace`. Before enabling:

- **The NVIDIA GPU Operator must be running with `dcgm.enabled=true`.** NVSentinel reads GPU
  health from the operator's DCGM Service (`nvidia-dcgm`, port 5555) and neither NVSentinel nor
  this chart installs it; the `dcgm-exporter` subchart above is a metrics exporter and does not
  provide it. Without it NVSentinel's GPU monitors run no pods and report nothing, with no error.
  The connector logs a warning at startup when the Service is absent.

  ```sh
  helm upgrade --install gpu-operator nvidia/gpu-operator \
    --namespace gpu-operator --create-namespace --set dcgm.enabled=true
  ```

  If the operator runs in another namespace, set `nvsentinel.global.dcgm.service.endpoint` to
  `nvidia-dcgm.<namespace>.svc`.
- **If the NVIDIA driver comes with the node image** rather than from the operator (its
  `driver.enabled=false`, usual on EKS and AKS GPU images), set
  `nvsentinel.labeler.assumeDriverInstalled=true`. NVSentinel otherwise waits for the operator's
  driver pod and runs no monitor on the node.
- **NVSentinel's node agents run only on nodes labelled `nvidia.com/gpu.present=true`,** which the
  GPU Operator sets on every GPU node. If your GPU nodes carry a different label, set
  `nvsentinel.platformConnector.affinity` to match it, or no fault from those nodes is reported.
- **The release namespace must allow privileged pods** under Pod Security: NVSentinel's node
  agents read GPU state and the kernel log from the host, and one runs privileged on the host
  network.
- **`global.tolerations` also applies to NVSentinel's node agents and replaces their default**
  of tolerating every taint. If you set it, include the taints of your GPU nodes.
- **Pulling from a mirror:** NVSentinel's images do not follow `global.image.registry`. Copy
  `ghcr.io/nvidia/nvsentinel/{platform-connectors,gpu-health-monitor,syslog-health-monitor,metadata-collector,labeler}`
  at the tags in `values.yaml` (`gpu-health-monitor` carries a `-dcgm-3.x` and a `-dcgm-4.x`
  suffix) and set each component's `image.repository` under `nvsentinel`.
- **NIC health is off by default.** NVSentinel's NIC health monitor watches InfiniBand and
  Ethernet/RoCE link state and error counters on the same GPU nodes. Turn it on with
  `--set nvsentinel.global.nicHealthMonitor.enabled=true`; the gateway then collects its
  `nic_health_monitor_*` metrics, and its health events reach your cloud's logs like the GPU
  ones. It adds two images to copy when pulling from a mirror:
  `ghcr.io/nvidia/nvsentinel/nic-health-monitor` and its init container's
  `docker.io/bitnamilegacy/os-shell`.

To check the install, the DCGM Service should exist and every NVSentinel DaemonSet should have
pods on your GPU nodes; a faulty GPU then shows as a condition on its node:

```sh
kubectl get service nvidia-dcgm --namespace gpu-operator
kubectl get daemonsets --namespace anyscale-connector
kubectl describe node <gpu-node> | grep -E 'Gpu|SysLogs'
```

Enabling the subchart next to an NVSentinel you already run fails at install time: its
ClusterRole names are fixed, so Helm refuses to take ownership of them. That is the intended
outcome, as two installs would write the same node conditions.

#### More than one release of this chart in a cluster

NVSentinel is one per cluster: it watches every GPU node and writes its conditions on the
node, whichever release's workloads run there. When several releases of this chart share a
cluster, one per namespace:

- **Only one release can install it.** A second `nvsentinel.enabled=true` fails at install
  time, for the reason above. The other releases point at that install with
  `clusterTelemetry.nvsentinelNamespace` set to its namespace.
- **Every release pointed at it gets the same metrics and node conditions**, for all GPU nodes
  of the cluster and not only those running that release's workloads. Each gateway scrapes
  the same NVSentinel pods.
- **Health events reach one release only.** NVSentinel's sink has a single target, so the
  events go to the cloud of the release whose receiver it is aimed at: the installing
  release's with the subchart, the one named in your sink command otherwise. No other release
  receives any. Set `clusterTelemetry.nvsentinelEvents.enabled=false` on those, so they do not
  run a receiver that nothing sends to.

#### Health events

A node condition holds only the latest state of a check, and NVSentinel run without a database
keeps no other record. So that a fault can still be looked up after it clears, the gateway pod
runs a receiver (`clusterTelemetry.nvsentinelEvents`, on by default whenever NVSentinel is
configured in either way above) that takes every health event from NVSentinel's platform
connector and writes it to your cloud's logs in Anyscale.

The events are stored there whether or not log aggregation is enabled for the cloud. That
setting covers your workloads' logs; these lines are hardware reports about your nodes, sent
because the chart was pointed at an NVSentinel. If your cloud has log aggregation off so that
no log lines are kept in Anyscale, turn the receiver off as well (see the end of this
section). The metrics and node conditions do not depend on it.

- **Where:** a log stream of their own, `{nvsentinel_health_events="true"}`, labelled with
  `cloud_resource_id`. They never appear among your application logs.
- **What:** one JSON line per event, faults and recoveries alike: `node`, `agent`,
  `check_name`, `is_fatal`, `is_healthy`, `recommended_action`, `error_code`, `message`, the
  affected hardware under `entities` (GPU index, PCI address, GPU UUID), NVSentinel's node
  `metadata`, and `level` (`error` for a fatal fault, `warn` for any other, `info` for a
  recovery). The names match the labels of NVSentinel's metrics. The GPU's UUID is also a
  field of its own, `gpu_uuid`, holding the same `GPU-...` value as the `UUID` label of the
  DCGM metrics; an event that names no GPU UUID has no such field.
- **What it says about a node:** nothing from your workloads' output, but more than the
  metrics carry. `metadata` is what NVSentinel is set to attach to every event: with the
  chart's own install, the node's region and zone, instance type, NVIDIA driver and CUDA
  versions and cloud instance ID, your cloud provider's topology labels where the node has
  them, and for some faults the chassis serial number. With your own NVSentinel it is
  whatever you configured there. `message` is NVSentinel's text for the event; for an Xid
  read from the kernel log it starts with the kernel's line as written, which names the
  process using the GPU (PID and command name) when the driver knows it.

  ```logql
  {nvsentinel_health_events="true"} | json | is_healthy="false" | node="<gpu-node>"
  {nvsentinel_health_events="true"} | json | gpu_uuid="GPU-<uuid>"
  ```

- **Delivery:** the receiver confirms an event to NVSentinel only once it is stored. Until
  then NVSentinel keeps it and tries again for about two minutes (`maxRetries` under
  `nvsentinel.platformConnector.grpcSinkConnector`, or the value you gave your own NVSentinel
  above), which covers a restart of the gateway pod;
  after a longer outage the event is dropped and only its node condition and metrics remain.
- **Who can send:** only NVSentinel. The receiver's Service,
  `anyscale-connector-nvsentinel-events`, is reachable from inside the cluster, so every call
  must carry the Kubernetes service account token of NVSentinel's platform connector. The
  receiver has the API server validate it (which is why the gateway's ClusterRole may create
  TokenReviews) and refuses anything else: no token, an invalid one, or a valid one from
  outside NVSentinel's namespace.
- **Transport:** plaintext gRPC inside the cluster, because NVSentinel's sink offers no TLS.
  The token therefore crosses the cluster network unencrypted, and it is the platform
  connector's ordinary service account token, valid against the Kubernetes API as well. If
  that matters in your cluster, encrypt pod traffic (a service mesh or an encrypting CNI).
- **Network policy:** `clusterTelemetry.nvsentinelEvents.networkPolicy.enabled=true` adds a
  NetworkPolicy that admits only NVSentinel's pods to the receiver's port (with your own
  NVSentinel, every pod of its namespace). It is off by default and needs a network plugin
  that enforces NetworkPolicy. It selects only the gateway pod, which takes no other traffic
  from inside the cluster. NVSentinel's own NetworkPolicy
  (`nvsentinel.networkPolicy.enabled`) is not an alternative: it selects every pod in the
  release namespace and would cut off the rest of this chart, so the chart refuses it.

To turn it off, set `clusterTelemetry.nvsentinelEvents.enabled=false` and, with the subchart,
`nvsentinel.platformConnector.grpcSinkConnector.enabled=false` as well: the chart refuses to
render an NVSentinel that sends to a receiver that is not there.

#### Turning it off

Setting `nvsentinel.enabled=false`, or uninstalling the release, removes NVSentinel's pods but
not the conditions it wrote on your nodes. Nothing in Kubernetes owns a node condition, so
each one keeps its last value: a `GpuAllWatch` that was `True` stays `True`, with nothing left
to clear it, and goes on showing in `kube_node_status_condition` and to anything else that
reads node conditions. A node that is replaced takes its conditions with it; a long-lived node
keeps them until you remove them. The chart does not remove them for you.

NVSentinel sets the reason of every condition it writes to the condition's type followed by
`IsHealthy` or `IsNotHealthy`, which no kubelet condition does, so they can be told apart. To
list what is left:

```sh
kubectl get nodes -o json | jq -r '
  .items[] | .metadata.name as $node | .status.conditions[]?
  | select(.reason == .type + "IsHealthy" or .reason == .type + "IsNotHealthy")
  | [$node, .type, .status] | @tsv'
```

To remove them, wait until NVSentinel's pods are gone, then run this (kubectl 1.24 or newer,
`jq`, and permission to patch `nodes/status`):

```sh
kubectl get nodes -o json | jq -r '
  .items[]
  | select(any(.status.conditions[]?; .reason == .type + "IsHealthy" or .reason == .type + "IsNotHealthy"))
  | .metadata.name' |
  while read -r node; do
    patch=$(kubectl get node "$node" -o json | jq -c '[
      {op: "test", path: "/status/conditions", value: .status.conditions},
      {op: "replace", path: "/status/conditions", value: [
        .status.conditions[]
        | select((.reason == .type + "IsHealthy" or .reason == .type + "IsNotHealthy") | not)]}]')
    kubectl patch node "$node" --subresource=status --type=json -p "$patch"
  done
```

It removes only those conditions and leaves every other one as it was. Each patch applies only
if the node's conditions have not changed since they were read, so a node whose kubelet
reported in between is refused with an error; run the command again until the list above is
empty. Running it twice does no harm.

Do not run it while an NVSentinel is running, the chart's or your own. NVSentinel writes a
condition only when the check behind it changes, so a fault you remove would not be reported
again until then. If you turned the subchart off to run your own NVSentinel
(`clusterTelemetry.nvsentinelNamespace`), the conditions are that install's and should stay.

NVSentinel's `nvsentinel.dgxc.nvidia.com/` node labels are also left behind. They mark what
it found on the node, and nothing reads them once it is gone.

### The bundled ingress controller

With `traefik.enabled=true` the chart installs the upstream traefik chart as a subchart, for a
cluster with no controller that meets the contract. It is meant for quick setup rather than
production: one replica, cluster-wide RBAC, and traefik's CRDs installed cluster-wide. Helm installs
CRDs once and never upgrades or removes them, so they outlive `helm uninstall`
(`kubectl get crd | grep traefik.io` lists them) and are upgraded by hand, as the operator's are. It
runs traefik's Ingress NGINX provider only and serves the Ingresses that name its class,
`anyscale-connector-traefik`, selected by name under its own controller class, with
`traefik.providers.kubernetesIngressNGINX.allowSnippetAnnotations` on (the provider parses a fixed
set of directives, not arbitrary nginx configuration). Both `observabilityApi.ingress.className` and
`global.ingressClassName` default to that class, and it is never the cluster's default IngressClass.
Its Service is a cloud `LoadBalancer`; put your cloud's settings under `traefik.service.annotations`,
for example on AWS:

```yaml
traefik:
  enabled: true
  service:
    annotations:
      service.beta.kubernetes.io/aws-load-balancer-type: nlb
      service.beta.kubernetes.io/aws-load-balancer-scheme: internet-facing
```

Any upstream traefik value can be set under `traefik`; renaming the class takes both
`traefik.ingressClass.name` and `traefik.providers.kubernetesIngressNGINX.ingressClass` (the
provider selects its class by name), and the chart refuses to render when they differ or when the
standard Ingress provider is turned on beside it.

Enabling `kuberay-operator` next to an existing operator fails at install time: the operator's
resource names are fixed (`kuberay-operator`), so Helm refuses to take ownership of them. That
is the intended outcome; disable the subchart and keep the existing install.

### Gateway API

Create the Gateway first. Its HTTPS listener for `*.i.<your domain>` references Secret
`anyscale-<cloud-resource-id>-certificate`, with the ID lowercased and underscores turned into dashes:
cloud resource `cldrsrc_abc123` gives `anyscale-cldrsrc-abc123-certificate`. The Secret doesn't need to exist yet.
The listener's `allowedRoutes` must admit routes from the connector namespace and the workload namespaces.
Read the Gateway's address (`.status.addresses[0].value`), then run one `helm upgrade` setting `gateway.name`,
`gateway.namespace`, `gateway.address` and `gateway.enabled=true`. The connector then copies the certificate into
`gateway.namespace`. Anyone who can read Secrets in that namespace can read the wildcard private key.
After changing `gateway.namespace`, restart workspaces first, then delete the old Secret.

## Workload namespaces

By default the connector's own namespace is handled, plus any you list in
`global.allowedNamespaces`. Set `global.selectNamespacesByLabel=true` instead to handle Ray
workloads in every namespace you label with your cloud resource ID (`global.cloudResourceId`).
It cannot be combined with `global.allowedNamespaces`. Label every workload namespace before
setting `global.selectNamespacesByLabel=true`.

```sh
kubectl label namespace <namespace> anyscale.com/cloud-resource-id=<cloud resource ID>
```

The label only selects namespaces; it is not authorization, so anyone who can label a namespace
brings it under this connector's admission webhook. Only the cloud resource's allowed namespaces
in Anyscale permit workloads, and creating a workload in a labelled namespace that is not on that
list is rejected.

To select namespaces with your own labels, set `global.namespaceSelector` to a Kubernetes label
selector. It replaces the cloud resource ID label and is used only with
`global.selectNamespacesByLabel=true`. It only decides where the connector's webhook applies;
namespaces must still be added to the allowed namespaces in Anyscale. When several connectors
share a cluster, their selectors must not match the same namespace, including another
connector's own namespace.

```yaml
global:
  selectNamespacesByLabel: true
  namespaceSelector:
    matchLabels:
      team: ml
    matchExpressions:
      - key: environment
        operator: NotIn
        values: [sandbox]
```

To stop selecting a namespace, change its labels so the selector no longer matches; a `NotIn` or
`DoesNotExist` expression also matches a namespace that does not have the label at all, so the
selector must include `matchLabels` or an `In` or `Exists` expression. To go
back to the default label, upgrade with your full values file without `global.namespaceSelector`;
`helm upgrade --reuse-values` keeps the previously saved selector.

To add a namespace, add it to the allowed namespaces in Anyscale first and label it last. To
remove one, stop submitting workloads there and keep both the label and the allowed-namespace
entry until its workloads have finished and been deleted. Then remove it from the allowed
namespaces in Anyscale, and remove the label last. Without the label, edits and deletes in that
namespace are not checked by the connector; without the allowed-namespace entry, workloads
still running there are shown as terminated in Anyscale.

### Without cluster-wide access

By default the connector is bound to its permissions cluster-wide. Set
`connector.clusterWideAccess=false` to bind them only in its own namespace and the namespaces in
`global.allowedNamespaces`, which must already exist when you install. This removes the
connector's cluster-wide access to Ray workloads, secrets, services, ingresses, pods and
persistent volume claims. What stays cluster-wide is the telemetry gateway's read access to
events, nodes (including `nodes/metrics` and `nodes/proxy`) and pods, and the connector's access
to its own webhook configuration. The connector also keeps read access to namespace objects
(not to anything inside them), so that a deleted namespace is not reported as an access error.
The chart also binds the connector in `gateway.namespace`, where it writes the Gateway's TLS
certificate.

Rules for cluster-scoped resources in `connector.extraClusterRoleRules` do not take effect with
this option, because a RoleBinding grants only a ClusterRole's namespaced rules.

If the RoleBinding below is missing in a namespace, creating workloads there is rejected. With
`global.selectNamespacesByLabel=true` the chart does not create it, so create it in each
workload namespace before adding the namespace to the allowed namespaces in Anyscale.
`anyscale cloud update` replaces the allowed namespaces with the ones in its file. If you changed
`connector.serviceAccount.name`, the ServiceAccount name in the RoleBinding must match it
(`anyscale-connector` is the default).

```yaml
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: anyscale-connector-workloads-<connector namespace>
  namespace: <workload namespace>
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: ClusterRole
  name: anyscale-connector-workloads-<connector namespace>
subjects:
  - kind: ServiceAccount
    name: anyscale-connector
    namespace: <connector namespace>
```

## Placing jobs on spot capacity and GPU types

Jobs Anyscale compiles for this cluster are placed by resources, architecture and zone only
until you say how your nodes are labelled. Declare the labels your spot and on-demand nodes
carry, and the label that names a GPU type:

```yaml
scheduling:
  market:
    spot:
      nodeSelector: {eks.amazonaws.com/capacityType: SPOT}
    onDemand:
      nodeSelector: {eks.amazonaws.com/capacityType: ON_DEMAND}
  accelerators:
    nodeSelectorKey: nvidia.com/gpu.product
    additional:
      L4: [NVIDIA-L4]
```

Spot and on-demand jobs then go to nodes carrying the matching capacity label, and a job that
names a GPU type goes to nodes carrying its label value. A job that asks for spot on a cluster
with no spot rule, or for a GPU type with no label value, is refused with the reason. Pods
with no GPU stay off nodes that carry the GPU label.

The capacity label depends on how your nodes are made: for example `eks.amazonaws.com/capacityType`
on EKS managed node groups, `karpenter.sh/capacity-type` on Karpenter nodes, and
`cloud.google.com/gke-spot` on GKE. A wrong label leaves pods unschedulable, so check a first
spot job and a first GPU job after installing. GPU placement needs the node label NVIDIA GPU
feature discovery or the GPU Operator writes; its values for one GPU can differ by driver setup,
so list every value your nodes carry. A rule you give for a market replaces the default for
that market. The values are checked when you run `helm install` or `helm upgrade`.

### Node pools

When one rule can't describe your nodes, for example GPU types in separate pools with their own
taints, declare the pools:

```yaml
scheduling:
  nodePools:
    - name: gpu-l4
      selector: {pool.example.com/name: gpu-l4}
      taints: [{key: pool.example.com/gpu, value: l4, effect: NoSchedule}]
      accelerator: L4
      arch: amd64
      spot:
        selector: {pool.example.com/capacity: spot}
      onDemand:
        selector: {pool.example.com/capacity: on-demand}
    - name: cpu
      selector: {pool.example.com/name: cpu}
```

A job goes to a pool that fits its resources, architecture, market and GPU type. Its pods get the
pool's selector (and the capacity selector for the market they asked for) and tolerate the pool's
taints. A pool wins over the `market` and `accelerators` rules on the market and the GPU type;
the rules still add their tolerations and keep CPU pods off GPU nodes. A pool
that names neither `spot` nor `onDemand` is on-demand only, so say `spot` to allow spot. CPU
pods avoid pools that have an `accelerator`.

A job no pool fits is placed by the `market` and `accelerators` rules and the compile reports a
warning. This matches the Anyscale Operator, which layers instance-type patches over its market
patches and never refuses a request that names no declared instance type.

`scheduling.provider` is reserved for provider-specific defaults and accepts only `generic`.

## Upgrading the KubeRay operator

Helm installs the `ray.io` CustomResourceDefinitions from the subchart with the first install
and never touches them again: `helm upgrade` moves the operator Deployment to the new version
but leaves the CRDs at the version they were installed with. Before upgrading to a chart with
a newer `kuberay-operator` pin, bring the CRDs to that version yourself:

```sh
# 1. Upgrade the CRDs to the version the new chart pins (X.Y.Z from its Chart.yaml).
kubectl replace -k "github.com/ray-project/kuberay/ray-operator/config/crd?ref=vX.Y.Z&timeout=90s"
# 2. Upgrade the release as usual.
helm upgrade anyscale-connector anyscale/anyscale-connector --version <version> \
  --namespace anyscale-connector -f your-values.yaml
```

`kubectl replace` keeps your RayJobs, RayClusters and RayServices; only the schema moves.
Skipping step 1 leaves the new operator running against the old CRDs, where fields added in
the new version are silently dropped from your manifests. `replace` needs each CRD to exist
already: if your first install used `--skip-crds`, or the new version adds a CRD, run
`kubectl create -k` with the same URL first. It creates the missing ones and reports
`AlreadyExists` for the rest, which is fine.

## Uninstalling

`helm uninstall` removes the operator and the exporter but, again by Helm's design, leaves the
`ray.io` CRDs in place. Deleting them also deletes every Ray custom resource in the cluster, so
do it only when you mean to:

```sh
kubectl delete crd rayclusters.ray.io rayjobs.ray.io rayservices.ray.io raycronjobs.ray.io
```

If the release ran the chart's NVSentinel (`nvsentinel.enabled=true`), the conditions it wrote
on your GPU nodes are left as well, faults included. See
[Turning it off](#turning-it-off) for the command that removes them.
