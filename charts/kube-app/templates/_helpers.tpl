{{- define "kube-app.selector" -}}
app.kubernetes.io/name: {{ .Chart.Name }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{- define "kube-app.labels" -}}
{{ include "kube-app.selector" . }}
app.kubernetes.io/version: {{ .Values.image.tag | quote }}
app.kubernetes.io/part-of: kubequest
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version }}
{{- end }}

{{- define "kube-app.image" -}}
{{ .Values.image.repository }}:{{ .Values.image.tag }}
{{- end }}

{{- define "kube-app.dbEnv" -}}
- { name: DB_CONNECTION, value: mysql }
- { name: DB_HOST, value: {{ .Values.database.host | quote }} }
- { name: DB_PORT, value: {{ .Values.database.port | quote }} }
- { name: DB_DATABASE, value: {{ .Values.database.name | quote }} }
- { name: DB_USERNAME, value: {{ .Values.database.user | quote }} }
- { name: APP_ENV, value: production }
- { name: APP_DEBUG, value: "false" }
- { name: APP_URL, value: "https://{{ .Values.host }}" }
- { name: LOG_CHANNEL, value: stderr }
{{- end }}
