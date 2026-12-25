_ssh_tunnel_namespace = "network"

config = {
    k8s_domain = "k8s.mansion.shitcluster.io"
    storageClass = "longhorn"
    argocd = {
        namespace = "argocd"
    }
    nodeSelector = {
        worker = {
            "node-role.kubernetes.io/worker": ""
        }
        controller = {
            "node-role.kubernetes.io/control-plane": ""
        }
    }
    nodeAffinity = {
        requiredDuringSchedulingIgnoredDuringExecution.nodeSelectorTerms = [{
            matchExpressions = [{
                key = "node-role.kubernetes.io/worker"
                operator = "Exists"
            }]
        }]
    }
    ssh_tunnel = {
        ssh_args = """-o Compression=no \
      -o UserKnownHostsFile=/dev/null \
      -o StrictHostKeyChecking=no \
      -o Ciphers=chacha20-poly1305@openssh.com  \
      -o MACs=umac-128-etm@openssh.com \
      -o KexAlgorithms=curve25519-sha256 \
      -o TCPKeepAlive=yes \
      -o ServerAliveInterval=15 \
      -o ServerAliveCountMax=3 \
      -o ExitOnForwardFailure=yes \
    """
        namespace = _ssh_tunnel_namespace
        container_image = "nicolaka/netshoot:latest"
        endpoints = [
            {
                host_network = {
                    #type = "bridge"
                    bridge = "br-public"
                    ip = "172.25.220.2/16"
                    gw = "172.25.0.1"
                }
                name = "nl0"
                country = "NL"
                ssh = {
                    user = "ref+vault://kv/vpn_nl#ssh_user"
                    host = "ref+vault://kv/vpn_nl#ssh_host"
                    private_key = "ref+vault://kv/vpn_nl#ssh_private_key_base64"
                }
                local_addr = "10.50.0.2/24"
                remote_addr = "10.50.0.1/24"
                remote_tun = "tun5"
            }
        ]
    }
    monitoring = {
        notifications = {
            telegram = {
                bot_token = "ref+vault://kv/monitoring#telegram_bot_token"
                chat_id = "ref+vault://kv/monitoring#telegram_chat_id"
            }
        }
        namespace = "monitoring"
        # Non-Kubernetes hosts exposing snmpd and smartctl_exporter on their
        # management IPs (managed by ansible/standalone/agents.yml).
        standalone_hosts = [
            {name = "mcmp10", ip = "172.24.0.28"}
            {name = "hw0076", ip = "172.24.0.2"}
        ]
        alertmanager = {
            secret_name = "alert-manager"
            helm = {
                release_name = "alertmanager"
                chart_version = "1.30.0"
                app_version = "v0.30.0"
                repo = "https://prometheus-community.github.io/helm-charts"
                chart_name = "alertmanager"
            }
        }
        kube_state_metrics = {
            helm = {
                release_name = "kube-state-metrics"
                chart_version = "7.0.0"
                app_version = "2.10.0"
                repo = "https://prometheus-community.github.io/helm-charts"
                chart_name = "kube-state-metrics"
            }
        }
        node_exporter = {
            helm = {
                release_name = "node-exporter"
                chart_version = "4.49.2"
                app_version = "1.10.2"
                repo = "https://prometheus-community.github.io/helm-charts"
                chart_name = "prometheus-node-exporter"
            }
        }
        smartctl_exporter = {
            # The Helm chart still owns the Service/labels; its auto-scanning
            # DaemonSet is pinned to an impossible nodeSelector in monitoring.k
            # because smartctl --scan picks up Longhorn IET VIRTUAL-DISK block
            # devices. The real DaemonSet is declared in monitoring.k with a
            # wrapper that exports only physical disks.
            helm = {
                release_name = "smartctl-exporter"
                chart_version = "0.20.1"
                app_version = "v0.15.0"
                repo = "https://prometheus-community.github.io/helm-charts"
                chart_name = "prometheus-smartctl-exporter"
            }
            image = "quay.io/prometheuscommunity/smartctl-exporter:v0.15.0"
            # Port used by the systemd smartctl_exporter on standalone hosts.
            standalone_port = 9633
        }
        blackbox_exporter = {
            helm = {
                release_name = "blackbox-exporter"
                chart_version = "11.6.1"
                app_version = "v0.28.0"
                repo = "https://prometheus-community.github.io/helm-charts"
                chart_name = "prometheus-blackbox-exporter"
            }
        }
        vm_operator = {
            helm = {
                release_name = "vm-operator"
                chart_version = "0.57.1"
                app_version = "v0.66.1"
                repo = "https://victoriametrics.github.io/helm-charts/"
                chart_name = "victoria-metrics-operator"
            }
        }
        vm_single = {
            helm = {
                release_name = "vm-single"
                chart_version = "0.43.0"
                app_version = "v1.148.0"
                repo = "https://victoriametrics.github.io/helm-charts/"
                chart_name = "victoria-metrics-single"
            }
        }
        vm_agent = {
            helm = {
                release_name = "vm-agent"
                chart_version = "0.28.0"
                app_version = "v1.132.0"
                repo = "https://victoriametrics.github.io/helm-charts/"
                chart_name = "victoria-metrics-agent"
            }
        }
        snmp_exporter = {
            helm = {
                release_name = "snmp-exporter"
                chart_version = "9.22.0"
                app_version = "v0.31.0"
                repo = "https://prometheus-community.github.io/helm-charts"
                chart_name = "prometheus-snmp-exporter"
            }
            community = "ref+vault://kv/snmp#community"
            scrape_interval = "30s"
            scrape_timeout = "20s"
            # Modules for the Linux standalone hosts (net-snmp supports these).
            standalone_modules = "if_mib,system,hrDevice,hrStorage"
            devices = {
                openwrt = {
                    name = "openwrt-usadba"
                    target = "172.24.0.1"
                    kind = "openwrt"
                    modules = "if_mib,system"
                }
                mikrotik = {
                    name = "mikrotik-switch2"
                    target = "172.24.0.5"
                    kind = "mikrotik"
                    modules = "if_mib,system,hrDevice,hrStorage,mikrotik"
                }
                dlink = {
                    name = "dlink-sw0"
                    target = "172.24.0.6"
                    kind = "dlink"
                    modules = "if_mib,system"
                }
            }
        }
        grafana = {
            helm = {
                repo = "https://grafana.github.io/helm-charts"
                release_name = "grafana"
                chart_version = "10.5.15"
                app_version = "12.3.1"
                chart_name = "grafana"
            }
        }
    }
    observability = {
        namespace = "observability"
        vlogs = {
            helm = {
                repo = "https://victoriametrics.github.io/helm-charts/"
                release_name = "vls"
                chart_version = "0.13.15"
                app_version = "v1.56.0"
                chart_name = "victoria-logs-single"
            }
        }
        tempo = {
            helm = {
                repo = "https://grafana.github.io/helm-charts"
                release_name = "tempo"
                chart_version = "1.24.1"
                app_version = "2.9.0"
                chart_name = "tempo"
            }
        }
        otlp = {
            ingress_host = "otlp.ref+vault://kv/spaceship_dns#managed_domain"
            helm = {
                repo = "https://open-telemetry.github.io/opentelemetry-helm-charts"
                release_name = "otlp"
                chart_version = "0.142.0"
                app_version = "0.142.0"
                chart_name = "opentelemetry-collector"
            }
        }
    }
    istio = {
        namespace = "istio-system"
        gateway_lb = "172.25.1.6"
        helm = {
            istio_base = {
                chart_name = "base"
                repo = "https://istio-release.storage.googleapis.com/charts"
                chart_version = "1.28.1"
                app_version = "1.28.1"
                release_name = "istio-base"
            }
            istiod = {
                chart_name = "istiod"
                repo = "https://istio-release.storage.googleapis.com/charts"
                app_version = "1.28.1"
                chart_version = "1.28.1"
                release_name = "istiod"
            }
            gateway = {
                chart_name = "gateway"
                repo = "https://istio-release.storage.googleapis.com/charts"
                app_version = "1.28.1"
                chart_version = "1.28.1"
                release_name = "istio-ingressgateway"
            }
        }
    }
    knative = {
        domain = "kn.public.mansion.shitcluster.io"
        operator = {
            namespace = "knative-operator"
            helm = {
                chart = "knative-operator"
                repo = "https://knative.github.io/operator"
                release_name = "knative-operator"
                version = "1.20.0"
                app_version = "v1.20.0"
            }
        }
        eventing = {
            namespace = "knative-eventing"
            version = "1.20.0"
        }
        serving = {
            namespace = "knative-serving"
            version = "1.20.0"
        }
    }
    nats = {
        namespace = "nats"
        users = {
            root = {
                username = "ref+vault://kv/nats#root_user+"
                password = "ref+vault://kv/nats#root_password+"
            }
            sys = {
                username = "ref+vault://kv/nats#sys_user+"
                password = "ref+vault://kv/nats#sys_password+"
            }
        }
        helm = {
            chart = "nats"
            repo = "https://nats-io.github.io/k8s/helm/charts/"
            release_name = "nats"
            version = "2.12.4"
            app_version = "2.12.4"
        }
    }
    vector = {
        namespace = "vector"
        configMapFiles = {
            "vector-exceptions" = {
                "parser.lua" = "apps/vector_data/parsers/parser.lua"
                "python.lua" = "apps/vector_data/parsers/python.lua"
            }
        }
        vector = {
            helm = {
                chart_name = "vector"
                repo = "https://helm.vector.dev"
                release_name = "vector"
                chart_version = "0.49.0"
                app_version = "0.52.0-distroless-libc"
            }
        }
    }
    ingress_nginx = {
        namespace = "ingress-nginx"
        ingress_lb = "172.25.1.1"
        helm = {
            chart_name = "ingress-nginx"
            repo = "https://kubernetes.github.io/ingress-nginx"
            release_name = "ingress-nginx"
            chart_version = "4.15.1"
            app_version = "1.12.0"
        }
    }
    wireguard = {
        namespace = "network"
        lb_ip = "172.25.1.7"
        port = 51820
        server_address = "10.30.0.1/24"
        server_cidr = "10.30.0.0/24"
    }
    dnscrypt_proxy = {
        namespace = "network"
        helm = {
            chart_name = "dnscrypt-proxy"
            repo = "https://charts.obeone.cloud"
            release_name = "dnscrypt-proxy"
            chart_version = "1.4.5"
        }
    }
    pihole = {
        namespace = "network"
        helm = {
            chart_name = "pihole"
            repo = "https://mojo2600.github.io/pihole-kubernetes/"
            release_name = "pihole"
            chart_version = "2.38.0"
        }
        loadBalancerIP = "172.25.1.9"
        upstreamDns = "172.25.1.8"
        adminPassword = "ref+vault://kv/pihole#adminPassword"
    }
    vless_tunnel = {
        namespace = "network"
        image = "docker.io/metacoma/vless-xhttp-sing-box-lx@sha256:268b4237e402755f9889a4d198492a19ecb9ec0369c491b314017f12927e619c"
        server = "172.233.47.9"
        server_port = 443
        config_revision = "4"
        # Memory limit is intentionally GENEROUS (2Gi vs ~1.1Gi observed RSS): the
        # tunnel carries ~21k router routes, so an OOMKill makes them unreachable
        # until reschedule and traffic falls back to the RU uplink. requests cover
        # scheduling on the control-plane node; a high-RSS alert (see monitoring.k
        # VMRule, inert until a rules engine exists) is the early warning.
        resources = {
            requests = {
                cpu = "100m"
                memory = "1Gi"
            }
            limits = {
                cpu = "2"
                memory = "2Gi"
            }
        }
        tun_address = "10.70.0.1/24"
        tun_cidr = "10.70.0.0/24"
        public = {
            ip = "172.25.220.3/16"
            gw = "172.25.0.1"
        }
        reality = {
            server_name = "www.google.com"
            host = "www.google.com"
            path = "/video"
            uuid = "ref+vault://kv/vless_tunnel#uuid+"
            public_key = "ref+vault://kv/vless_tunnel#reality_public_key+"
            short_id = "ref+vault://kv/vless_tunnel#reality_short_id+"
        }
    }
    bird = {
        namespace = "network"
        image = "docker.io/metacoma/bird:2.15"
        ip = "172.24.0.19/16"
        gateway = "172.24.0.1"
        # Secondary IP in NL tunnel subnet (172.25.0.0/16) on mgmt interface:
        # BIRD resolves static nexthops (172.25.220.3) only via on-link subnets
        tunnel_subnet_ip = "172.25.0.19/16"
        exporter = {
            image = "docker.io/czerwonk/bird_exporter:v1.2.6"
            port = 9324
            # BIRD control socket shared with exporter via emptyDir volume
            socket = "/run/bird/bird.ctl"
        }
    }
    cert_manager = {
        namespace = "cert-manager"
        issuer_name = "letsencrypt-prod-bind"
        managed_domain = "ref+vault://kv/spaceship_dns#managed_domain"
        helm = {
            chart_name = "cert-manager"
            repo = "https://charts.jetstack.io"
            release_name = "cert-manager"
            chart_version = "v1.21.1"
            app_version = "v1.21.1"
        }
    }
    reflector = {
        namespace = "reflector"
        helm = {
            release_name = "reflector"
            chart_name = "reflector"
            repo = "oci://ghcr.io/emberstack/helm-charts/reflector"
            chart_version = "9.1.39"
            app_version = "9.1.39"
        }
    }
    mattermost = {
        enabled = False
        namespace = "mattermost"
        ingress_host = "mattermost.mansion.metacoma.org"
        db_password = "ref+vault://kv/mattermost#db_password"
        db = {
            cluster = "mattermost-db"
            name = "app"
            user = "app"
            size = "10Gi"
            service = "mattermost-db-rw"
        }
        cnpg = {
            helm = {
                chart_name = "cloudnative-pg"
                repo = "https://cloudnative-pg.github.io/charts"
                release_name = "cnpg"
                chart_version = "0.29.0"
                app_version = "1.30.0"
            }
        }
        helm = {
            chart_name = "mattermost"
            repo = "https://helm.mattermost.com"
            release_name = "mattermost"
            chart_version = "2.8.0"
            app_version = "11.1.1"
        }
        persistence = {
            size = "10Gi"
        }
        resources = {
            limits = {
                cpu = "1000m"
                memory = "2Gi"
            }
            requests = {
                cpu = "200m"
                memory = "512Mi"
            }
        }
    }
    forgejo = {
        namespace = "forgejo"
        ingress_host = "forgejo.mansion.metacoma.org"
        ssh_lb_ip = "172.25.1.130"
        app_name = "Forgejo"
        image = {
            registry = "code.forgejo.org"
            repository = "forgejo/forgejo"
            # defaults to chart appVersion
            tag = ""
        }
        helm = {
            repo = "oci://code.forgejo.org/forgejo-helm/forgejo"
            chart_name = "forgejo"
            release_name = "forgejo"
            chart_version = "17.1.4"
        }
        admin = {
            username = "forgejo_admin"
            password = "ref+vault://kv/forgejo#admin_password"
            email = "forgejo@shitcluster.io"
        }
        persistence = {
            size = "20Gi"
        }
        resources = {
            limits = {
                cpu = "1000m"
                memory = "2Gi"
            }
            requests = {
                cpu = "200m"
                memory = "512Mi"
            }
        }
    }
    shumoku = {
        namespace = "shumoku"
        ingress_host = "shumoku.mansion.metacoma.org"
        mgmt = {
            ip = "172.24.0.251/16"
            gateway = "172.24.0.1"
            nad = "shumoku-mgmt"
        }
        helm = {
            repo = "https://raw.githubusercontent.com/konoe-akitoshi/shumoku/helm-repo"
            chart_name = "shumoku"
            release_name = "shumoku"
            chart_version = "0.3.0"
            app_version = "0.3.0"
        }
        secrets = {
            admin_password = "ref+vault://kv/shumoku#admin_password"
        }
        storage = {
            size = "5Gi"
        }
        resources = {
            limits = {
                cpu = "1"
                memory = "1Gi"
            }
            requests = {
                cpu = "100m"
                memory = "256Mi"
            }
        }
    }
    startpage = {
        namespace = "infra"
        ingress_host = "start.mansion.metacoma.org"
        image = {
            repository = "docker.io/lissy93/dashy"
            tag = "4.10.10"
        }
        helm = {
            repo = "https://vyrtualsynthese.github.io/selfhosted-helmcharts/"
            chart_name = "dashy"
            release_name = "startpage"
            chart_version = "1.0.0"
        }
        resources = {
            requests = {
                cpu = "100m"
                memory = "128Mi"
            }
            limits = {
                cpu = "500m"
                memory = "512Mi"
            }
        }
    }
    longhorn = {
        namespace = "longhorn-system"
        metrics_service = "longhorn-backend"
        metrics_port = "9500"
    }
    litellm = {
        namespace = "ai"
        ingress_host = "litellm.mansion.metacoma.org"
        ai_ingress_host = "ai.mansion.metacoma.org"
        master_key = "ref+vault://kv/litellm#master_key"
        backend_host = "mcmp10.mgmt.mansion.shitcluster.io"
        # Project Maya server on mcmp10 (port 8081, api_key from ~/project-maya)
        maya_api_key = "ref+vault://kv/maya#api_key"
        helm = {
            repo = "oci://ghcr.io/berriai/litellm-helm"
            chart_name = "litellm"
            release_name = "litellm"
            chart_version = "1.95.0"
            app_version = "1.95.0"
        }
    }
    librechat = {
        namespace = "librechat"
        ingress_host = "librechat.mansion.metacoma.org"
        admin_ingress_host = "librechat-admin.mansion.metacoma.org"
        codeapi_bridge_ingress_host = "codeapi-bridge.mansion.metacoma.org"
        litellm_base_url = "http://litellm.ai.svc.k8s.mansion.shitcluster.io:4000/v1"
        litellm_api_key = "ref+vault://kv/litellm#master_key"
        creds_key = "ref+vault://kv/librechat#creds_key"
        creds_iv = "ref+vault://kv/librechat#creds_iv"
        jwt_secret = "ref+vault://kv/librechat#jwt_secret"
        jwt_refresh_secret = "ref+vault://kv/librechat#jwt_refresh_secret"
        meili_master_key = "ref+vault://kv/librechat#meili_master_key"
        mongo_password = "ref+vault://kv/librechat#mongo_password"
        redis_password = "ref+vault://kv/librechat#redis_password"
        postgres_password = "ref+vault://kv/librechat#postgres_password"
        admin_panel_session_secret = "ref+vault://kv/librechat#admin_panel_session_secret"
        codeapi_internal_service_token = "ref+vault://kv/librechat#codeapi_internal_service_token"
        codeapi_egress_grant_secret = "ref+vault://kv/librechat#codeapi_egress_grant_secret"
        codeapi_execution_manifest_private_key = "ref+vault://kv/librechat#codeapi_execution_manifest_private_key"
        codeapi_execution_manifest_public_key = "ref+vault://kv/librechat#codeapi_execution_manifest_public_key"
        codeapi_jwt_private_key_base64 = "ref+vault://kv/librechat#codeapi_jwt_private_key_base64"
        codeapi_jwt_public_key = "ref+vault://kv/librechat#codeapi_jwt_public_key"
        codeapi_bridge_token = "ref+vault://kv/librechat#codeapi_bridge_token"
        browsermcp_mcp_url = "http://172.25.255.209:18765/mcp"
        browsermcp_mcp_allowed_address = "172.25.255.209:18765"
        browsermcp_mcp_token = "ref+vault://kv/librechat#browsermcp_mcp_token"
        minio_root_password = "ref+vault://kv/librechat#minio_root_password"
        codeapi_jwt_kid = "lc-codeapi-2026-05"
        codeapi_image_tag = "sha-fb8005533a764ac515666fd147b83ce04b103107"
        codeapi_bridge_worker_id = "k8s-local"
        worker_image = "node:24.22.1-bookworm"
        worker_code_ref = "v1.29.2"
        helm = {
            repo = "oci://ghcr.io/librechat-ai/librechat-chart/librechat"
            chart_name = "librechat"
            release_name = "librechat"
            chart_version = "3.2.4"
            app_version = "v0.8.9"
        }
        codeapi_chart = {
            repo_url = "https://github.com/metacoma/shitcluster2.git"
            path = "gitops/workloads/charts/codeapi"
            chart_version = "0.3.3"
        }
        admin_panel = {
            name = "librechat-admin-panel"
            image = "ghcr.io/librechat-ai/librechat-admin-panel:1.1.0"
            port = 3000
        }
        worker = {
            name = "librechat-code-worker"
            workspace_size = "10Gi"
        }
        rag = {
            image = {registry = "registry.librechat.ai", repository = "librechat-ai/librechat-rag-api-dev", tag = "v0.9.2"}
            embeddings_provider = "huggingface"
            embeddings_model = "sentence-transformers/all-MiniLM-L6-v2"
            hf_cache_size = "2Gi"
        }
        storage = {
            librechat_images = "10Gi"
            mongodb = "10Gi"
            meilisearch = "5Gi"
            redis = "2Gi"
            postgres = "5Gi"
            minio = "5Gi"
        }
    }
    openwebui = {
        namespace = "openwebui"
        ingress_host = "openwebui.mansion.metacoma.org"
        chat_ingress_host = "chat.mansion.metacoma.org"
        admin_email = "ryabin.ss@gmail.com"
        admin_name = "bebebeka"
        litellm_base_url = "http://litellm.ai.svc.k8s.mansion.shitcluster.io:4000/v1"
        litellm_api_key = "ref+vault://kv/litellm#master_key"
        webui_secret_key = "ref+vault://kv/openwebui#webui_secret_key"
        db_password = "ref+vault://kv/openwebui#db_password"
        admin_password = "ref+vault://kv/openwebui#admin_password"
        open_terminal_api_key = "ref+vault://kv/openwebui#open_terminal_api_key"
        research_mcp_url = "http://172.25.255.209:18766/mcp"
        research_mcp_token = "ref+vault://kv/openwebui#research_mcp_token"
        # GitHub token from SOPS vault_data.metacoma.github (exported to kv/metacoma#github),
        # injected as GH_TOKEN for gh CLI inside the Open Terminal pod.
        github_token = "ref+vault://kv/metacoma#github"
        helm = {
            repo = "https://helm.openwebui.com/"
            chart_name = "open-webui"
            release_name = "openwebui"
            chart_version = "19.3.0"
            app_version = "v0.14.3"
        }
        postgres = {
            name = "openwebui-postgres"
            image = "ghcr.io/bat-bs/bitnami-pgvector:pg16"
            database = "openwebui"
            user = "postgres"
            port = 5432
        }
        terminal = {
            name = "open-terminal"
            # Custom image: open-terminal:0.19.4 + Pi 1.10.0 + KCL 0.11.2 + ripgrep + kubectl 1.35.4
            # + jq + yq 4.55.1 + gh 2.108.0 + sshpass + mermaid-cli 12.2.0
            # + OpenViking Pi extension v0.6.0 baked at /opt/openviking-pi-extension.
            # Tag 0.19.4-pi1.10.0-kcl0.11.2; pinned by digest for immutable pulls.
            image = "ghcr.io/metacoma/open-terminal-custom@sha256:f49a756209ba302b7321c24d7e5a02bfd8b62c05cf9e84f7bb4bebdbd86dcc56"
            port = 8000
            # One separate Open Terminal instance + Pi profile per entry.
            # Each has its own PVC, ConfigMap, Deployment, Service and Open WebUI
            # machine connection id (fast/normal/deep).
            profiles = [
                {name = "fast", maxTokens = 49152, thinkingLevel = "low", thinkingLevelMap = {}}
                {name = "normal", maxTokens = 65536, thinkingLevel = "medium", thinkingLevelMap = {}}
                {name = "deep", maxTokens = 131072, thinkingLevel = "max", thinkingLevelMap = {max = "max"}}
            ]
        }
        pi = {
            cli_version = "1.10.0"
            provider = "litellm"
            model = "openai/deepseek-v4.1-flash"
            litellm_base_url = "https://ai.mansion.metacoma.org/v1"
            mcphub_url = "https://mcphub.mansion.metacoma.org/mcp"
        }
        storage = {
            data = "10Gi"
            postgres = "5Gi"
            terminal = "10Gi"
        }
    }
    openviking = {
        namespace = "openviking"
        ingress_host = "openviking.mansion.metacoma.org"
        # ArgoCD Helm chart from the published upstream repository (chart 0.2.0, app v0.6.0).
        chart_repo = "https://github.com/volcengine/OpenViking.git"
        chart_path = "deploy/helm/openviking"
        chart_version = "v0.6.0"
        app_version = "v0.6.0"
        image_repository = "ghcr.io/volcengine/openviking"
        model = "openai/deepseek-v4.1-flash"
        litellm_base_url = "http://litellm.ai.svc.k8s.mansion.shitcluster.io:4000/v1"
        litellm_api_key = "ref+vault://kv/litellm#master_key"
        root_api_key = "ref+vault://kv/openviking#root_api_key"
        user_api_key = "ref+vault://kv/openviking#user_api_key"
        account_seed = "ref+vault://kv/openviking#account_seed"
        user_seed = "ref+vault://kv/openviking#user_seed"
        management_key = "ref+vault://kv/openviking#management_key"
        encryption_root_key = "ref+vault://kv/openviking#encryption_root_key"
        account_id = "default"
        admin_user_id = "admin"
        user_id = "agent"
        public_url = "https://openviking.mansion.metacoma.org"
        mcp_url = "https://openviking.mansion.metacoma.org/mcp"
        cors_origins = ["https://openviking.mansion.metacoma.org"]
        storage = {
            data = "20Gi"
        }
        resources = {
            requests = {cpu = "500m", memory = "1Gi"}
            limits = {cpu = "2", memory = "4Gi"}
        }
        embedding = {
            # OpenViking uses LiteLLM as the embedding proxy; LiteLLM forwards to
            # TEI gte-multilingual-base on mcmp10:8089 (NUMA0, dim 768).
            model = "openai/gte-multilingual-base"
            dimension = 768
            base_url = "http://litellm.ai.svc.k8s.mansion.shitcluster.io:4000/v1"
        }
        # llama.cpp server with bge-reranker-v2-m3 GGUF on mcmp10:8091 (NUMA1).
        # It exposes the Jina/OpenAI-style /v1/rerank (documents -> results/relevance_score).
        rerank = {
            provider = "openai"
            api_base = "http://mcmp10.mgmt.mansion.shitcluster.io:8091/v1/rerank"
            api_key = "local"
            model = "bge-reranker-v2-m3"
            threshold = 0.1
            timeout = 30
            max_input_tokens = 2048
        }
        bootstrap_image = "curlimages/curl@sha256:7e4453d5b75226300a567e6b7b865d8c0da503d1550bbf5cd57849d69c8d9d4c"
    }
    external = {
        llamacpp = {
            host = "mcmp10.mgmt.mansion.shitcluster.io"
            port = "8083"
            metrics_path = "/metrics"
            interval = "30s"
        }
    }
    pongbot = {
        enabled = False
        namespace = "mattermost"
        name = "pongbot"
        username = "pongbot"
        mm_url = "https://mattermost.mansion.metacoma.org"
        token = "ref+vault://kv/pongbot#token"
        image = "docker.io/library/python:3.12-alpine"
        resources = {
            limits = {
                cpu = "500m"
                memory = "256Mi"
            }
            requests = {
                cpu = "100m"
                memory = "128Mi"
            }
        }
    }
    pi_agent = {
        namespace = "ai"
        name = "pi-agent"
        # pi 0.85.1 + @kdejaeger/pi-telegram-plus + workstation plugins
        # (см. репо metacoma/pi-agent, commit 8fa6ec8)
        image = "ghcr.io/metacoma/pi-agent:8fa6ec87d3d938111a3021110512b9af7f50d945"
        provider = "litellm"
        model = "openai/deepseek-v4.1-flash"
        vault = {
            addr = "ref+vault://kv/vault#addr"
        }
        storage = "20Gi"
        repo_url = "https://github.com/metacoma/shitcluster2.git"
        repo_branch = "master"
    }
    opencode_agent = {
        namespace = "ai"
        name = "opencode-agent-k8s"
        image = "ghcr.io/metacoma/opencode-agent-k8s:a4499854b5df0ba7ba2cb44be01b79aaa0e9785f"
        model_provider = "litellm"
        model = "openai/qwen36-27b"
        oc_port = 4096
        vault = {
            addr = "ref+vault://kv/vault#addr"
        }
        storage = "20Gi"
        repo_url = "https://github.com/metacoma/shitcluster2.git"
        repo_branch = "master"
    }
    opencode_mattermost_bridge = {
        namespace = "ai"
        name = "opencode-mattermost-bridge"
        image = "lbecchi/opencode-chat-bridge:latest"
        mattermost_url = "http://mattermost.mattermost:8065"
        mattermost_token = "ref+vault://kv/mattermost#bot_token"
    }
    mcp = {
        namespace = "mcp"
        admin_password = "ref+vault://kv/mcphub#admin_password"
        ingress_host = "mcphub.mansion.metacoma.org"
        github_mcp = {
            name = "github-mcp"
            image = "ghcr.io/github/github-mcp-server:latest"
            ingress_host = "github-mcp.ref+vault://kv/spaceship_dns#managed_domain"
        }
        ddgs = {
            image = "docker.io/library/ddgs-mcp-ddgs-mcp:latest"
            port = 8096
        }
        hound_mcp = {
            image = "metacoma/hound-mcp:v2"
            port = 8765
        }
        k8s_mcp = {
            prefix = "k8s-mcp"
            helm = {
                repo = "oci://ghcr.io/containers/charts/kubernetes-mcp-server"
                chart = "kubernetes-mcp-server"
                version = "0.1.0"
                release_name = "kubernetes-mcp-server"
            }
            values = {
                replicaCount = 1
                serviceAccount = {create = True}
                rbac = {
                    create = True
                    extraClusterRoles = [{
                        name = "kubernetes-mcp-admin"
                        rules = [
                            {
                                apiGroups = [""]
                                resources = ["nodes", "pods", "persistentvolumeclaims", "namespaces", "events", "configmaps", "services", "secrets"]
                                verbs = ["get", "list", "watch", "create", "update", "patch", "delete"]
                            }
                            {
                                apiGroups = [""]
                                resources = ["pods/log", "nodes/proxy"]
                                verbs = ["get"]
                            }
                            {
                                apiGroups = [""]
                                resources = ["pods/exec"]
                                verbs = ["create"]
                            }
                            {
                                apiGroups = ["apps"]
                                resources = ["deployments", "statefulsets", "daemonsets", "replicasets"]
                                verbs = ["get", "list", "watch", "create", "update", "patch", "delete"]
                            }
                            {
                                apiGroups = ["metrics.k8s.io"]
                                resources = ["nodes", "pods"]
                                verbs = ["get", "list", "watch"]
                            }
                            {
                                apiGroups = ["rbac.authorization.k8s.io"]
                                resources = ["roles", "clusterroles", "rolebindings", "clusterrolebindings"]
                                verbs = ["get", "list", "watch"]
                            }
                        ]
                    }]
                    extraClusterRoleBindings = [{
                        name = "kubernetes-mcp-admin-binding"
                        roleRef = {
                            name = "kubernetes-mcp-admin"
                        }
                    }]
                }
                ingress = {
                    enabled = True
                    tls = {secretName = "mansion-net-tls"}
                }
                metrics = {
                    serviceMonitor = {enabled = False}
                }
            }
        }
        grafana_mcp = {
            name = "grafana-mcp"
            helm = {
                repo = "oci://ghcr.io/grafana-community/helm-charts/grafana-mcp"
                chart = "grafana-mcp"
                version = "0.19.0"
                release_name = "grafana-mcp"
            }
            image = {
                repository = "grafana/mcp-grafana"
                tag = "0.17.2"
            }
        }
        helm_mcp = {
            name = "mcp-helm"
            image = "ghcr.io/zekker6/mcp-helm:v1.3.0"
            port = 8012
            ingress_host = "mcp-helm.ref+vault://kv/spaceship_dns#managed_domain"
        }
        artifacthub_mcp = {
            image = "ghcr.io/metacoma/artifacthub-mcp-proxy:latest"
            port = 8080
        }
        package_version_check_mcp = {
            image = "ghcr.io/mshekow/package-version-check-mcp:latest"
            port = 8000
        }
    }
}
