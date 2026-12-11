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
not provide. All are off by default: most clusters already run them, and a second copy
collides with the first.

| Subchart | Enable with | Use instead of |
|---|---|---|
| [kuberay-operator](https://github.com/ray-project/kuberay) | `kuberay-operator.enabled=true` | an operator you already run |
| [dcgm-exporter](https://github.com/NVIDIA/dcgm-exporter) | `dcgm-exporter.enabled=true` | the NVIDIA GPU Operator's exporter, or your own |
| [traefik](https://github.com/traefik/traefik-helm-chart) ingress controller | `traefik.enabled=true` | an ingress controller you already run |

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
