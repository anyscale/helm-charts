{{/*
Expand the name of the chart.
*/}}
{{- define "anyscale-connector.name" -}}
{{- .Chart.Name | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
Truncate at 63 chars because some Kubernetes name fields are limited to this.
If Release.Name contains the chart name it will be used as-is.
*/}}
{{- define "anyscale-connector.fullname" -}}
{{- if contains .Chart.Name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name .Chart.Name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}

{{/*
Common labels applied to every resource.
*/}}
{{- define "anyscale-connector.labels" -}}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version | replace "+" "_" }}
app.kubernetes.io/name: {{ include "anyscale-connector.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels for the connector Deployment, also matched by the
webhook Service (webhook.serviceName).
*/}}
{{- define "anyscale-connector.connector.selectorLabels" -}}
app.kubernetes.io/name: {{ include "anyscale-connector.name" . }}
app.kubernetes.io/component: connector
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/* Labels for the pre-install setup hook's pod: a component of its own, so the connector Service never selects it. */}}
{{- define "anyscale-connector.connector.setupSelectorLabels" -}}
app.kubernetes.io/name: {{ include "anyscale-connector.name" . }}
app.kubernetes.io/component: connector-setup
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Projected-token audience, shared by every pod in this chart. Must match what Anyscale
derives per cloud resource, so it is defined once here rather than inlined per
Deployment.
*/}}
{{- define "anyscale-connector.tokenAudience" -}}
{{- $url := .Values.global.controlPlaneAudience | trimSuffix "/" -}}
{{- $cloud := required "global.cloudId is required" .Values.global.cloudId -}}
{{- $resource := required "global.cloudResourceId is required" .Values.global.cloudResourceId -}}
{{- printf "%s/oidc/clouds/%s/resources/%s" $url $cloud $resource -}}
{{- end }}

{{/*
The host every component in this chart dials. controlPlaneHost wins if set; otherwise it
is derived from the cloud id and controlPlaneDomain. The rendered value is the host to
allowlist for egress, which is why the derivation lives here rather than in the binaries.

The cloud id is lowercased with underscores turned to hyphens. It must match how Anyscale
normalizes it, so the transform is load-bearing, not cosmetic.
*/}}
{{- define "anyscale-connector.controlPlaneHost" -}}
{{- with .Values.global.controlPlaneHost -}}
{{- . -}}
{{- else -}}
{{- $cloud := required "global.cloudId is required" .Values.global.cloudId -}}
{{- $domain := required "global.controlPlaneDomain is required" .Values.global.controlPlaneDomain -}}
{{- printf "%s.%s:443" ($cloud | lower | replace "_" "-") $domain -}}
{{- end }}
{{- end }}

{{/*
The connector's projected ServiceAccount token: one define for the mount and one for the
volume, shared by the connector Deployment and the pre-install hook so the file name the
binary reads (--token-path in configArgs) cannot drift from the name the volume projects.
*/}}
{{- define "anyscale-connector.connector.tokenVolumeMount" -}}
- name: connector-token
  mountPath: /var/run/secrets/anyscale
  readOnly: true
{{- end }}

{{- define "anyscale-connector.connector.tokenVolume" -}}
- name: connector-token
  projected:
    sources:
      - serviceAccountToken:
          audience: {{ include "anyscale-connector.tokenAudience" . }}
          expirationSeconds: 3600
          path: connector-token
{{- end }}

{{/*
The grants the connector needs for the ConfigMaps Anyscale applies over its operation stream,
shared by the running connector's Role and the pre-install hook's Role so the hook can do
exactly what the connector does and nothing else.
*/}}
{{- define "anyscale-connector.connector.configMapRules" -}}
# Apply the ConfigMaps Anyscale renders. create can't be name-scoped, so it is a separate
# rule; get/patch stay restricted to the two ConfigMaps. Ungated because connector-config
# ships whether or not the gateway is installed; the object names keep "telemetry" so an
# upgrade patches them in place rather than recreating the binding.
- apiGroups: [""]
  resources: ["configmaps"]
  verbs: ["create"]
- apiGroups: [""]
  resources: ["configmaps"]
  resourceNames: ["connector-config", "cluster-telemetry-config"]
  verbs: ["get", "patch"]
{{- if .Values.clusterTelemetry.enabled }}
# Read back the gateway config to check it is current. The read selects the ConfigMap by
# name, which is what lets list be scoped to it.
- apiGroups: [""]
  resources: ["configmaps"]
  resourceNames: ["cluster-telemetry-config"]
  verbs: ["list"]
# Restart the gateway when its config changes, by updating one annotation on its pod template.
- apiGroups: ["apps"]
  resources: ["deployments"]
  resourceNames: [{{ include "anyscale-connector.clusterTelemetry.fullname" . | quote }}]
  verbs: ["patch"]
{{- end }}
{{- end }}

{{/*
The connector's config arguments, shared by the connector Deployment and the pre-install setup
hook so the hook asks the control plane for exactly the config the running connector would.
Two defines because the Deployment keeps them apart: the identity trio opens its args, the
gateway scrape inputs close them.
*/}}
{{- define "anyscale-connector.connector.coreArgs" -}}
- --cloud-resource-id={{ required "global.cloudResourceId is required" .Values.global.cloudResourceId }}
- --control-plane-host={{ include "anyscale-connector.controlPlaneHost" . }}
- --token-path=/var/run/secrets/anyscale/connector-token
{{- with .Values.global.shardId }}
- --shard-id={{ . }}
{{- end }}
{{- end }}

{{/* Renders "true" when namespaces are selected by label, and refuses a conflicting config. */}}
{{- define "anyscale-connector.selectNamespacesByLabel" -}}
{{- $v := ternary "false" (toString .Values.global.selectNamespacesByLabel) (kindIs "invalid" .Values.global.selectNamespacesByLabel) -}}
{{- if not (has $v (list "true" "false")) -}}
{{- fail "global.selectNamespacesByLabel must be true or false" -}}
{{- end -}}
{{- if eq $v "true" -}}
{{- if .Values.global.allowedNamespaces -}}
{{- fail "global.selectNamespacesByLabel cannot be combined with global.allowedNamespaces" -}}
{{- end -}}
{{- $_ := required "global.cloudResourceId is required when global.selectNamespacesByLabel is true" .Values.global.cloudResourceId -}}
{{- range $k := keys (.Values.global.namespaceSelector | default dict) -}}
{{- if not (has $k (list "matchLabels" "matchExpressions")) -}}
{{- fail (printf "global.namespaceSelector has unsupported key %q: use matchLabels and matchExpressions" $k) -}}
{{- end -}}
{{- end -}}
{{- with .Values.global.namespaceSelector -}}
{{- if not (or .matchLabels .matchExpressions) -}}
{{- fail "global.namespaceSelector must set matchLabels or matchExpressions: an empty selector matches every namespace; remove it to use the cloud resource ID label" -}}
{{- end -}}
{{- $positive := not (empty .matchLabels) -}}
{{- range .matchExpressions -}}
{{- if has .operator (list "In" "Exists") -}}
{{- $positive = true -}}
{{- end -}}
{{- end -}}
{{- if not $positive -}}
{{- fail "global.namespaceSelector must have at least one of matchLabels, or a matchExpressions entry with operator In or Exists: NotIn and DoesNotExist alone match every namespace without the label" -}}
{{- end -}}
{{- end -}}
true
{{- else if .Values.global.namespaceSelector -}}
{{- fail "global.namespaceSelector requires global.selectNamespacesByLabel=true" -}}
{{- end -}}
{{- end }}

{{/* Renders "true" unless connector.clusterWideAccess is false. */}}
{{- define "anyscale-connector.clusterWideAccess" -}}
{{- $v := ternary "true" (toString .Values.connector.clusterWideAccess) (kindIs "invalid" .Values.connector.clusterWideAccess) -}}
{{- if not (has $v (list "true" "false")) -}}
{{- fail "connector.clusterWideAccess must be true or false" -}}
{{- end -}}
{{- if eq $v "true" -}}
true
{{- end -}}
{{- end }}

{{- define "anyscale-connector.connector.clusterArgs" -}}
{{- with include "anyscale-connector.workloadIngressClassName" . }}
- --default-ingress-class-name={{ . }}
{{- end }}
{{- with .Values.global.ingressAddress }}
- --ingress-address={{ . }}
{{- end }}
{{- /* A release predating the gateway block leaves .Values.gateway nil under --reuse-values. */}}
{{- $gateway := .Values.gateway | default dict }}
{{- if $gateway.enabled }}
- --gateway-enabled=true
{{- $_ := required "gateway.name is required when gateway.enabled is true" $gateway.name }}
{{- $_ := required "gateway.namespace is required when gateway.enabled is true" $gateway.namespace }}
{{- $_ := required "gateway.address is required when gateway.enabled is true" $gateway.address }}
{{- end }}
{{- with $gateway.name }}
- --gateway-name={{ . }}
{{- end }}
{{- with $gateway.namespace }}
- --gateway-namespace={{ . }}
{{- end }}
{{- with $gateway.address }}
- --gateway-address={{ . }}
{{- end }}
{{- if .Values.storage.cluster.enabled }}
- --cluster-storage-class-name={{ required "storage.cluster.storageClassName is required when storage.cluster.enabled is true, and must be a ReadWriteMany StorageClass" .Values.storage.cluster.storageClassName }}
- --cluster-storage-size={{ required "storage.cluster.size is required when storage.cluster.enabled is true" .Values.storage.cluster.size }}
{{- end }}
{{- with .Values.scheduling }}
{{- if or .provider .market .accelerators .nodePools }}
- {{ printf "--scheduling-config=%s" (toJson .) | quote }}
{{- end }}
{{- end }}
{{- end }}

{{- define "anyscale-connector.connector.telemetryArgs" -}}
{{- if .Values.clusterTelemetry.enabled -}}
# ── Cluster Telemetry Gateway ───────────────────────────────────
# Publish the gateway's collector ConfigMap at startup.
- --cluster-telemetry-enabled=true
{{- with include "anyscale-connector.dcgm.namespace" . }}
- --dcgm-namespace={{ . }}
{{- with include "anyscale-connector.dcgm.serviceName" $ }}
- --dcgm-service-name={{ . }}
{{- end }}
{{- end }}
{{- if .Values.clusterTelemetry.kubeStateMetricsNamespace }}
- --kube-state-metrics-namespace={{ .Values.clusterTelemetry.kubeStateMetricsNamespace }}
{{- if .Values.clusterTelemetry.kubeStateMetricsServiceName }}
- --kube-state-metrics-service-name={{ .Values.clusterTelemetry.kubeStateMetricsServiceName }}
{{- end }}
{{- end }}
{{- with include "anyscale-connector.nvsentinel.namespace" . }}
- --nvsentinel-namespace={{ . }}
{{- if $.Values.nvsentinel.enabled }}
- --nvsentinel-dcgm-endpoint={{ (index $.Subcharts "nvsentinel").Values.global.dcgm.service.endpoint }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Base name for the Cluster Telemetry Gateway's resources. Fixed, not derived from the chart or
release name: Anyscale updates the gateway Deployment by this name.
*/}}
{{- define "anyscale-connector.clusterTelemetry.fullname" -}}
anyscale-connector-cluster-telemetry
{{- end }}

{{/*
ServiceAccount for the Cluster Telemetry Gateway. Its own, not the connector's: the two
need different permissions (the gateway reads nodes and pods cluster-wide, the connector
writes the gateway's ConfigMap), and sharing one account would grant each the other's.
*/}}
{{- define "anyscale-connector.clusterTelemetry.serviceAccountName" -}}
{{- include "anyscale-connector.clusterTelemetry.fullname" . }}
{{- end }}

{{/*
Selector labels for the Cluster Telemetry Gateway Deployment.
*/}}
{{- define "anyscale-connector.clusterTelemetry.selectorLabels" -}}
app.kubernetes.io/name: {{ include "anyscale-connector.name" . }}
app.kubernetes.io/component: cluster-telemetry
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Renders "registry/repository:tag" for every image in this chart, so the shape lives in one
place instead of once per component.

Pass the image block, and for Anyscale-built images the registry and release tag to fall
back to when that block leaves them unset (fallbackRegistry/fallbackTag, normally
global.image.registry/global.image.tag). The fallbacks are what let a normal install, or a
mirror, set global.image.registry and global.image.tag once and have every Anyscale image
follow (vector_sidecar: registry only, pinned tag). Third-party blocks pass no fallbacks,
so they must carry their own registry and pinned tag. tagError names the
value to set when the tag resolves empty.
*/}}
{{- define "anyscale-connector.image" -}}
{{- $registry := .image.registry | default .fallbackRegistry -}}
{{- $tag := .image.tag | default .fallbackTag -}}
{{- if $registry }}{{ $registry }}/{{ end }}{{ .image.repository }}:{{ required .tagError $tag }}
{{- end }}

{{/*
Tolerations for one component's pod. A component's own list replaces global.tolerations
rather than appending, so it can be pinned to a node pool the rest of the chart is not.

Call with: (dict "tolerations" .Values.clusterTelemetry.tolerations "root" .)
*/}}
{{- define "anyscale-connector.tolerations" -}}
{{- with .tolerations | default .root.Values.global.tolerations -}}
tolerations:
{{ toYaml . | indent 2 }}
{{- end -}}
{{- end }}

{{/*
Labels for one component's pod template: the chart's selector labels, then the component's
own, then global.labels, merged into one map where the first occurrence of a key wins. So
a user label can never replace a selector label, and no key renders twice.

Call with: (dict "selector" (include "anyscale-connector.connector.selectorLabels" .) "labels" .Values.connector.labels "root" .)
*/}}
{{- define "anyscale-connector.podLabels" -}}
{{- toYaml (merge (dict) (fromYaml .selector) (.labels | default dict) (.root.Values.global.labels | default dict)) -}}
{{- end }}

{{/*
Annotations for one component's pod template: the ones the chart sets, then the component's
own, then global.annotations, merged the same way. Renders nothing when all three are
empty, so the caller can leave the annotations key out.

Call with: (dict "chart" (dict "key" "value") "annotations" .Values.connector.annotations "root" .)
*/}}
{{- define "anyscale-connector.podAnnotations" -}}
{{- with merge (dict) (.chart | default dict) (.annotations | default dict) (.root.Values.global.annotations | default dict) -}}
{{- toYaml . -}}
{{- end -}}
{{- end }}

{{/*
Base name for the Observability API's resources.
*/}}
{{- define "anyscale-connector.observabilityApi.fullname" -}}
{{- printf "%s-observability-api" (include "anyscale-connector.name" .) | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
ServiceAccount for the Observability API. Its own so its projected token is scoped to
this component and not shared with the connector or the gateway.
*/}}
{{- define "anyscale-connector.observabilityApi.serviceAccountName" -}}
{{- include "anyscale-connector.observabilityApi.fullname" . }}
{{- end }}

{{/*
Selector labels for the Observability API Deployment.
*/}}
{{- define "anyscale-connector.observabilityApi.selectorLabels" -}}
app.kubernetes.io/name: {{ include "anyscale-connector.name" . }}
app.kubernetes.io/component: observability-api
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}


{{/* Per-cloud obs host: obs-<cloudResourceId>.i.<dynamicHttpsDomain> (underscores -> dashes). */}}
{{- define "anyscale-connector.observabilityApi.host" -}}
{{- $crid := required "global.cloudResourceId is required" .Values.global.cloudResourceId -}}
{{- $domain := required "observabilityApi.ingress.dynamicHttpsDomain is required when ingress is enabled" .Values.observabilityApi.ingress.dynamicHttpsDomain -}}
{{- printf "obs-%s.i.%s" (replace "_" "-" $crid) $domain | lower }}
{{- end }}

{{/* TLS secret for the obs host; defaults to the per-cloud-resource certificate. */}}
{{- define "anyscale-connector.observabilityApi.tlsSecretName" -}}
{{- if .Values.observabilityApi.ingress.tlsSecretName -}}
{{- .Values.observabilityApi.ingress.tlsSecretName -}}
{{- else -}}
{{- printf "anyscale-%s-certificate" (replace "_" "-" (required "global.cloudResourceId is required" .Values.global.cloudResourceId)) | lower -}}
{{- end -}}
{{- end }}

{{/*
Where the gateway's GPU scrape points. Explicit clusterTelemetry values win; with the dcgm-exporter
subchart enabled and nothing set, its own Service, named by the subchart's helpers via .Subcharts.
A set value that points elsewhere is honoured; the connector warns at startup if no Service is there.
*/}}
{{- define "anyscale-connector.dcgm.namespace" -}}
{{- if .Values.clusterTelemetry.dcgmNamespace -}}
{{- .Values.clusterTelemetry.dcgmNamespace -}}
{{- else if (index .Values "dcgm-exporter").enabled -}}
{{- include "dcgm-exporter.namespace" (index .Subcharts "dcgm-exporter") -}}
{{- end -}}
{{- end }}

{{- define "anyscale-connector.dcgm.serviceName" -}}
{{- if .Values.clusterTelemetry.dcgmServiceName -}}
{{- .Values.clusterTelemetry.dcgmServiceName -}}
{{- else if (index .Values "dcgm-exporter").enabled -}}
{{- include "dcgm-exporter.fullname" (index .Subcharts "dcgm-exporter") -}}
{{- end -}}
{{- end }}

{{/*
Where the gateway's NVSentinel scrape points: your own install's namespace, or with the nvsentinel
subchart enabled this release's, which is where Helm puts a subchart. Never both, which
nvsentinel_checks.yaml enforces.
*/}}
{{- define "anyscale-connector.nvsentinel.namespace" -}}
{{- if .Values.clusterTelemetry.nvsentinelNamespace -}}
{{- .Values.clusterTelemetry.nvsentinelNamespace -}}
{{- else if .Values.nvsentinel.enabled -}}
{{- .Release.Namespace -}}
{{- end -}}
{{- end }}

{{/*
The Service NVSentinel's platform connector sends its health events to. Fixed, not derived from
the release: the nvsentinel subchart's values name it (platformConnector.grpcSinkConnector.target
in values.yaml), and a values file cannot call a template. nvsentinel_checks.yaml holds the two
together.
*/}}
{{- define "anyscale-connector.nvsentinelEvents.serviceName" -}}
anyscale-connector-nvsentinel-events
{{- end }}

{{/*
The port the health event receiver listens on inside the gateway pod. Fixed, and apart from
clusterTelemetry.nvsentinelEvents.port, which is the Service's: the pod's containers share one
network namespace, where the forwarder, the collector and Vector already hold ports
(9480-9483, 13133, 13134, 4317, 4318, 8888), so a port chosen in values could land on one of
them and stop a container from starting. A Service port collides with nothing.
*/}}
{{- define "anyscale-connector.nvsentinelEvents.containerPort" -}}
50051
{{- end }}

{{/*
The port the health event receiver serves its own /metrics on inside the gateway pod, fixed
for the same reason as its listening port. The pod's Vector scrapes it there.
*/}}
{{- define "anyscale-connector.nvsentinelEvents.metricsPort" -}}
2112
{{- end }}

{{/*
The one service account the health event receiver takes events from, or empty for any service
account of NVSentinel's namespace. The subchart's platform connector runs under a name this
chart can read; for an NVSentinel you installed it is yours to give.
*/}}
{{- define "anyscale-connector.nvsentinelEvents.senderServiceAccount" -}}
{{- if .Values.nvsentinel.enabled -}}
{{- include "nvsentinel.serviceAccountName" (index .Subcharts "nvsentinel") -}}
{{- else -}}
{{- .Values.clusterTelemetry.nvsentinelEvents.senderServiceAccount -}}
{{- end -}}
{{- end }}

{{/*
"true" when the gateway pod runs the NVSentinel health event receiver: the gateway is on, the
receiver is not switched off, and there is an NVSentinel to receive from (this chart's, or the
one clusterTelemetry.nvsentinelNamespace names).
*/}}
{{- define "anyscale-connector.nvsentinelEvents.enabled" -}}
{{- if and .Values.clusterTelemetry.enabled .Values.clusterTelemetry.nvsentinelEvents.enabled (include "anyscale-connector.nvsentinel.namespace" .) -}}
true
{{- end -}}
{{- end }}

{{/*
The bundled traefik subchart's IngressClass: traefik.ingressClass.name when set, else the subchart's
own fullname, read through its context as the dcgm helpers do. Only valid while traefik.enabled.
*/}}
{{- define "anyscale-connector.ingressController.className" -}}
{{- .Values.traefik.ingressClass.name | default (include "traefik.fullname" (index .Subcharts "traefik")) -}}
{{- end }}

{{/*
Class of the Observability API's Ingress: an explicit value, else the bundled controller's class
when it is on, else nginx (the class most clusters already run).
*/}}
{{- define "anyscale-connector.observabilityApi.ingressClassName" -}}
{{- if .Values.observabilityApi.ingress.className -}}
{{- .Values.observabilityApi.ingress.className -}}
{{- else if .Values.traefik.enabled -}}
{{- include "anyscale-connector.ingressController.className" . -}}
{{- else -}}
nginx
{{- end -}}
{{- end }}

{{/*
Default class for the Ingresses Anyscale creates for workloads: explicit, else the bundled
controller's when on, else empty (the cluster's default class applies).
*/}}
{{- define "anyscale-connector.workloadIngressClassName" -}}
{{- if .Values.global.ingressClassName -}}
{{- .Values.global.ingressClassName -}}
{{- else if .Values.traefik.enabled -}}
{{- include "anyscale-connector.ingressController.className" . -}}
{{- end -}}
{{- end }}

{{/*
The webhook Service name. Defaulted here as well as in values.yaml, because
`helm upgrade --reuse-values` keeps an older release's values, which have no
webhook.serviceName.
*/}}
{{- define "anyscale-connector.webhook.serviceName" -}}
{{- .Values.webhook.serviceName | default "anyscale-connector-webhook" -}}
{{- end }}
