import k8s.api.core.v1 as k8s
import k8s.api.apps.v1 as apps
import config as cfg
import ..argoproj.v1alpha1 as argoproj
import yaml
import file
import victoria_metrics_operator.v1beta1.operator_victoriametrics_com_v1beta1_vm_service_scrape as vm_service_scrape

_config = cfg.config
mon_cfg = _config.monitoring
snmp_config = file.read("apps/snmp_data/snmp.yml").replace("__SNMP_COMMUNITY__", mon_cfg.snmp_exporter.community)

monitoring_app = lambda helm: any, values: any, sync: any -> argoproj.Application {
    #monitoring_app = lambda helm : any, values : any, sync : any -> any {
    argoproj.Application {
        metadata = {
            name = helm.release_name
            namespace = _config.argocd.namespace
        }
        spec = {
            destination = {
                namespace = mon_cfg.namespace
                name = "in-cluster"
            }
            project = "default"
            source = {
                chart = helm.chart_name
                repoURL = helm.repo
                targetRevision = helm.chart_version
                helm = {
                    values = yaml.encode(values)
                }
            }
            syncPolicy = {
                automated = {
                    selfHeal = True
                }
            } | sync
        }
    }
}

manifests = [
    k8s.Namespace {
        metadata.name = mon_cfg.namespace
    }
    monitoring_app(mon_cfg.kube_state_metrics.helm, values={
        nodeSelector = _config.nodeSelector.worker
        service.annotations = {
            "prometheus.io/port" = "8080"
            "operator.victoriametrics.com/static-labels" = "cluster=shitcluster"
        }
        resources.requests = {
            cpu = "100m"
            memory = "128Mi"
        }
        resources.limits = {
            cpu = "500m"
            memory = "256Mi"
        }
        image = {
            tag = "v2.10.0"
        }
    }, sync={})
    monitoring_app(mon_cfg.node_exporter.helm, values={
        service = {
            annotations = {
                "prometheus.io/port" = "9100"
            }
        }
    }, sync={})
    monitoring_app(mon_cfg.smartctl_exporter.helm, values={
        # The chart still owns the Service and selector labels, but its own
        # auto-scanning DaemonSet must not run: `smartctl --scan` picks up
        # Longhorn iSCSI `IET VIRTUAL-DISK` block devices as fake disks.
        # Pin the chart DaemonSet to an impossible nodeSelector (0 pods); the
        # real exporter DaemonSet is `smartctl-exporter-filtered` below.
        fullnameOverride = "smartctl-exporter"
        nodeSelector = {
            "smartctl-exporter.metacoma.org/disabled" = "true"
        }
        service = {
            port = 9633
        }
        resources = {
            requests = {
                cpu = "50m"
                memory = "64Mi"
            }
            limits = {
                cpu = "200m"
                memory = "256Mi"
            }
        }
    }, sync={})
    # Physical-disk-only smartctl exporter DaemonSet. Replaces the chart's
    # auto-scan pod while keeping the same pod count (one per node) and the
    # same Service/labels so the vm-agent scrape job and SMARTctl dashboard
    # keep working unchanged.
    k8s.ConfigMap {
        metadata = {
            name = "smartctl-exporter-filtered-script"
            namespace = mon_cfg.namespace
        }
        data = {
            "run.sh" = """#!/bin/sh
set -eu

SMARTCTL=/usr/sbin/smartctl
EXPORTER=/bin/smartctl_exporter

args=""
for block in /sys/block/*; do
    name=$(basename "$block")
    case "$name" in
        sd*|nvme*) ;;
        *) continue ;;
    esac

    # Longhorn PVC block devices appear on the host as transient iSCSI
    # `IET VIRTUAL-DISK` devices without real SMART data. Skip them; stale
    # /dev nodes of detached Longhorn volumes are absent from /sys/block too.
    model=$(cat "$block/device/model" 2>/dev/null || true)
    vendor=$(cat "$block/device/vendor" 2>/dev/null || true)
    case "$model $vendor" in
        *VIRTUAL-DISK*|*IET*) continue ;;
    esac

    devno=$(cat "$block/dev" 2>/dev/null) || continue
    major=$(echo "$devno" | cut -d: -f1)
    minor=$(echo "$devno" | cut -d: -f2)
    rm -f "/dev/$name"
    mknod "/dev/$name" b "$major" "$minor"
    chmod 660 "/dev/$name"
    args="$args --smartctl.device=/dev/$name"
done

exec "$EXPORTER" --smartctl.path="$SMARTCTL" --smartctl.powermode-check=standby --smartctl.interval=120s --web.listen-address=0.0.0.0:9633 --web.telemetry-path=/metrics $args
"""
        }
    }
    apps.DaemonSet {
        metadata = {
            name = "smartctl-exporter-filtered"
            namespace = mon_cfg.namespace
            labels = {
                "app.kubernetes.io/name" = "prometheus-smartctl-exporter"
                "app.kubernetes.io/instance" = "smartctl-exporter"
            }
        }
        spec = {
            selector.matchLabels = {
                "app.kubernetes.io/name" = "prometheus-smartctl-exporter"
                "app.kubernetes.io/instance" = "smartctl-exporter"
            }
            template = {
                metadata.labels = {
                    "app.kubernetes.io/name" = "prometheus-smartctl-exporter"
                    "app.kubernetes.io/instance" = "smartctl-exporter"
                }
                spec = {
                    tolerations = [{
                        effect = "NoSchedule"
                        operator = "Exists"
                    }]
                    containers = [{
                        name = "main"
                        image = mon_cfg.smartctl_exporter.image
                        imagePullPolicy = "IfNotPresent"
                        command = ["/bin/sh", "/scripts/run.sh"]
                        securityContext = {
                            privileged = True
                            runAsUser = 0
                        }
                        ports = [{
                            name = "http"
                            containerPort = 9633
                            protocol = "TCP"
                        }]
                        resources = {
                            requests = {
                                cpu = "50m"
                                memory = "64Mi"
                            }
                            limits = {
                                cpu = "200m"
                                memory = "256Mi"
                            }
                        }
                        volumeMounts = [{
                            name = "script"
                            mountPath = "/scripts"
                            readOnly = True
                        }]
                    }]
                    volumes = [{
                        name = "script"
                        configMap = {
                            name = "smartctl-exporter-filtered-script"
                            defaultMode = 493
                        }
                    }]
                }
            }
        }
    }
    monitoring_app(mon_cfg.blackbox_exporter.helm, values={
        nodeSelector = _config.nodeSelector.worker
        service.annotations = {
            "prometheus.io/scrape" = "true"
            "prometheus.io/port" = "9115"
        }
        # Only http_2xx was deployed (the chart default `config`). Set the whole
        # `config` map (chart 11.6.1 renders blackbox.yaml from .config, NOT
        # .modules) to add tcp_connect for the reachability probe below, keeping
        # http_2xx. The probe module `tcp_connect` is what the VMServiceScrape uses.
        config = {
            modules = {
                http_2xx = {
                    prober = "http"
                    timeout = "5s"
                    http = {
                        valid_http_versions = ["HTTP/1.1", "HTTP/2.0"]
                        follow_redirects = True
                        preferred_ip_protocol = "ip4"
                    }
                }
                tcp_connect = {
                    prober = "tcp"
                    timeout = "5s"
                    tcp = {
                        preferred_ip_protocol = "ip4"
                    }
                }
            }
        }
    }, sync={})
    monitoring_app(mon_cfg.alertmanager.helm, values={
        nodeSelector = _config.nodeSelector.worker
        extraArgs = {
            "log.level" = "debug"
        }
        extraSecretMounts = [{
            name = "secret-files"
            mountPath = "/etc/secrets"
            subPath = ""
            secretName = mon_cfg.alertmanager.secret_name
            readOnly = True
        }]
        config = {
            route = {
                group_by = [
                    "alertname"
                    "severity"
                    "namespace"
                ]
                group_interval = "30s"
                group_wait = "10s"
                receiver = "default"
                repeat_interval = "1m"
                routes = [
                    {
                        receiver = "default-traceback"
                        matchers = [
                            'type="traceback"'
                        ]
                    }
                    {
                        receiver = "disk-traceback"
                        matchers = [
                            'alert_group="disk"'
                        ]
                        group_by = [
                            "alertname"
                            "severity"
                            "node"
                            "device"
                            "mountpoint"
                        ]
                        group_wait = "30s"
                        group_interval = "5m"
                        repeat_interval = "4h"
                    }
                    {
                        receiver = "logs-telegram"
                        matchers = [
                            'alert_group="logs"'
                        ]
                        group_by = [
                            "alertname"
                            "severity"
                        ]
                        group_wait = "10s"
                        group_interval = "5m"
                        repeat_interval = "2h"
                    }
                ]
            }
            receivers = [
                {
                    name = "default"
                    webhook_configs = [
                        {
                            url = "http://127.0.0.1:9094/print"
                            send_resolved = False
                        }
                    ]
                }
                {
                    name = "default-traceback"
                    telegram_configs = [
                        {
                            bot_token_file = "/etc/secrets/telegram_bot_token"
                            chat_id = mon_cfg.notifications.telegram.chat_id
                            message = r"""
🚨 *{{ .CommonLabels.alertname }}*  ({{ .CommonLabels.severity }})

*Where*
• ns: `{{ .CommonLabels.namespace }}`
• pod: `{{ .CommonLabels.pod_name }}/{{ .CommonLabels.container_name }}`
• node: `{{ .CommonLabels.hostname }}`

*What*
• {{ (index .Alerts 0).Annotations.summary }}

*Traceback*
```{{ (index .Alerts 0).Annotations.description }}```
"""
                            parse_mode = "Markdown"
                            send_resolved = False
                        }
                    ]
                }
                {
                    name = "disk-traceback"
                    telegram_configs = [
                        {
                            bot_token_file = "/etc/secrets/telegram_bot_token"
                            chat_id = mon_cfg.notifications.telegram.chat_id
                            message = r"""
💾 *{{ .CommonLabels.alertname }}*  ({{ .CommonLabels.severity }})

*Where*
• node: `{{ .CommonLabels.node }}`
{{ if .CommonLabels.device }}• device: `{{ .CommonLabels.device }}`
{{ end }}{{ if .CommonLabels.mountpoint }}• mountpoint: `{{ .CommonLabels.mountpoint }}`
{{ end }}
*What*
• {{ (index .Alerts 0).Annotations.summary }}

*Details*
```{{ (index .Alerts 0).Annotations.description }}```
"""
                            parse_mode = "Markdown"
                            send_resolved = False
                        }
                    ]
                }
                {
                    name = "logs-telegram"
                    telegram_configs = [
                        {
                            bot_token_file = "/etc/secrets/telegram_bot_token"
                            chat_id = mon_cfg.notifications.telegram.chat_id
                            message = r"""
📊 *{{ .CommonLabels.alertname }}*  ({{ .CommonLabels.severity }})

*What*
• {{ (index .Alerts 0).Annotations.summary }}

*Details*
{{ (index .Alerts 0).Annotations.description }}

Дашборд: Grafana → Logs Overview (VictoriaLogs)
"""
                            parse_mode = "Markdown"
                            send_resolved = False
                        }
                    ]
                }
            ]
            templates = [
                "/etc/alertmanager/*.tmpl"
            ]
        }
    }, sync={})
    monitoring_app(mon_cfg.vm_operator.helm, values={
        nodeSelector = _config.nodeSelector.worker
    }, sync={
        syncOptions = [
            "RespectIgnoreDifferences=true"
        ]
    }) | {
        spec.ignoreDifferences = [
            {
                group = ""
                kind = "Secret"
                name = "${mon_cfg.vm_operator.helm.release_name}-validation"
                namespace = mon_cfg.namespace
                jsonPointers = ["/data"]
            }
            {
                group = "admissionregistration.k8s.io"
                kind = "ValidatingWebhookConfiguration"
                name = "${mon_cfg.vm_operator.helm.release_name}-validation"
                namespace = mon_cfg.namespace
                jqPathExpressions = ['.webhooks[]?.clientConfig.caBundle']
            }
        ]
    }
    monitoring_app(mon_cfg.vm_single.helm, values={
        server = {
            nodeSelector = _config.nodeSelector.worker
            persistentVolume = {
                enabled = True
                storageClassName = _config.storageClass
            }
            extraArgs = {
                "opentelemetry.usePrometheusNaming" = "true"
                # Worker-node kubelet/cAdvisor series carry NFD feature labels
                # (48-51 labels > default limit 40), so VM currently drops them.
                # 128 keeps all node/cAdvisor metrics for workers (e.g. WireGuard pod).
                "maxLabelsPerTimeseries" = "128"
            }
        }
    }, sync={})
    monitoring_app(mon_cfg.vm_agent.helm, values={
        nodeSelector = _config.nodeSelector.worker
        remoteWrite = [{
            url = "http://vm-single-victoria-metrics-single-server:8428/api/v1/write"
        }]
        extraScrapeConfigs = [
            {
                job_name = "litellm"
                metrics_path = "/metrics"
                scrape_interval = "30s"
                bearer_token = "ref+vault://kv/litellm#master_key"
                static_configs = [{
                    targets = ["litellm.ai.svc:4000"]
                }]
            }
            {
                job_name = "llamacpp"
                metrics_path = _config.external.llamacpp.metrics_path
                scrape_interval = _config.external.llamacpp.interval
                static_configs = [{
                    targets = ["${_config.external.llamacpp.host}:${_config.external.llamacpp.port}"]
                }]
            }
            {
                job_name = "longhorn"
                metrics_path = "/metrics"
                scrape_interval = "30s"
                static_configs = [{
                    targets = ["${_config.longhorn.metrics_service}.${_config.longhorn.namespace}:${_config.longhorn.metrics_port}"]
                }]
            }
            # SMART/disk health metrics from the smartctl-exporter DaemonSet.
            # A dedicated job (rather than prometheus.io/scrape annotations) lets us
            # set instance=<node name>, so the ready-made SMARTctl dashboard's node
            # selector shows host names instead of pod IPs.
            {
                job_name = "smartctl-exporter"
                metrics_path = "/metrics"
                scrape_interval = "60s"
                scrape_timeout = "30s"
                kubernetes_sd_configs = [{ role = "endpointslices" }]
                relabel_configs = [
                    {
                        source_labels = ["__meta_kubernetes_service_name"]
                        regex = "smartctl-exporter"
                        action = "keep"
                    }
                    {
                        source_labels = ["__meta_kubernetes_pod_container_init"]
                        regex = "true"
                        action = "drop"
                    }
                    {
                        source_labels = ["__meta_kubernetes_pod_container_port_number"]
                        regex = "9633"
                        action = "keep"
                    }
                    {
                        source_labels = ["__address__"]
                        regex = "([^:]+)(?::[0-9]+)?"
                        replacement = "$1:9633"
                        target_label = "__address__"
                    }
                    {
                        source_labels = ["__meta_kubernetes_pod_node_name"]
                        target_label = "instance"
                    }
                    {
                        source_labels = ["__meta_kubernetes_pod_node_name"]
                        target_label = "node"
                    }
                    {
                        source_labels = ["__meta_kubernetes_pod_name"]
                        target_label = "pod"
                    }
                    {
                        source_labels = ["__meta_kubernetes_pod_container_name"]
                        target_label = "container"
                    }
                    {
                        source_labels = ["__meta_kubernetes_namespace"]
                        target_label = "namespace"
                    }
                    {
                        source_labels = ["__meta_kubernetes_service_name"]
                        target_label = "service"
                    }
                    {
                        target_label = "job"
                        replacement = "smartctl-exporter"
                    }
                ]
            }
            # SMART/disk health metrics from standalone smartctl_exporter services
            # on non-Kubernetes hosts (mcmp10, hw0076), installed by the standalone
            # Ansible playbook. Static labels node/instance use host names so the
            # existing SMARTctl dashboard and disk VMRule alerts cover them.
            {
                job_name = "smartctl-exporter-standalone"
                metrics_path = "/metrics"
                scrape_interval = "60s"
                scrape_timeout = "30s"
                static_configs = [
                    {
                        targets = ["${h.ip}:${mon_cfg.smartctl_exporter.standalone_port}"]
                        labels = {
                            node = h.name
                        }
                    }
                    for h in mon_cfg.standalone_hosts
                ]
                relabel_configs = [
                    {
                        source_labels = ["node"]
                        target_label = "instance"
                    }
                ]
            }
            # VLESS endpoint reachability: TCP probe through the blackbox exporter
            # (tcp_connect module added above). Emits probe_success for the REALITY
            # server the tunnel dials; losing it is the outage that motivated this
            # work. This vm-agent is the victoria-metrics-agent HELM chart with a
            # static scrape.yml, so it reads extraScrapeConfigs here (NOT the
            # operator's VMServiceScrape CRs). Address sourced from config.k.
            # The VMRule below is evaluated by the VMAlert CR declared at the end
            # of this file; it notifies the existing Alertmanager service.
            {
                job_name = "vless-tcp"
                metrics_path = "/probe"
                scrape_interval = "30s"
                params = {
                    module = ["tcp_connect"]
                }
                static_configs = [{
                    targets = ["${_config.vless_tunnel.server}:${_config.vless_tunnel.server_port}"]
                    labels = {
                        alert_group = "vless"
                    }
                }]
                relabel_configs = [
                    {
                        source_labels = ["__address__"]
                        target_label = "__param_target"
                    },
                    {
                        source_labels = ["__param_target"]
                        target_label = "instance"
                    },
                    {
                        target_label = "__address__"
                        replacement = "blackbox-exporter-prometheus-blackbox-exporter.monitoring.svc:9115"
                    }
                ]
            }
            # SNMP metrics for the border routers/switch. The standalone
            # vm-agent reads static scrape.yml (not VMServiceScrape CRs), so
            # the scrape job lives here in extraScrapeConfigs. All targets use
            # the single shared read-only community (vals resolves the Vault
            # ref at render time). Each target carries its own module list in
            # __param_module; modules are defined in apps/snmp_data/snmp.yml.
            {
                job_name = "snmp"
                metrics_path = "/snmp"
                scrape_interval = mon_cfg.snmp_exporter.scrape_interval
                scrape_timeout = mon_cfg.snmp_exporter.scrape_timeout
                params = {
                    auth = ["shared_v2"]
                }
                static_configs = [
                    {
                        targets = [mon_cfg.snmp_exporter.devices.openwrt.target]
                        labels = {
                            device = mon_cfg.snmp_exporter.devices.openwrt.name
                            device_type = mon_cfg.snmp_exporter.devices.openwrt.kind
                            snmp_modules = mon_cfg.snmp_exporter.devices.openwrt.modules
                        }
                    }
                    {
                        targets = [mon_cfg.snmp_exporter.devices.mikrotik.target]
                        labels = {
                            device = mon_cfg.snmp_exporter.devices.mikrotik.name
                            device_type = mon_cfg.snmp_exporter.devices.mikrotik.kind
                            snmp_modules = mon_cfg.snmp_exporter.devices.mikrotik.modules
                        }
                    }
                    {
                        targets = [mon_cfg.snmp_exporter.devices.dlink.target]
                        labels = {
                            device = mon_cfg.snmp_exporter.devices.dlink.name
                            device_type = mon_cfg.snmp_exporter.devices.dlink.kind
                            snmp_modules = mon_cfg.snmp_exporter.devices.dlink.modules
                        }
                    }
                ] + [
                    {
                        targets = [h.ip]
                        labels = {
                            device = h.name
                            device_type = "linux"
                            snmp_modules = mon_cfg.snmp_exporter.standalone_modules
                        }
                    }
                    for h in mon_cfg.standalone_hosts
                ]
                relabel_configs = [
                    {
                        source_labels = ["__address__"]
                        target_label = "__param_target"
                    }
                    {
                        source_labels = ["snmp_modules"]
                        target_label = "__param_module"
                    }
                    {
                        source_labels = ["__param_target"]
                        target_label = "instance"
                    }
                    {
                        target_label = "__address__"
                        replacement = "${mon_cfg.snmp_exporter.helm.release_name}.${mon_cfg.namespace}.svc:9116"
                    }
                ]
            }
        ]
    }, sync={})
    monitoring_app(mon_cfg.snmp_exporter.helm, values={
        fullnameOverride = "snmp-exporter"
        nodeSelector = _config.nodeSelector.worker
        config = snmp_config
        configmapReload.enabled = True
        resources.requests = {
            cpu = "50m"
            memory = "64Mi"
        }
        resources.limits = {
            cpu = "200m"
            memory = "256Mi"
        }
    }, sync={})
    monitoring_app(mon_cfg.grafana.helm, values={
        nodeSelector = _config.nodeSelector.worker
        # Grafana mounts a RWO Longhorn PVC. The chart default RollingUpdate
        # (maxSurge 25%) starts a second pod on another node, which cannot
        # attach the volume while the old pod holds it (Multi-Attach error),
        # deadlocking every Grafana rollout. Recreate terminates the old pod
        # before creating the new one.
        deploymentStrategy = {
            type = "Recreate"
        }
        adminUser = "ref+vault://kv/grafana#adminUser"
        adminPassword = "ref+vault://kv/grafana#adminPassword"
        image.tag = mon_cfg.grafana.helm.app_version
        env.GF_INSTALL_PLUGINS = "victoriametrics-logs-datasource 0.36.1"
        # Wide-range log queries can take >30s; raise the Grafana data proxy
        # timeout from its 30s default.
        "grafana.ini" = {
            dataproxy = {
                timeout = 120
            }
        }
        service = {
            type = "LoadBalancer"
            loadBalancerIP = "172.25.1.5"
        }
        persistence = {
            enabled = True
        }
        dashboardProviders = {
            "dashboardproviders.yaml" = {
                apiVersion = 1
                providers = [
                    {
                        name = "default"
                        orgId = 1
                        folder = ""
                        type = "file"
                        disableDeletion = False
                        editable = True
                        options = {
                            path = "/var/lib/grafana/dashboards/default"
                        }
                    }
                    {
                        name = "extra"
                        orgId = 1
                        folder = ""
                        type = "file"
                        disableDeletion = False
                        editable = True
                        options = {
                            path = "/var/lib/grafana/dashboards/extra"
                        }
                    }
                ]
            }
        }
        dashboardsConfigMaps = {
            extra = "grafana-extra-dashboards"
        }
        dashboards = {
            default = {
                "hwmon-node-exporter" = {
                    gnetId = 24629
                    revision = 1
                    datasource = "VictoriaMetrics"
                }
                "pi-hole-exporter" = {
                    gnetId = 10176
                    revision = 1
                    datasource = "VictoriaMetrics"
                }
                "cert-manager" = {
                    gnetId = 11001
                    revision = 1
                    datasource = "VictoriaMetrics"
                }
                "longhorn-dashboard" = {
                    gnetId = 22705
                    revision = 1
                    datasource = [{
                        name = "DS_PROMETHEUS"
                        value = "VictoriaMetrics"
                    }]
                }
                "litellm" = {
                    gnetId = 24965
                    revision = 2
                    datasource = "VictoriaMetrics"
                }
                "snmp-mikrotik-routeros-lite" = {
                    gnetId = 26041
                    revision = 1
                    # This dashboard references ${DS_PROMETHEUS} inside datasource
                    # objects (multi-line JSON), which the chart's string datasource
                    # rewrite does not touch. Slice mapping rewrites the variable
                    # globally to the VictoriaMetrics datasource UID.
                    datasource = [{
                        name = "DS_PROMETHEUS"
                        value = "vm"
                    }]
                }
                "snmp-mikrotik-monitoring" = {
                    gnetId = 11589
                    revision = 3
                    datasource = "VictoriaMetrics"
                }
                "snmp-interface-detail" = {
                    gnetId = 12492
                    revision = 4
                    # Two panels reference ${DS_PROMETHEUS} in datasource objects;
                    # rewrite to the VictoriaMetrics datasource UID.
                    datasource = [{
                        name = "DS_PROMETHEUS"
                        value = "vm"
                    }]
                }
                "snmp-exporter" = {
                    gnetId = 21962
                    revision = 1
                    datasource = "VictoriaMetrics"
                }
                "snmp-interface-throughput" = {
                    gnetId = 3159
                    revision = 1
                    datasource = "VictoriaMetrics"
                }
                "node-exporter-full" = {
                    gnetId = 1860
                    revision = 45
                    datasource = "VictoriaMetrics"
                }
                "kubernetes-pods" = {
                    gnetId = 6417
                    revision = 1
                    datasource = "VictoriaMetrics"
                }
                "kubernetes-pod-dashboard" = {
                    gnetId = 21298
                    revision = 1
                    datasource = "VictoriaMetrics"
                }
                "kubernetes-monitoring" = {
                    gnetId = 13077
                    revision = 3
                    datasource = "VictoriaMetrics"
                }
                "k8s-views-global" = {
                    gnetId = 15757
                    revision = 43
                    datasource = "VictoriaMetrics"
                }
                "k8s-views-namespaces" = {
                    gnetId = 15758
                    revision = 46
                    datasource = "VictoriaMetrics"
                }
                "k8s-views-nodes" = {
                    gnetId = 15759
                    revision = 40
                    datasource = "VictoriaMetrics"
                }
                "k8s-views-pods" = {
                    gnetId = 15760
                    revision = 39
                    datasource = "VictoriaMetrics"
                }
                "smartctl-exporter" = {
                    gnetId = 22604
                    revision = 4
                    # Panels reference ${DS_PROMETHEUS} in datasource objects;
                    # rewrite to the VictoriaMetrics datasource UID.
                    datasource = [{
                        name = "DS_PROMETHEUS"
                        value = "vm"
                    }]
                }
                "node-mdadm" = {
                    gnetId = 12768
                    # Grafana.com only has revision 1 for this dashboard (the JSON
                    # internal `version` field is 13 and is not the download revision).
                    revision = 1
                    # Old-style string datasource ${DS_VMC_PRODUCTION};
                    # rewrite to the VictoriaMetrics datasource UID.
                    datasource = [{
                        name = "DS_VMC_PRODUCTION"
                        value = "vm"
                    }]
                }
            }
        }
        datasources = {
            "datasources.yaml" = {
                apiVersion = 1
                datasources = [{
                    name = "VictoriaMetrics"
                    type = "prometheus"
                    uid = "vm"
                    access = "proxy"
                    url = "http://${_config.monitoring.vm_single.helm.release_name}-victoria-metrics-single-server.${_config.monitoring.namespace}.svc:8428"
                    isDefault = True
                    editable = True
                }]
            }
            "datasources-victorialogs.yaml" = {
                apiVersion = 1
                # Remove the old provisioned Loki datasource left in Grafana's DB.
                deleteDatasources = [{
                    name = "loki"
                    orgId = 1
                }]
                datasources = [{
                    name = "VictoriaLogs"
                    type = "victoriametrics-logs-datasource"
                    uid = "vlogs"
                    access = "proxy"
                    url = "http://${_config.observability.vlogs.helm.release_name}-victoria-logs-single-server.${_config.observability.namespace}.svc:9428"
                    editable = False
                }]
            }
            "datasources-tempo.yaml" = {
                apiVersion = 1
                datasources = [{
                    name = "tempo"
                    type = "tempo"
                    uid = "tempo"
                    #access = "proxy"
                    url = "http://${_config.observability.tempo.helm.release_name}.${_config.observability.namespace}:3200"
                    editable = True
                    jsonData = {
                        httpMethod = "GET"
                        serviceMap.datasourceUid = "vm"
                        tracesToLogsV2.datasourceUid = "vlogs"
                        tracesToMetrics.datasourceUid = "vm"
                        nodeGraph.enabled = True
                    }
                }]
            }
        }
    }, sync={})
    #streamingEnabled.search = False
    {
        apiVersion = "networking.k8s.io/v1"
        kind = "Ingress"
        metadata = {
            name = "grafana-ingress"
            namespace = mon_cfg.namespace
            annotations = {
                "kubernetes.io/ingress.class" = "nginx"
            }
        }
        spec = {
            tls = [
                {
                    hosts = ["grafana." + _config.cert_manager.managed_domain]
                    secretName = "mansion-net-tls"
                }
            ]
            rules = [
                {
                    host = "grafana." + _config.cert_manager.managed_domain
                    http = {
                        paths = [
                            {
                                path = "/"
                                pathType = "Prefix"
                                backend = {
                                    service = {
                                        name = mon_cfg.grafana.helm.release_name
                                        port = {
                                            number = 80
                                        }
                                    }
                                }
                            }
                        ]
                    }
                }
            ]
        }
    }
    {
        apiVersion = "networking.k8s.io/v1"
        kind = "Ingress"
        metadata = {
            name = "victoria-ingress"
            namespace = mon_cfg.namespace
            annotations = {
                "kubernetes.io/ingress.class" = "nginx"
            }
        }
        spec = {
            tls = [
                {
                    hosts = ["victoria." + _config.cert_manager.managed_domain]
                    secretName = "mansion-net-tls"
                }
            ]
            rules = [
                {
                    host = "victoria." + _config.cert_manager.managed_domain
                    http = {
                        paths = [
                            {
                                path = "/"
                                pathType = "Prefix"
                                backend = {
                                    service = {
                                        name = "${mon_cfg.vm_single.helm.release_name}-victoria-metrics-single-server"
                                        port = {
                                            number = 8428
                                        }
                                    }
                                }
                            }
                        ]
                    }
                }
            ]
        }
    }
    k8s.Secret {
        metadata = {
            name = mon_cfg.alertmanager.secret_name
            namespace = mon_cfg.namespace
        }
        stringData = {
            telegram_bot_token = mon_cfg.notifications.telegram.bot_token
            telegram_chat_id = mon_cfg.notifications.telegram.chat_id
        }
    }
    # Local JSON dashboards live in a plain ConfigMap outside the Grafana
    # Helm values. Embedding them in the Grafana Application values made the
    # Application object + history exceed the etcd request-size limit, so
    # ArgoCD could not persist sync status ("etcdserver: request is too large").
    k8s.ConfigMap {
        metadata = {
            name = "grafana-extra-dashboards"
            namespace = mon_cfg.namespace
        }
        data = {
            # Дашборд gen_ai.* (OTel-метрики litellm): исходник из
            # BerriAI/litellm cookbook dashboard_genai_otel (uid litellm-genai-otel),
            # datasource привязан к VictoriaMetrics (uid vm)
            "litellm-genai-otel.json" = file.read("apps/grafana_data/litellm-genai-otel.json")
            "bird-bgp.json" = file.read("apps/grafana_data/bird-bgp.json")
            "lact-gpu-metrics.json" = file.read("apps/grafana_data/lact-gpu-metrics.json")
            "network-traffic.json" = file.read("apps/grafana_data/network-traffic.json")
            # VictoriaLogs logs dashboard: err/warn/normal counts per 5m +
            # namespace breakdown + recent ERROR/WARN lines (datasource uid vlogs).
            "logs-overview.json" = file.read("apps/grafana_data/logs-overview.json")
        }
    }
    {
        "apiVersion" = "operator.victoriametrics.com/v1beta1"
        "kind" = "VMRule"
        "metadata" = {
            "name" = "vault-restart-alert"
            "namespace" = mon_cfg.namespace
        }
        "spec" = {
            "groups" = [{
                "name" = "vault-restart.rules"
                "rules" = [{
                    "alert" = "VaultPodRestarting"
                    "expr" = "increase(kube_pod_container_status_restarts_total{namespace=\"vault\"}[1h]) > 0"
                    "for" = "0m"
                    "labels" = {
                        "severity" = "critical"
                        "type" = "traceback"
                    }
                    "annotations" = {
                        "summary" = "Vault pod {{ $labels.exported_pod }} restarted"
                        "description" = "Pod {{ $labels.exported_pod }} (container: {{ $labels.exported_container }}) in namespace vault has restarted {{ $value }} time(s) in the last hour"
                    }
                }]
            }]
        }
    }
    # VMServiceScrape for kube-state-metrics
    vm_service_scrape.VMServiceScrape {
        metadata = {
            name = "kube-state-metrics"
            namespace = mon_cfg.namespace
            labels = {
                "app.kubernetes.io/name" = "kube-state-metrics"
            }
        }
        spec = {
            selector.matchLabels = {
                "app.kubernetes.io/name" = "kube-state-metrics"
            }
            endpoints = [{
                port = "http"
                interval = "15s"
            }]
        }
    }
    # VLESS reachability is scraped via the vm-agent `extraScrapeConfigs` job
    # ("vless-tcp") defined in the vm_agent app above. The standalone
    # victoria-metrics-agent helm chart reads a static scrape.yml, NOT the
    # operator's VMServiceScrape CR, so no VMServiceScrape is declared here.
    # --- VLESS reliability alerts ------------------------------------------
    {
        "apiVersion" = "operator.victoriametrics.com/v1beta1"
        "kind" = "VMRule"
        "metadata" = {
            "name" = "vless-tunnel-alerts"
            "namespace" = mon_cfg.namespace
        }
        "spec" = {
            "groups" = [{
                "name" = "vless-tunnel.rules"
                "rules" = [
                    {
                        "alert" = "VlessEndpointUnreachable"
                        "expr" = "probe_success{alert_group=\"vless\", instance=\"${_config.vless_tunnel.server}:${_config.vless_tunnel.server_port}\"} == 0"
                        "for" = "2m"
                        "labels" = {
                            "severity" = "critical"
                            "type" = "tunnel"
                        }
                        "annotations" = {
                            "summary" = "VLESS endpoint ${_config.vless_tunnel.server}:${_config.vless_tunnel.server_port} unreachable from the cluster"
                            "description" = "TCP probe to the REALITY server is failing. Anti-filter traffic falls back to the RU uplink. Check `systemctl status xray-vless` on vpn-nl (Ansible role vless_server)."
                        }
                    },
                    {
                        "alert" = "VlessPodMemoryHigh"
                        # RSS ~1.1Gi idle; warn at 1.5Gi (1610612736). This is the
                        # safety net when NO memory limit is set, and the
                        # early-warning ahead of a generous limit. Tunable; see
                        # the vless_tunnel.k resource decision.
                        "expr" = "container_memory_working_set_bytes{namespace=\"network\", container=\"singbox\", pod=~\"vless-tunnel.*\"} > 1610612736"
                        "for" = "5m"
                        "labels" = {
                            "severity" = "warning"
                            "type" = "tunnel"
                        }
                        "annotations" = {
                            "summary" = "vless-tunnel sing-box RSS above 1.5Gi"
                            "description" = "Resident memory is climbing; an OOM would drop every tunnelled route."
                        }
                    },
                    {
                        "alert" = "VlessPodOOMKilled"
                        "expr" = "increase(container_oom_events_total{namespace=\"network\", container=\"singbox\", pod=~\"vless-tunnel.*\"}[10m]) > 0"
                        "for" = "0m"
                        "labels" = {
                            "severity" = "critical"
                            "type" = "tunnel"
                        }
                        "annotations" = {
                            "summary" = "vless-tunnel container was OOMKilled"
                            "description" = "The sing-box container hit its memory limit; routes were unreachable until reschedule."
                        }
                    }
                ]
            }]
        }
    }
    # Disk health/errors alerts. Labels alert_group=disk route these alerts to
    # the disk-traceback Telegram receiver in Alertmanager.
    {
        "apiVersion" = "operator.victoriametrics.com/v1beta1"
        "kind" = "VMRule"
        "metadata" = {
            "name" = "disk-alerts"
            "namespace" = mon_cfg.namespace
        }
        "spec" = {
            "groups" = [
                {
                    "name" = "disk-smart.rules"
                    "rules" = [
                        {
                            "alert" = "DiskSmartStatusFailing"
                            "expr" = "smartctl_device_smart_status != 1"
                            "for" = "1m"
                            "labels" = {
                                "severity" = "critical"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "SMART status failed on {{ $labels.node }} {{ $labels.device }}"
                                "description" = "smartctl reports failing overall SMART health status for {{ $labels.device }} ({{ $labels.model_name }}, serial {{ $labels.serial_number }}) on node {{ $labels.node }}. Replace the disk or investigate cabling/controller."
                            }
                        },
                        {
                            "alert" = "DiskSmartCriticalWarning"
                            "expr" = "smartctl_device_critical_warning > 0"
                            "for" = "1m"
                            "labels" = {
                                "severity" = "critical"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "NVMe critical warning on {{ $labels.node }} {{ $labels.device }}"
                                "description" = "Disk controller reports critical warning value {{ $value }} for {{ $labels.device }} on node {{ $labels.node }}. Check NVMe SMART logs immediately."
                            }
                        },
                        {
                            "alert" = "DiskSmartMediaErrors"
                            "expr" = "smartctl_device_media_errors > 0"
                            "for" = "1m"
                            "labels" = {
                                "severity" = "critical"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "Media errors detected on {{ $labels.node }} {{ $labels.device }}"
                                "description" = "SMART/NVMe media error count is {{ $value }} for {{ $labels.device }} on node {{ $labels.node }}. Data corruption risk; inspect drive health and backups."
                            }
                        },
                        {
                            "alert" = "DiskSmartAvailableSpareLow"
                            "expr" = "smartctl_device_available_spare < smartctl_device_available_spare_threshold"
                            "for" = "1m"
                            "labels" = {
                                "severity" = "warning"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "NVMe available spare below threshold on {{ $labels.node }} {{ $labels.device }}"
                                "description" = "Available spare is below the drive threshold for {{ $labels.device }} on node {{ $labels.node }}. Plan drive replacement."
                            }
                        },
                        {
                            "alert" = "DiskSmartTemperatureWarning"
                            "expr" = "(avg_over_time(smartctl_device_temperature{temperature_type=\"current\"}[5m]) unless on (instance, device, node) smartctl_device_temperature{temperature_type=\"drive_trip\"}) > 60"
                            "for" = "1m"
                            "labels" = {
                                "severity" = "warning"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "Disk temperature above 60C on {{ $labels.node }} {{ $labels.device }}"
                                "description" = "Average disk temperature is {{ $value }}C for {{ $labels.device }} on node {{ $labels.node }}. Check airflow and disk cooling."
                            }
                        },
                        {
                            "alert" = "DiskSmartTemperatureCritical"
                            "expr" = "(max_over_time(smartctl_device_temperature{temperature_type=\"current\"}[5m]) unless on (instance, device, node) smartctl_device_temperature{temperature_type=\"drive_trip\"}) > 70"
                            "for" = "1m"
                            "labels" = {
                                "severity" = "critical"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "Disk temperature above 70C on {{ $labels.node }} {{ $labels.device }}"
                                "description" = "Disk temperature reached {{ $value }}C for {{ $labels.device }} on node {{ $labels.node }}. Thermal throttling or failure risk."
                            }
                        },
                        {
                            "alert" = "DiskSmartTemperatureOverTrip"
                            # drive_trip is 0 for virtual iSCSI disks (no real trip threshold);
                            # require a positive trip threshold to avoid false positives.
                            "expr" = "max_over_time(smartctl_device_temperature{temperature_type=\"current\"}[10m]) >= on(device, instance, node) (smartctl_device_temperature{temperature_type=\"drive_trip\"} > 0)"
                            "for" = "0m"
                            "labels" = {
                                "severity" = "critical"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "Disk temperature over trip value on {{ $labels.node }} {{ $labels.device }}"
                                "description" = "Disk temperature on {{ $labels.device }} (node {{ $labels.node }}) reached the drive trip threshold. Investigate cooling immediately."
                            }
                        },
                        {
                            "alert" = "DiskInterfaceSpeedDegraded"
                            "expr" = "smartctl_device_interface_speed{speed_type=\"current\"} != on(device, instance, node) smartctl_device_interface_speed{speed_type=\"max\"}"
                            "for" = "1m"
                            "labels" = {
                                "severity" = "warning"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "Disk link speed below maximum on {{ $labels.node }} {{ $labels.device }}"
                                "description" = "Disk {{ $labels.device }} on node {{ $labels.node }} linked below its negotiated maximum interface speed. Check cable, connector or backplane."
                            }
                        },
                        {
                            "alert" = "DiskNvmePercentageUsedHigh"
                            "expr" = "smartctl_device_percentage_used > 90"
                            "for" = "10m"
                            "labels" = {
                                "severity" = "warning"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "NVMe wear level above 90% on {{ $labels.node }} {{ $labels.device }}"
                                "description" = "NVMe percentage used is {{ $value }}% for {{ $labels.device }} on node {{ $labels.node }}. Plan drive replacement."
                            }
                        },
                        {
                            "alert" = "DiskSataReallocatedSectors"
                            "expr" = "smartctl_device_attribute{attribute_name=\"Reallocated_Sector_Ct\", attribute_value_type=\"raw\"} > 0"
                            "for" = "5m"
                            "labels" = {
                                "severity" = "warning"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "Reallocated sectors on {{ $labels.node }} {{ $labels.device }}"
                                "description" = "SATA disk {{ $labels.device }} on node {{ $labels.node }} reports {{ $value }} reallocated sectors (SMART attribute 5). Monitor growth and consider replacement."
                            }
                        },
                        {
                            "alert" = "DiskSataPendingSectors"
                            "expr" = "smartctl_device_attribute{attribute_name=\"Current_Pending_Sector\", attribute_value_type=\"raw\"} > 0"
                            "for" = "1m"
                            "labels" = {
                                "severity" = "critical"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "Pending sectors on {{ $labels.node }} {{ $labels.device }}"
                                "description" = "SATA disk {{ $labels.device }} on node {{ $labels.node }} has {{ $value }} unstable pending sectors awaiting reallocation. Back up data and replace the disk."
                            }
                        },
                        {
                            "alert" = "DiskSataOfflineUncorrectable"
                            "expr" = "smartctl_device_attribute{attribute_name=\"Offline_Uncorrectable\", attribute_value_type=\"raw\"} > 0"
                            "for" = "1m"
                            "labels" = {
                                "severity" = "critical"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "Offline uncorrectable sectors on {{ $labels.node }} {{ $labels.device }}"
                                "description" = "SATA disk {{ $labels.device }} on node {{ $labels.node }} reports {{ $value }} offline uncorrectable sectors. Data loss risk; replace the disk."
                            }
                        },
                        {
                            "alert" = "DiskSataCrcErrors"
                            "expr" = "smartctl_device_attribute{attribute_name=~\"(UDMA_)?CRC_Error_Count\", attribute_value_type=\"raw\"} > 0"
                            "for" = "5m"
                            "labels" = {
                                "severity" = "warning"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "CRC errors on {{ $labels.node }} {{ $labels.device }}"
                                "description" = "SATA disk {{ $labels.device }} on node {{ $labels.node }} reports {{ $value }} CRC errors (SMART attribute 199). Check the SATA cable, connector, power or controller; replace the disk if errors keep growing."
                            }
                        },
                        {
                            "alert" = "DiskSataCommandTimeouts"
                            "expr" = "smartctl_device_attribute{attribute_name=\"Command_Timeout\", attribute_value_type=\"raw\"} > 0"
                            "for" = "5m"
                            "labels" = {
                                "severity" = "warning"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "SATA command timeouts on {{ $labels.node }} {{ $labels.device }}"
                                "description" = "SATA disk {{ $labels.device }} on node {{ $labels.node }} reports Command_Timeout raw={{ $value }} (SMART attribute 188; value may pack several 16-bit counters). Check cabling/controller and disk health."
                            }
                        },
                        {
                            "alert" = "DiskSataReportedUncorrect"
                            "expr" = "smartctl_device_attribute{attribute_name=\"Reported_Uncorrect\", attribute_value_type=\"raw\"} > 0"
                            "for" = "5m"
                            "labels" = {
                                "severity" = "warning"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "Reported uncorrectable errors on {{ $labels.node }} {{ $labels.device }}"
                                "description" = "SATA disk {{ $labels.device }} on node {{ $labels.node }} reports {{ $value }} uncorrectable errors (SMART attribute 187). Historical counter — watch for growth and verify backups."
                            }
                        },
                        {
                            "alert" = "DiskSataEndToEndError"
                            "expr" = "smartctl_device_attribute{attribute_name=\"End-to-End_Error\", attribute_value_type=\"raw\"} > 0"
                            "for" = "5m"
                            "labels" = {
                                "severity" = "warning"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "End-to-end errors on {{ $labels.node }} {{ $labels.device }}"
                                "description" = "SATA disk {{ $labels.device }} on node {{ $labels.node }} reports {{ $value }} end-to-end errors (SMART attribute 184). Check cabling/controller and plan replacement."
                            }
                        },
                        {
                            "alert" = "DiskSataRuntimeBadBlock"
                            "expr" = "smartctl_device_attribute{attribute_name=\"Runtime_Bad_Block\", attribute_value_type=\"raw\"} > 0"
                            "for" = "5m"
                            "labels" = {
                                "severity" = "warning"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "Runtime bad blocks on {{ $labels.node }} {{ $labels.device }}"
                                "description" = "SATA disk {{ $labels.device }} on node {{ $labels.node }} reports {{ $value }} runtime bad blocks (SMART attribute 183). Back up data and inspect the disk."
                            }
                        },
                        {
                            "alert" = "DiskSmartctlExitStatus"
                            "expr" = "smartctl_device_smartctl_exit_status > 0"
                            "for" = "5m"
                            "labels" = {
                                "severity" = "warning"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "smartctl exits non-zero on {{ $labels.node }} {{ $labels.device }}"
                                "description" = "smartctl exited with status {{ $value }} for {{ $labels.device }} on node {{ $labels.node }} (bitmask: 2=device open failed, 4=SMART command failed, 8=health status failed, etc.). Check the exporter logs and disk connectivity."
                            }
                        },
                        {
                            "alert" = "DiskSmartExporterDown"
                            "expr" = "up{job=~\"smartctl-exporter.*\"} == 0"
                            "for" = "5m"
                            "labels" = {
                                "severity" = "warning"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "smartctl exporter is down on {{ $labels.node }}"
                                "description" = "The smartctl-exporter target for node {{ $labels.node }} is not being scraped successfully. Disk SMART monitoring is unavailable until it recovers."
                            }
                        },
                        {
                            "alert" = "DiskSmartNoMetrics"
                            "expr" = "absent(smartctl_device_smart_status)"
                            "for" = "10m"
                            "labels" = {
                                "severity" = "warning"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "No SMART metrics received from smartctl-exporter"
                                "description" = "No smartctl_device_smart_status series are present in VictoriaMetrics. Check the smartctl-exporter DaemonSet and scrape job."
                            }
                        }
                    ]
                },
                {
                    "name" = "disk-filesystem.rules"
                    "rules" = [
                        {
                            "alert" = "DiskFilesystemDeviceError"
                            "expr" = "node_filesystem_device_error{device=~\"/dev/.+\", mountpoint!~\"^/(var/lib/kubelet|run)/.*\"} == 1"
                            "for" = "2m"
                            "labels" = {
                                "severity" = "critical"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "Filesystem device error on {{ $labels.node }} {{ $labels.mountpoint }}"
                                "description" = "Error stat-ing filesystem {{ $labels.mountpoint }} (device {{ $labels.device }}) on node {{ $labels.node }}. Check kernel logs and storage health."
                            }
                        },
                        {
                            "alert" = "DiskFilesystemReadOnly"
                            "expr" = "node_filesystem_readonly{device=~\"/dev/.+\", mountpoint!~\"^/(var/lib/kubelet|run)/.*\"} == 1"
                            "for" = "2m"
                            "labels" = {
                                "severity" = "critical"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "Filesystem became read-only on {{ $labels.node }} {{ $labels.mountpoint }}"
                                "description" = "Filesystem {{ $labels.mountpoint }} (device {{ $labels.device }}) on node {{ $labels.node }} is mounted read-only. Likely disk or filesystem error."
                            }
                        },
                        {
                            "alert" = "DiskFilesystemLowSpaceWarning"
                            "expr" = "node_filesystem_avail_bytes{device=~\"/dev/.+\", mountpoint!~\"^/(var/lib/kubelet|run)/.*\"} / node_filesystem_size_bytes{device=~\"/dev/.+\", mountpoint!~\"^/(var/lib/kubelet|run)/.*\"} < 0.20"
                            "for" = "10m"
                            "labels" = {
                                "severity" = "warning"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "Low disk space on {{ $labels.node }} {{ $labels.mountpoint }}"
                                "description" = "Filesystem {{ $labels.mountpoint }} on node {{ $labels.node }} has less than 20% free space (ratio {{ $value }})."
                            }
                        },
                        {
                            "alert" = "DiskFilesystemLowSpaceCritical"
                            "expr" = "node_filesystem_avail_bytes{device=~\"/dev/.+\", mountpoint!~\"^/(var/lib/kubelet|run)/.*\"} / node_filesystem_size_bytes{device=~\"/dev/.+\", mountpoint!~\"^/(var/lib/kubelet|run)/.*\"} < 0.10"
                            "for" = "2m"
                            "labels" = {
                                "severity" = "critical"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "Disk almost full on {{ $labels.node }} {{ $labels.mountpoint }}"
                                "description" = "Filesystem {{ $labels.mountpoint }} on node {{ $labels.node }} has less than 10% free space (ratio {{ $value }})."
                            }
                        },
                        {
                            "alert" = "DiskFilesystemLowInodes"
                            "expr" = "node_filesystem_files_free{device=~\"/dev/.+\", mountpoint!~\"^/(var/lib/kubelet|run)/.*\"} / node_filesystem_files{device=~\"/dev/.+\", mountpoint!~\"^/(var/lib/kubelet|run)/.*\"} < 0.10 and node_filesystem_files{device=~\"/dev/.+\", mountpoint!~\"^/(var/lib/kubelet|run)/.*\"} > 0"
                            "for" = "2m"
                            "labels" = {
                                "severity" = "critical"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "Low inodes on {{ $labels.node }} {{ $labels.mountpoint }}"
                                "description" = "Filesystem {{ $labels.mountpoint }} on node {{ $labels.node }} has less than 10% free inodes (ratio {{ $value }})."
                            }
                        },
                        {
                            "alert" = "DiskFilesystemWillFillIn24h"
                            "expr" = "predict_linear(node_filesystem_avail_bytes{device=~\"/dev/.+\", mountpoint!~\"^/(var/lib/kubelet|run)/.*\"}[3h], 86400) <= 0 and node_filesystem_avail_bytes{device=~\"/dev/.+\", mountpoint!~\"^/(var/lib/kubelet|run)/.*\"} > 0 and node_filesystem_readonly{device=~\"/dev/.+\", mountpoint!~\"^/(var/lib/kubelet|run)/.*\"} == 0"
                            "for" = "10m"
                            "labels" = {
                                "severity" = "warning"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "Filesystem may fill within 24h on {{ $labels.node }} {{ $labels.mountpoint }}"
                                "description" = "Filesystem {{ $labels.mountpoint }} on node {{ $labels.node }} is predicted to run out of space within 24 hours at the current write rate."
                            }
                        }
                    ]
                },
                {
                    "name" = "disk-raid.rules"
                    "rules" = [
                        {
                            "alert" = "DiskSoftwareRaidDegraded"
                            "expr" = "node_md_degraded > 0"
                            "for" = "2m"
                            "labels" = {
                                "severity" = "critical"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "Software RAID degraded on {{ $labels.node }} {{ $labels.device }}"
                                "description" = "MD RAID array {{ $labels.device }} on node {{ $labels.node }} is degraded. Check failed member disks and rebuild status."
                            }
                        },
                        {
                            "alert" = "DiskSoftwareRaidDiskFailure"
                            "expr" = "node_md_disks{state=\"failed\"} > 0"
                            "for" = "2m"
                            "labels" = {
                                "severity" = "critical"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "Software RAID member disk failed on {{ $labels.node }} {{ $labels.device }}"
                                "description" = "MD RAID array {{ $labels.device }} on node {{ $labels.node }} has failed member disks. Replace the failed disk and rebuild."
                            }
                        },
                        {
                            "alert" = "DiskSoftwareRaidInsufficientDrives"
                            "expr" = "(node_md_disks_required - ignoring(state) node_md_disks{state=\"active\"}) > 0"
                            "for" = "2m"
                            "labels" = {
                                "severity" = "critical"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "Software RAID insufficient active drives on {{ $labels.node }} {{ $labels.device }}"
                                "description" = "MD RAID array {{ $labels.device }} on node {{ $labels.node }} has fewer active drives than required."
                            }
                        },
                        {
                            "alert" = "DiskSoftwareRaidNotActive"
                            "expr" = "node_md_state{state=\"active\"} == 0"
                            "for" = "2m"
                            "labels" = {
                                "severity" = "critical"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "Software RAID array not active on {{ $labels.node }} {{ $labels.device }}"
                                "description" = "MD RAID array {{ $labels.device }} on node {{ $labels.node }} is not in active state."
                            }
                        }
                    ]
                },
                {
                    "name" = "disk-io.rules"
                    "rules" = [
                        {
                            "alert" = "DiskIoBusyHigh"
                            "expr" = "rate(node_disk_io_time_seconds_total{device=~\"^(sd|nvme|vd|hd|md)[a-z0-9]+\"}[5m]) > 0.8"
                            "for" = "5m"
                            "labels" = {
                                "severity" = "warning"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "Disk busy time > 80% on {{ $labels.node }} {{ $labels.device }}"
                                "description" = "Disk {{ $labels.device }} on node {{ $labels.node }} is busy more than 80% of the time (rate {{ $value }}). Check storage performance."
                            }
                        },
                        {
                            "alert" = "DiskIoSaturation"
                            "expr" = "rate(node_disk_io_time_weighted_seconds_total{device=~\"^(sd|nvme|vd|hd|md)[a-z0-9]+\"}[5m]) > 10"
                            "for" = "5m"
                            "labels" = {
                                "severity" = "warning"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "Disk IO saturation on {{ $labels.node }} {{ $labels.device }}"
                                "description" = "Weighted disk I/O time on {{ $labels.device }} (node {{ $labels.node }}) indicates a growing request queue ({{ $value }})."
                            }
                        },
                        {
                            "alert" = "DiskReadLatencyHigh"
                            "expr" = "(rate(node_disk_read_time_seconds_total{device=~\"^(sd|nvme|vd|hd|md)[a-z0-9]+\"}[1m]) / rate(node_disk_reads_completed_total{device=~\"^(sd|nvme|vd|hd|md)[a-z0-9]+\"}[1m]) > 0.1) and rate(node_disk_reads_completed_total{device=~\"^(sd|nvme|vd|hd|md)[a-z0-9]+\"}[1m]) > 0"
                            "for" = "2m"
                            "labels" = {
                                "severity" = "warning"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "High disk read latency on {{ $labels.node }} {{ $labels.device }}"
                                "description" = "Average disk read latency on {{ $labels.device }} (node {{ $labels.node }}) is above 100ms ({{ $value }}s)."
                            }
                        },
                        {
                            "alert" = "DiskWriteLatencyHigh"
                            "expr" = "(rate(node_disk_write_time_seconds_total{device=~\"^(sd|nvme|vd|hd|md)[a-z0-9]+\"}[1m]) / rate(node_disk_writes_completed_total{device=~\"^(sd|nvme|vd|hd|md)[a-z0-9]+\"}[1m]) > 0.1) and rate(node_disk_writes_completed_total{device=~\"^(sd|nvme|vd|hd|md)[a-z0-9]+\"}[1m]) > 0"
                            "for" = "2m"
                            "labels" = {
                                "severity" = "warning"
                                "alert_group" = "disk"
                                "type" = "disk"
                            }
                            "annotations" = {
                                "summary" = "High disk write latency on {{ $labels.node }} {{ $labels.device }}"
                                "description" = "Average disk write latency on {{ $labels.device }} (node {{ $labels.node }}) is above 100ms ({{ $value }}s)."
                            }
                        }
                    ]
                }
            ]
        }
    }
    # VictoriaLogs alert rules evaluated by a standalone vmalert instance
    # configured with the LogsQL stats APIs (the Prometheus VMAlert CR below
    # only evaluates MetricsQL rules from VMRule objects).
    k8s.ConfigMap {
        metadata = {
            name = "vlogs-rules"
            namespace = mon_cfg.namespace
        }
        data = {
            "logs-alerts.yaml" = file.read("apps/vlogs_data/logs-alerts.yaml")
        }
    }
    apps.Deployment {
        metadata = {
            name = "vmalert-vlogs"
            namespace = mon_cfg.namespace
            labels.app = "vmalert-vlogs"
        }
        spec = {
            replicas = 1
            selector.matchLabels.app = "vmalert-vlogs"
            template = {
                metadata.labels.app = "vmalert-vlogs"
                spec = {
                    nodeSelector = _config.nodeSelector.worker
                    containers = [{
                        name = "vmalert"
                        image = "victoriametrics/vmalert:v1.148.0"
                        args = [
                            "-rule=/etc/vmalert/logs-alerts.yaml"
                            "-datasource.url=http://${_config.observability.vlogs.helm.release_name}-victoria-logs-single-server.${_config.observability.namespace}.svc:9428"
                            "-notifier.url=http://alertmanager.${mon_cfg.namespace}.svc:9093"
                            "-remoteWrite.url=http://${mon_cfg.vm_single.helm.release_name}-victoria-metrics-single-server.${mon_cfg.namespace}.svc:8428"
                            "-remoteRead.url=http://${mon_cfg.vm_single.helm.release_name}-victoria-metrics-single-server.${mon_cfg.namespace}.svc:8428"
                            "-rule.defaultRuleType=vlogs"
                            "-httpListenAddr=:8880"
                        ]
                        ports = [{
                            name = "http"
                            containerPort = 8880
                            protocol = "TCP"
                        }]
                        volumeMounts = [{
                            name = "rules"
                            mountPath = "/etc/vmalert"
                            readOnly = True
                        }]
                        resources = {
                            requests = {
                                cpu = "50m"
                                memory = "128Mi"
                            }
                            limits = {
                                cpu = "200m"
                                memory = "256Mi"
                            }
                        }
                    }]
                    volumes = [{
                        name = "rules"
                        configMap.name = "vlogs-rules"
                    }]
                }
            }
        }
    }
    # VMAlert turns VMRule objects into Alertmanager notifications. Without it
    # the VMRule CRs applied by ArgoCD are inert. It selects all VMRules in the
    # monitoring namespace and sends them to the existing Alertmanager service.
    {
        "apiVersion" = "operator.victoriametrics.com/v1beta1"
        "kind" = "VMAlert"
        "metadata" = {
            "name" = "vmalert"
            "namespace" = mon_cfg.namespace
        }
        "spec" = {
            "replicas" = 1
            "image" = {
                "repository" = "victoriametrics/vmalert"
                "tag" = "v1.148.0"
            }
            "datasource" = {
                "url" = "http://${mon_cfg.vm_single.helm.release_name}-victoria-metrics-single-server.${mon_cfg.namespace}.svc:8428"
            }
            "notifiers" = [{
                "url" = "http://alertmanager.${mon_cfg.namespace}.svc:9093"
            }]
            "evaluationInterval" = "30s"
            "ruleNamespaceSelector" = {
                "matchNames" = [mon_cfg.namespace]
            }
            "resources" = {
                "requests" = {
                    "cpu" = "50m"
                    "memory" = "128Mi"
                }
                "limits" = {
                    "cpu" = "200m"
                    "memory" = "256Mi"
                }
            }
            "nodeSelector" = _config.nodeSelector.worker
        }
    }
]
