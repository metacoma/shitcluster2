import k8s.api.core.v1 as k8s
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
            # VLESS endpoint reachability: TCP probe through the blackbox exporter
            # (tcp_connect module added above). Emits probe_success for the REALITY
            # server the tunnel dials; losing it is the outage that motivated this
            # work. This vm-agent is the victoria-metrics-agent HELM chart with a
            # static scrape.yml, so it reads extraScrapeConfigs here (NOT the
            # operator's VMServiceScrape CRs). Address sourced from config.k.
            # NOTE: alerting on probe_success==0 needs a rules engine; there is no
            # vmalert in this cluster yet (see the reliability note in the PR).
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
            "datasources-loki.yaml" = {
                apiVersion = 1
                datasources = [{
                    name = "loki"
                    type = "loki"
                    uid = "loki"
                    access = "proxy"
                    url = "http://${_config.observability.loki.helm.release_name}.${_config.observability.namespace}:3100"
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
                        tracesToLogsV2.datasourceUid = "loki"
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
]
