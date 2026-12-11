{{/*
CEL building blocks for the webhook matchConditions (injector_mutating_webhook.yaml). Each
renders one line of CEL. run_validation.sh pins the rendered text of the conditions, and
webhook/run_test.go carries the same text for the API server to compile.

`object` is null on DELETE and `oldObject` is null on CREATE, so a check shared by those
operations tests both sides, each behind its own null check.
*/}}

{{/*
<obj>.metadata.<field>[<key>] == <value> on one side, which must not be null for the
operation. Args: obj ("object" or "oldObject"), field ("labels" or "annotations"), key, value.
*/}}
{{- define "anyscale-connector.cel.metaEqOn" -}}
has({{ .obj }}.metadata.{{ .field }}) && '{{ .key }}' in {{ .obj }}.metadata.{{ .field }} && {{ .obj }}.metadata.{{ .field }}['{{ .key }}'] == '{{ .value }}'
{{- end -}}

{{/* The same check, true when the new or the old object matches. Args: field, key, value. */}}
{{- define "anyscale-connector.cel.metaEq" -}}
(object != null && {{ include "anyscale-connector.cel.metaEqOn" (merge (dict "obj" "object") .) }}) || (oldObject != null && {{ include "anyscale-connector.cel.metaEqOn" (merge (dict "obj" "oldObject") .) }})
{{- end -}}

{{/* spec.<field> is set on the new or the old object. Arg: the field name. */}}
{{- define "anyscale-connector.cel.hasSpec" -}}
(object != null && has(object.spec.{{ . }})) || (oldObject != null && has(oldObject.spec.{{ . }}))
{{- end -}}

{{/*
<sel> differs between oldObject and object, a missing one read as <empty>. UPDATE only.
Args: sel (a path under the object), empty ("{}" or "[]").
*/}}
{{- define "anyscale-connector.cel.changed" -}}
(has(object.{{ .sel }}) ? object.{{ .sel }} : {{ .empty }}) != (has(oldObject.{{ .sel }}) ? oldObject.{{ .sel }} : {{ .empty }})
{{- end -}}

{{/*
The request was not made by the connector's own ServiceAccount, the account its pod runs as
(connector_deployment.yaml). Arg: the root context.
*/}}
{{- define "anyscale-connector.cel.notPlatform" -}}
request.userInfo.username != 'system:serviceaccount:{{ .Release.Namespace }}:{{ .Values.connector.serviceAccount.name }}'
{{- end -}}
