import k8s.api.core.v1 as k8s
import argoproj.v1alpha1 as argoproj
import yaml
import config as cfg

_config = cfg.config
ov = _config.openviking
_ns = ov.namespace
emb = ov.embedding

# --- Secrets (all values resolved by vals from Vault at render time) ---
_openviking_secret = k8s.Secret {
    metadata = {
        name = "openviking-secrets"
        namespace = _ns
    }
    type = "Opaque"
    stringData = {
        # OpenViking API-key mode: root key administers, user key is used by OWUI/Pi.
        "root-api-key" = ov.root_api_key
        "user-api-key" = ov.user_api_key
        # LiteLLM master key is reused for VLM/query planner and the embedding proxy.
        "vlm-api-key" = ov.litellm_api_key
        "embedding-api-key" = ov.litellm_api_key
        "account-seed" = ov.account_seed
        "user-seed" = ov.user_seed
        # Embedded Context API management key (>=32 chars) and local encryption root key.
        "management-key" = ov.management_key
        "encryption-root-key" = ov.encryption_root_key
    }
}

# --- CPU-only TEI embedding service (gte-multilingual-base, 768 dims) ---
_openviking_embedding_pvc = {
    apiVersion = "v1"
    kind = "PersistentVolumeClaim"
    metadata = {
        name = "openviking-embedding-data"
        namespace = _ns
        labels = {app = "openviking-embedding"}
        annotations = {"helm.sh/resource-policy" = "keep"}
    }
    spec = {
        accessModes = ["ReadWriteOnce"]
        storageClassName = _config.storageClass
        resources = {
            requests = {storage = ov.storage.embedding}
        }
    }
}

_openviking_embedding_deployment = {
    apiVersion = "apps/v1"
    kind = "Deployment"
    metadata = {
        name = "openviking-embedding"
        namespace = _ns
        labels = {app = "openviking-embedding"}
    }
    spec = {
        replicas = 1
        strategy = {type = "Recreate"}
        selector = {
            matchLabels = {app = "openviking-embedding"}
        }
        template = {
            metadata = {
                labels = {app = "openviking-embedding"}
            }
            spec = {
                nodeSelector = _config.nodeSelector.worker
                containers = [{
                    name = "tei"
                    image = emb.image
                    imagePullPolicy = "IfNotPresent"
                    args = ["--model-id", emb.model, "--port", str(emb.port), "--dtype", "float32", "--max-batch-tokens", "2048", "--max-concurrent-requests", "16"]
                    ports = [{
                        name = "http"
                        containerPort = emb.port
                        protocol = "TCP"
                    }]
                    env = [
                        {name = "HF_HUB_DISABLE_TELEMETRY", value = "1"}
                    ]
                    startupProbe = {
                        httpGet = {path = "/health", port = "http"}
                        periodSeconds = 5
                        timeoutSeconds = 5
                        failureThreshold = 120
                    }
                    readinessProbe = {
                        httpGet = {path = "/health", port = "http"}
                        periodSeconds = 10
                        timeoutSeconds = 5
                        failureThreshold = 3
                    }
                    livenessProbe = {
                        httpGet = {path = "/health", port = "http"}
                        periodSeconds = 30
                        timeoutSeconds = 5
                        failureThreshold = 3
                    }
                    resources = ov.embedding_resources
                    volumeMounts = [{
                        name = "model-cache"
                        mountPath = "/data"
                    }]
                }]
                volumes = [{
                    name = "model-cache"
                    persistentVolumeClaim = {
                        claimName = _openviking_embedding_pvc.metadata.name
                    }
                }]
            }
        }
    }
}

_openviking_embedding_service = {
    apiVersion = "v1"
    kind = "Service"
    metadata = {
        name = "openviking-embedding"
        namespace = _ns
        labels = {app = "openviking-embedding"}
    }
    spec = {
        type = "ClusterIP"
        selector = {app = "openviking-embedding"}
        ports = [{
            name = "http"
            port = emb.port
            targetPort = "http"
            protocol = "TCP"
        }]
    }
}

# --- Bootstrap empty database: create account/admin and the shared user key ---
# Seeds are stored in Vault so the created user key matches ov.user_api_key.
_bootstrap_script = """
set -eu
BASE="$OPENVIKING_URL"
i=0
while ! curl -fsS "$BASE/health" >/dev/null 2>&1; do
  i=$((i + 1))
  if [ "$i" -ge 180 ]; then
    echo "OpenViking health timeout" >&2
    exit 1
  fi
  sleep 2
done

post() {
  path="$1"
  payload="$2"
  code=$(curl -sS -o /tmp/ov_bootstrap_body -w '%{http_code}' \
    -X POST "$BASE$path" \
    -H "X-API-Key: $OPENVIKING_ROOT_API_KEY" \
    -H 'Content-Type: application/json' \
    -d "$payload") || {
    cat /tmp/ov_bootstrap_body >&2
    exit 1
  }
  case "$code" in
    200|201|409) return 0 ;;
    *)
      cat /tmp/ov_bootstrap_body >&2
      exit 1
      ;;
  esac
}

post /api/v1/admin/accounts \
  "{\"account_id\":\"$OV_ACCOUNT_ID\",\"admin_user_id\":\"$OV_ADMIN_USER_ID\",\"seed\":\"$OV_ACCOUNT_SEED\"}"
post "/api/v1/admin/accounts/$OV_ACCOUNT_ID/users" \
  "{\"user_id\":\"$OV_USER_ID\",\"role\":\"user\",\"seed\":\"$OV_USER_SEED\"}"
echo "OpenViking bootstrap complete"
"""

_openviking_bootstrap_job = {
    apiVersion = "batch/v1"
    kind = "Job"
    metadata = {
        name = "openviking-bootstrap"
        namespace = _ns
        annotations = {
            "argocd.argoproj.io/hook" = "PostSync"
            "argocd.argoproj.io/hook-delete-policy" = "BeforeHookCreation"
        }
    }
    spec = {
        backoffLimit = 3
        activeDeadlineSeconds = 600
        template = {
            metadata = {labels = {app = "openviking-bootstrap"}}
            spec = {
                restartPolicy = "Never"
                automountServiceAccountToken = False
                nodeSelector = _config.nodeSelector.worker
                containers = [{
                    name = "bootstrap"
                    image = ov.bootstrap_image
                    imagePullPolicy = "IfNotPresent"
                    command = ["sh", "-c", _bootstrap_script]
                    env = [
                        {name = "OPENVIKING_URL", value = "http://openviking." + _ns + ".svc.k8s.mansion.shitcluster.io:1933"}
                        {
                            name = "OPENVIKING_ROOT_API_KEY"
                            valueFrom = {
                                secretKeyRef = {name = "openviking-secrets", key = "root-api-key"}
                            }
                        }
                        {
                            name = "OV_ACCOUNT_ID"
                            value = ov.account_id
                        }
                        {
                            name = "OV_ADMIN_USER_ID"
                            value = ov.admin_user_id
                        }
                        {
                            name = "OV_USER_ID"
                            value = ov.user_id
                        }
                        {
                            name = "OV_ACCOUNT_SEED"
                            valueFrom = {
                                secretKeyRef = {name = "openviking-secrets", key = "account-seed"}
                            }
                        }
                        {
                            name = "OV_USER_SEED"
                            valueFrom = {
                                secretKeyRef = {name = "openviking-secrets", key = "user-seed"}
                            }
                        }
                    ]
                    resources = {
                        requests = {cpu = "50m", memory = "64Mi"}
                        limits = {cpu = "200m", memory = "128Mi"}
                    }
                    securityContext = {
                        allowPrivilegeEscalation = False
                        capabilities = {drop = ["ALL"]}
                        privileged = False
                    }
                }]
            }
        }
    }
}

# --- OpenViking Helm values (chart 0.2.0 from upstream repo tag v0.6.0) ---
_openviking_values = {
    fullnameOverride = "openviking"
    replicaCount = 1
    image = {
        repository = ov.image_repository
        tag = ov.app_version
        pullPolicy = "IfNotPresent"
    }
    service = {
        type = "ClusterIP"
        port = 1933
    }
    ingress = {
        enabled = True
        className = "nginx"
        annotations = {
            "nginx.ingress.kubernetes.io/proxy-body-size" = "0"
            "nginx.ingress.kubernetes.io/proxy-buffering" = "off"
            "nginx.ingress.kubernetes.io/proxy-read-timeout" = "600"
            "nginx.ingress.kubernetes.io/proxy-send-timeout" = "600"
        }
        hosts = [{
            host = ov.ingress_host
            paths = [{path = "/", pathType = "Prefix"}]
        }]
        tls = [{
            secretName = "mansion-net-tls"
            hosts = [ov.ingress_host]
        }]
    }
    resources = ov.resources
    persistence = {
        enabled = True
        storageClass = _config.storageClass
        accessMode = "ReadWriteOnce"
        size = ov.storage.data
        mountPath = "/app/.openviking"
    }
    nodeSelector = _config.nodeSelector.worker
    gateway = {
        enabled = True
        existingSecret = "openviking-secrets"
    }
    bot = {
        enabled = False
    }
    config = {
        storage = {
            workspace = "/app/.openviking/openviking_workspace"
            vectordb = {
                name = "context"
                backend = "local"
                project = "default"
            }
            agfs = {
                backend = "local"
                timeout = 10
            }
        }
        log = {
            level = "INFO"
            output = "stdout"
        }
        server = {
            host = "0.0.0.0"
            port = 1933
            workers = 1
            auth_mode = "api_key"
            root_api_key = "\${OPENVIKING_ROOT_API_KEY}"
            public_base_url = ov.public_url
            cors_origins = ov.cors_origins
        }
        embedding = {
            dense = {
                api_base = emb.base_url
                api_key = "\${OPENVIKING_EMBEDDING_API_KEY}"
                provider = "openai"
                dimension = emb.dimension
                model = emb.model
                input = "text"
            }
            max_concurrent = 4
            max_retries = 3
            text_source = "content_only"
        }
        vlm = {
            api_base = ov.litellm_base_url
            api_key = "\${OPENVIKING_VLM_API_KEY}"
            provider = "openai"
            model = ov.model
            temperature = 0.0
            max_retries = 2
            thinking = False
            max_concurrent = 4
        }
        query_planner = {
            api_base = ov.litellm_base_url
            api_key = "\${OPENVIKING_VLM_API_KEY}"
            provider = "openai"
            model = ov.model
            thinking = False
            max_concurrent = 2
        }
        encryption = {
            enabled = True
            provider = "local"
            local = {root_key = "\${OPENVIKING_ENCRYPTION_ROOT_KEY}"}
            api_key_hashing = {enabled = True}
        }
        gateway = {
            public_url = ov.public_url
        }
    }
    extraEnv = [
        {
            name = "OPENVIKING_ROOT_API_KEY"
            valueFrom = {
                secretKeyRef = {name = "openviking-secrets", key = "root-api-key"}
            }
        }
        {
            name = "OPENVIKING_VLM_API_KEY"
            valueFrom = {
                secretKeyRef = {name = "openviking-secrets", key = "vlm-api-key"}
            }
        }
        {
            name = "OPENVIKING_EMBEDDING_API_KEY"
            valueFrom = {
                secretKeyRef = {name = "openviking-secrets", key = "embedding-api-key"}
            }
        }
        {
            name = "OPENVIKING_ENCRYPTION_ROOT_KEY"
            valueFrom = {
                secretKeyRef = {name = "openviking-secrets", key = "encryption-root-key"}
            }
        }
    ]
}

_openviking_app = argoproj.Application {
    metadata = {
        name = "openviking"
        namespace = _config.argocd.namespace
    }
    spec = {
        destination = {
            namespace = _ns
            name = "in-cluster"
        }
        project = "default"
        source = {
            repoURL = ov.chart_repo
            path = ov.chart_path
            targetRevision = ov.chart_version
            helm = {
                values = yaml.encode(_openviking_values)
            }
        }
        syncPolicy = {
            automated = {
                prune = True
                selfHeal = True
            }
            syncOptions = ["CreateNamespace=true"]
        }
    }
}

_namespace = k8s.Namespace {
    metadata = {
        name = _ns
    }
}

manifests = [
    _namespace
    _openviking_secret
    _openviking_embedding_pvc
    _openviking_embedding_deployment
    _openviking_embedding_service
    _openviking_app
    _openviking_bootstrap_job
]
