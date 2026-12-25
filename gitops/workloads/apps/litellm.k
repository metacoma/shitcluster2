import k8s.api.core.v1 as k8s
import argoproj.v1alpha1 as argoproj
import yaml
import config as cfg

_config = cfg.config
ll = _config.litellm
backend = ll.backend_host

# Актуальные модели, обслуживаемые llama-swap на mcmp10
# (/var/lib/homellm/llamaswap/config.yaml). Все запросы идут через роутер
# llama-swap (порт 8080), который сам переключает/выгружает нужную модель
# (swap:true, exclusive:true — одновременно работает только одна модель).
# Внутренние порты бэкендов (8087/8093/8094) НЕ используются напрямую:
# glm-5.3 и deepseek-exp делят слот 8087, поэтому прямой доступ к порту
# отдавал бы только текущую загруженную модель, а не запрошенную.
#
# Канонические имена + проброс ВСЕХ алиасов llama-swap
# (includeAliasesInList:true публикует их через /v1/models). Клиент может
# обращаться к модели по любому алиасу — llama-swap переключит нужный бэкенд.
_model_list = [
    # --- Канонические имена (обратная совместимость) ---
    {
        model_name = "openai/glm-5.3"
        litellm_params = {
            model = "openai/glm-5.3-flash-iq4xs"
            api_base = "http://${backend}:8080/v1"
            api_key = "local"
        }
    }
    {
        model_name = "openai/qwen3.8-next"
        litellm_params = {
            model = "openai/qwen3.8-flash-next"
            api_base = "http://${backend}:8080/v1"
            api_key = "local"
        }
    }
    {
        model_name = "openai/deepseek-exp"
        litellm_params = {
            model = "openai/deepseek-v4-flash"
            api_base = "http://${backend}:8080/v1"
            api_key = "local"
        }
    }
    # Project Maya DeepSeek-V4.1-Flash on mcmp10:8081 (separate server from llama-swap)
    {
        model_name = "openai/deepseek-v4.1-flash"
        litellm_params = {
            model = "openai/deepseek-v4.1-flash"
            api_base = "http://${backend}:8081/v1"
            api_key = ll.maya_api_key
        }
    }
    {
        model_name = "openai/maya"
        litellm_params = {
            model = "openai/deepseek-v4.1-flash"
            api_base = "http://${backend}:8081/v1"
            api_key = ll.maya_api_key
        }
    }
    {
        model_name = "openai/qwen3.8-27b"
        litellm_params = {
            model = "openai/qwen38-27b"
            api_base = "http://${backend}:8080/v1"
            api_key = "local"
        }
    }
    # --- Алиасы GLM-5.3-Flash (glm5.3-iq4xs) ---
    {
        model_name = "openai/atlas"
        litellm_params = {
            model = "openai/atlas"
            api_base = "http://${backend}:8080/v1"
            api_key = "local"
        }
    }
    {
        model_name = "openai/glm-5.3-flash-iq4xs"
        litellm_params = {
            model = "openai/glm-5.3-flash-iq4xs"
            api_base = "http://${backend}:8080/v1"
            api_key = "local"
        }
    }
    {
        model_name = "openai/glm-5.3-flash"
        litellm_params = {
            model = "openai/glm-5.3-flash"
            api_base = "http://${backend}:8080/v1"
            api_key = "local"
        }
    }
    {
        model_name = "openai/planner"
        litellm_params = {
            model = "openai/planner"
            api_base = "http://${backend}:8080/v1"
            api_key = "local"
        }
    }
    {
        model_name = "openai/glm53"
        litellm_params = {
            model = "openai/glm53"
            api_base = "http://${backend}:8080/v1"
            api_key = "local"
        }
    }
    # --- Алиасы Qwen3.8-Flash-Next (coder) ---
    {
        model_name = "openai/forge"
        litellm_params = {
            model = "openai/forge"
            api_base = "http://${backend}:8080/v1"
            api_key = "local"
        }
    }
    {
        model_name = "openai/qwen38-flash-next"
        litellm_params = {
            model = "openai/qwen38-flash-next"
            api_base = "http://${backend}:8080/v1"
            api_key = "local"
        }
    }
    {
        model_name = "openai/qwen3.8-flash-next"
        litellm_params = {
            model = "openai/qwen3.8-flash-next"
            api_base = "http://${backend}:8080/v1"
            api_key = "local"
        }
    }
    # --- Алиасы DeepSeek V4 Vision Exp ---
    {
        model_name = "openai/sentinel"
        litellm_params = {
            model = "openai/sentinel"
            api_base = "http://${backend}:8080/v1"
            api_key = "local"
        }
    }
    {
        model_name = "openai/deepseek-v4-flash"
        litellm_params = {
            model = "openai/deepseek-v4-flash"
            api_base = "http://${backend}:8080/v1"
            api_key = "local"
        }
    }
    {
        model_name = "openai/reviewer"
        litellm_params = {
            model = "openai/reviewer"
            api_base = "http://${backend}:8080/v1"
            api_key = "local"
        }
    }
    {
        model_name = "openai/deepseek-v4"
        litellm_params = {
            model = "openai/deepseek-v4"
            api_base = "http://${backend}:8080/v1"
            api_key = "local"
        }
    }
    # --- Алиасы Qwen3.8-27B ---
    {
        model_name = "openai/skeptic"
        litellm_params = {
            model = "openai/skeptic"
            api_base = "http://${backend}:8080/v1"
            api_key = "local"
        }
    }
    # --- Warm-селекторы llama-swap (текущая/тёплая модель) ---
    {
        model_name = "openai/homellm-warm"
        litellm_params = {
            model = "openai/homellm-warm"
            api_base = "http://${backend}:8080/v1"
            api_key = "local"
        }
    }
    {
        model_name = "openai/warm-normal"
        litellm_params = {
            model = "openai/warm-normal"
            api_base = "http://${backend}:8080/v1"
            api_key = "local"
        }
    }
    {
        model_name = "openai/warm-quality"
        litellm_params = {
            model = "openai/warm-quality"
            api_base = "http://${backend}:8080/v1"
            api_key = "local"
        }
    }
    # --- Embedding: TEI gte-multilingual-base on mcmp10:8089 (OpenAI-compatible /v1/embeddings) ---
    {
        model_name = "openai/gte-multilingual-base"
        litellm_params = {
            model = "openai/gte-multilingual-base"
            api_base = "http://${backend}:8089/v1"
            api_key = "local"
        }
    }
]

_litellm_ingress_paths = [
    {
        path = "/"
        pathType = "Prefix"
        backend = {
            service = {
                name = ll.helm.release_name
                port = {
                    number = 4000
                }
            }
        }
    }
]

manifests = [
    # 1. Namespace
    k8s.Namespace {
        metadata.name = ll.namespace
    }
    # 2. Master key Secret (from Vault via vals)
    k8s.Secret {
        metadata = {
            name = "litellm-masterkey"
            namespace = ll.namespace
        }
        stringData = {
            masterkey = ll.master_key
        }
    }
    # 3. Nginx Ingress for HTTPS traffic
    {
        apiVersion = "networking.k8s.io/v1"
        kind = "Ingress"
        metadata = {
            name = ll.helm.release_name + "-ingress"
            namespace = ll.namespace
            annotations = {
                "kubernetes.io/ingress.class" = "nginx"
                "nginx.ingress.kubernetes.io/proxy-read-timeout" = "1800"
                "nginx.ingress.kubernetes.io/proxy-send-timeout" = "1800"
                "nginx.ingress.kubernetes.io/proxy-buffering" = "off"
                "nginx.ingress.kubernetes.io/proxy-body-size" = "0"
            }
        }
        spec = {
            tls = [
                {
                    hosts = [ll.ingress_host, ll.ai_ingress_host]
                    secretName = "mansion-net-tls"
                }
            ]
            rules = [
                {
                    host = ll.ingress_host
                    http = {
                        paths = _litellm_ingress_paths
                    }
                }
                {
                    host = ll.ai_ingress_host
                    http = {
                        paths = _litellm_ingress_paths
                    }
                }
            ]
        }
    }
    # 4. ArgoCD Application — official monolithic Helm chart (OCI)
    argoproj.Application {
        metadata = {
            name = ll.helm.release_name
            namespace = _config.argocd.namespace
        }
        spec = {
            destination = {
                namespace = ll.namespace
                name = "in-cluster"
            }
            project = "default"
            source = {
                chart = ll.helm.chart_name
                repoURL = ll.helm.repo
                targetRevision = ll.helm.chart_version
                helm = {
                    values = yaml.encode({
                        replicaCount = 1
                        image = {
                            repository = "ghcr.io/berriai/litellm-database"
                            pullPolicy = "IfNotPresent"
                            tag = ll.helm.app_version
                        }
                        nameOverride = "litellm"
                        # Master key from Vault-backed Secret
                        masterkeySecretName = "litellm-masterkey"
                        masterkeySecretKey = "masterkey"
                        # Stateless: no Postgres, no Redis, no migrations
                        db = {
                            useExisting = False
                            deployStandalone = False
                        }
                        redis = {
                            enabled = False
                        }
                        migrationJob = {
                            enabled = False
                        }
                        # Proxy configuration (same as /var/lib/llama-cpp/litellm.yaml)
                        proxy_config = {
                            model_list = _model_list
                            litellm_settings = {
                                drop_params = True
                                request_timeout = 1800
                                callbacks = ["prometheus", "otel"]
                            }
                            general_settings = {
                                master_key = "os.environ/PROXY_MASTER_KEY"
                            }
                        }
                        # Chart-managed ingress disabled — we use our own Ingress above
                        ingress = {
                            enabled = False
                        }
                        serviceMonitor = {
                            enabled = False
                        }
                        logLevel = "INFO"
                        # OTel-экспортер в кластерный OTLP-коллектор (ns observability):
                        # трейсы -> Tempo, метрики -> VictoriaMetrics
                        # События (gen_ai.content.*) ВЫКЛ: баг litellm #32996
                        # (None в log-рекордах дропает батч + трейсбеки); вернуть после апгрейда
                        envVars = {
                            OTEL_EXPORTER_OTLP_ENDPOINT = "http://otlp-opentelemetry-collector.observability.svc:4317"
                            OTEL_EXPORTER_OTLP_PROTOCOL = "grpc"
                            OTEL_SERVICE_NAME = "litellm-proxy"
                            LITELLM_OTEL_INTEGRATION_ENABLE_METRICS = "true"
                        }
                        nodeSelector = _config.nodeSelector.worker
                        resources = {
                            requests = {
                                cpu = "100m"
                                memory = "512Mi"
                            }
                            limits = {
                                cpu = "500m"
                                memory = "2Gi"
                            }
                        }
                    })
                }
            }
            syncPolicy = {
                automated = {
                    selfHeal = True
                }
            }
        }
    }
]
