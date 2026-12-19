import k8s.api.core.v1 as k8s
import argoproj.v1alpha1 as argoproj
import yaml
import config as cfg

_config = cfg.config
lc = _config.librechat
ll = _config.litellm
_ns = lc.namespace

# --- LibreChat application config (librechat.yaml) ---
_librechat_yaml = yaml.encode({
    version = "1.3.19"
    cache = True
    interface = {
        agents = True
        memories = True
        runCode = True
    }
    memory = {
        disabled = False
        personalize = True
    }
    mcpSettings = {
        allowedAddresses = [lc.browsermcp_mcp_allowed_address]
    }
    mcpServers = {
        browsermcp = {
            title = "Browser MCP"
            description = "Local Google Chrome browser control via Browser MCP extension"
            type = "streamable-http"
            url = lc.browsermcp_mcp_url
            headers = {
                Authorization = "Bearer \${BROWSERMCP_MCP_TOKEN}"
            }
            requiresOAuth = False
            timeout = 120000
            initTimeout = 60000
            serverInstructions = "Use the browser tool to control the user's Chrome browser. Commands are one per line; reads print their output."
        }
    }
    modelSpecs = {
        list = [
            {
                name = "deepseek-v4.1-flash"
                label = "DeepSeek V4.1 Flash"
                description = "Maya DeepSeek V4.1 Flash via LiteLLM"
                group = "LiteLLM"
                default = True
                preset = {
                    endpoint = "LiteLLM"
                    model = "openai/deepseek-v4.1-flash"
                }
            }
        ]
    }
    endpoints = {
        custom = [
            {
                name = "LiteLLM"
                apiKey = "\${LITELLM_API_KEY}"
                baseURL = lc.litellm_base_url
                models = {
                    default = [
                        "openai/deepseek-v4.1-flash"
                        "openai/deepseek-exp"
                        "openai/qwen3.8-next"
                        "openai/glm-5.3"
                        "openai/qwen3.8-27b"
                    ]
                    fetch = True
                }
                titleConvo = True
                titleModel = "openai/deepseek-v4.1-flash"
                modelDisplayLabel = "LiteLLM"
            }
        ]
        agents = {
            capabilities = [
                "deferred_tools"
                "execute_code"
                "stateful_code_sessions"
                "file_search"
                "web_search"
                "artifacts"
                "subagents"
                "actions"
                "context"
                "skills"
                "memory"
                "ask_user_question"
                "tools"
                "ocr"
            ]
            statefulCodeSessions = {
                allowedEnvironments = ["user", "agent-user", "conversation"]
                environments = [
                    {
                        id = lc.codeapi_bridge_worker_id
                        name = "Kubernetes (local)"
                        type = "attached"
                        baseURL = "https://" + lc.codeapi_bridge_ingress_host + "/v1"
                        default = True
                        workerId = lc.codeapi_bridge_worker_id
                        pairing = {
                            workerId = lc.codeapi_bridge_worker_id
                            tokenEnv = "CODEAPI_BRIDGE_TOKEN"
                        }
                    }
                ]
            }
        }
    }
})

# --- Secrets (all values resolved by vals from Vault at render time) ---
_librechat_secret = k8s.Secret {
    metadata = {
        name = "librechat-credentials-env"
        namespace = _ns
    }
    type = "Opaque"
    stringData = {
        CREDS_KEY = lc.creds_key
        CREDS_IV = lc.creds_iv
        JWT_SECRET = lc.jwt_secret
        JWT_REFRESH_SECRET = lc.jwt_refresh_secret
        MEILI_MASTER_KEY = lc.meili_master_key
        LITELLM_API_KEY = lc.litellm_api_key
        CODEAPI_JWT_PRIVATE_KEY_BASE64 = lc.codeapi_jwt_private_key_base64
        CODEAPI_BRIDGE_TOKEN = lc.codeapi_bridge_token
        BROWSERMCP_MCP_TOKEN = lc.browsermcp_mcp_token
    }
}

_mongodb_secret = k8s.Secret {
    metadata = {
        name = "librechat-mongodb"
        namespace = _ns
    }
    type = "Opaque"
    stringData = {
        "mongodb-root-password" = lc.mongo_password
    }
}

_redis_secret = k8s.Secret {
    metadata = {
        name = "librechat-redis"
        namespace = _ns
    }
    type = "Opaque"
    stringData = {
        "redis-password" = lc.redis_password
    }
}

_vectordb_secret = k8s.Secret {
    metadata = {
        name = "librechat-vectordb"
        namespace = _ns
    }
    type = "Opaque"
    stringData = {
        "postgres-password" = lc.postgres_password
        "password" = lc.postgres_password
        "replication-password" = lc.postgres_password
    }
}

_codeapi_jwt_secret = k8s.Secret {
    metadata = {
        name = "librechat-codeapi-jwt"
        namespace = _ns
    }
    type = "Opaque"
    stringData = {
        "public-key" = lc.codeapi_jwt_public_key
        "kid" = lc.codeapi_jwt_kid
    }
}

_codeapi_bridge_secret = k8s.Secret {
    metadata = {
        name = "librechat-codeapi-bridge"
        namespace = _ns
    }
    type = "Opaque"
    stringData = {
        "bridge-token" = lc.codeapi_bridge_token
    }
}

_admin_panel_secret = k8s.Secret {
    metadata = {
        name = "librechat-admin-panel"
        namespace = _ns
    }
    type = "Opaque"
    stringData = {
        "session-secret" = lc.admin_panel_session_secret
    }
}

# --- LibreChat Helm chart Application ---
_librechat_values = {
    fullnameOverride = "librechat"
    replicaCount = 1
    updateStrategy = {type = "Recreate"}
    image = {
        registry = "registry.librechat.ai"
        repository = "librechat-ai/librechat"
        tag = lc.helm.app_version
        pullPolicy = "IfNotPresent"
    }
    service = {
        type = "ClusterIP"
        port = 3080
        targetPort = 3080
        containerPort = 3080
    }
    ingress = {enabled = False}
    nodeSelector = _config.nodeSelector.worker
    resources = {
        requests = {
            cpu = "200m"
            memory = "512Mi"
        }
        limits = {
            cpu = "1000m"
            memory = "2Gi"
        }
    }
    livenessProbe = {
        httpGet = {path = "/health", port = 3080}
        initialDelaySeconds = 45
        periodSeconds = 10
        timeoutSeconds = 5
        failureThreshold = 6
    }
    readinessProbe = {
        httpGet = {path = "/readyz", port = 3080}
        initialDelaySeconds = 10
        periodSeconds = 10
        timeoutSeconds = 5
        failureThreshold = 6
    }
    global = {
        librechat = {
            existingSecretName = "librechat-credentials-env"
            existingSecretApiKey = "OPENAI_API_KEY"
            env = [
                {
                    name = "MONGODB_ROOT_PASSWORD"
                    valueFrom = {
                        secretKeyRef = {name = "librechat-mongodb", key = "mongodb-root-password"}
                    }
                }
                {
                    name = "MONGO_URI"
                    value = "mongodb://root:$(MONGODB_ROOT_PASSWORD)@librechat-mongodb:27017/LibreChat?authSource=admin"
                }
                {
                    name = "REDIS_PASSWORD"
                    valueFrom = {
                        secretKeyRef = {name = "librechat-redis", key = "redis-password"}
                    }
                }
                {name = "REDIS_URI", value = "redis://librechat-redis-master:6379"}
                {name = "MEILI_HOST", value = "http://librechat-meilisearch:7700"}
                {name = "RAG_API_URL", value = "http://librechat-librechat-rag-api:8000"}
            ]
        }
    }
    librechat = {
        adminPanelUrl = "https://" + lc.admin_ingress_host
        configEnv = {
            DOMAIN_CLIENT = "https://" + lc.ingress_host
            DOMAIN_SERVER = "https://" + lc.ingress_host
            ALLOW_REGISTRATION = "true"
            SEARCH = "true"
            MEILI_NO_ANALYTICS = "true"
            MEILI_HOST = "http://librechat-meilisearch:7700"
            REDIS_URI = "redis://librechat-redis-master:6379"
            TRUST_PROXY = "1"
            CODEAPI_AUTH_PROVIDER = "librechat-jwt"
            CODEAPI_JWT_ENABLED = "true"
            CODEAPI_JWT_KID = lc.codeapi_jwt_kid
            CODEAPI_JWT_ALGORITHM = "EdDSA"
            CODEAPI_JWT_ISSUER = "librechat"
            CODEAPI_JWT_AUDIENCE = "codeapi"
            CODEAPI_JWT_SINGLE_TENANT_ID = "legacy"
            LIBRECHAT_CODE_BASEURL = "http://codeapi-api:3112/v1"
            LIBRECHAT_CODE_BASEURL_STATEFUL = "https://" + lc.codeapi_bridge_ingress_host + "/v1"
        }
        configYamlContent = _librechat_yaml
        imageVolume = {
            enabled = True
            size = lc.storage.librechat_images
            accessModes = "ReadWriteOnce"
            storageClassName = _config.storageClass
        }
    }
    mongodb = {
        enabled = True
        architecture = "standalone"
        image = {
            registry = "docker.io"
            repository = "bitnamilegacy/mongodb"
            tag = "8.0.13-debian-12-r0"
            pullPolicy = "IfNotPresent"
        }
        auth = {
            enabled = True
            rootUser = "root"
            existingSecret = "librechat-mongodb"
        }
        persistence = {
            enabled = True
            size = lc.storage.mongodb
            storageClass = _config.storageClass
        }
        updateStrategy = {type = "Recreate"}
        nodeSelector = _config.nodeSelector.worker
        resources = {
            requests = {
                cpu = "100m"
                memory = "256Mi"
            }
            limits = {
                cpu = "1000m"
                memory = "1Gi"
            }
        }
    }
    meilisearch = {
        enabled = True
        image = {
            repository = "getmeili/meilisearch"
            tag = "v1.12.0"
            pullPolicy = "IfNotPresent"
        }
        environment = {
            MEILI_ENV = "production"
            MEILI_NO_ANALYTICS = "true"
        }
        persistence = {
            enabled = True
            size = lc.storage.meilisearch
            storageClass = _config.storageClass
        }
        auth = {
            existingMasterKeySecret = "librechat-credentials-env"
        }
        nodeSelector = _config.nodeSelector.worker
        resources = {
            requests = {
                cpu = "100m"
                memory = "256Mi"
            }
            limits = {
                cpu = "1000m"
                memory = "1Gi"
            }
        }
    }
    redis = {
        enabled = True
        architecture = "standalone"
        image = {
            registry = "docker.io"
            repository = "bitnamilegacy/redis"
            tag = "8.0.1-debian-12-r0"
            pullPolicy = "IfNotPresent"
        }
        auth = {
            enabled = True
            existingSecret = "librechat-redis"
            existingSecretPasswordKey = "redis-password"
        }
        master = {
            nodeSelector = _config.nodeSelector.worker
            persistence = {
                enabled = True
                size = lc.storage.redis
                storageClass = _config.storageClass
            }
            resources = {
                requests = {
                    cpu = "50m"
                    memory = "128Mi"
                }
                limits = {
                    cpu = "500m"
                    memory = "512Mi"
                }
            }
        }
    }
    "librechat-rag-api" = {
        enabled = True
        image = {
            registry = lc.rag.image.registry
            repository = lc.rag.image.repository
            tag = lc.rag.image.tag
            pullPolicy = "IfNotPresent"
        }
        rag = {
            replicaCount = 1
            configEnv = {
                EMBEDDINGS_PROVIDER = lc.rag.embeddings_provider
                EMBEDDINGS_MODEL = lc.rag.embeddings_model
                DB_HOST = "librechat-postgresql"
                HF_HOME = "/data/hf"
                SENTENCE_TRANSFORMERS_HOME = "/data/st"
            }
        }
        livenessProbe = {
            httpGet = {path = "/health", port = "http"}
            initialDelaySeconds = 60
            periodSeconds = 30
            failureThreshold = 6
        }
        readinessProbe = {
            httpGet = {path = "/health", port = "http"}
            initialDelaySeconds = 20
            periodSeconds = 10
            failureThreshold = 6
        }
        volumes = [
            {
                name = "hf-cache"
                persistentVolumeClaim = {claimName = "librechat-rag-hf-cache"}
            }
        ]
        volumeMounts = [
            {
                name = "hf-cache"
                mountPath = "/data"
            }
        ]
        nodeSelector = _config.nodeSelector.worker
        resources = {
            requests = {
                cpu = "200m"
                memory = "512Mi"
            }
            limits = {
                cpu = "1000m"
                memory = "2Gi"
            }
        }
        postgresql = {
            enabled = True
            image = {
                registry = "ghcr.io"
                repository = "bat-bs/bitnami-pgvector"
                tag = "pg16"
                pullPolicy = "IfNotPresent"
            }
            auth = {
                database = "librechat-vectordb"
                username = "postgres"
                existingSecret = "librechat-vectordb"
            }
            primary = {
                nodeSelector = _config.nodeSelector.worker
                persistence = {
                    enabled = True
                    size = lc.storage.postgres
                    storageClass = _config.storageClass
                }
                resources = {
                    requests = {
                        cpu = "100m"
                        memory = "256Mi"
                    }
                    limits = {
                        cpu = "1000m"
                        memory = "1Gi"
                    }
                }
            }
        }
    }
}

_librechat_app = argoproj.Application {
    metadata = {
        name = lc.helm.release_name
        namespace = _config.argocd.namespace
    }
    spec = {
        destination = {
            namespace = _ns
            name = "in-cluster"
        }
        project = "default"
        source = {
            chart = lc.helm.chart_name
            repoURL = lc.helm.repo
            targetRevision = lc.helm.chart_version
            helm = {
                values = yaml.encode(_librechat_values)
            }
        }
        syncPolicy = {
            automated = {
                prune = True
                selfHeal = True
            }
        }
    }
}

# --- RAG embeddings cache PVC (sentence-transformers model) ---
_rag_cache_pvc = k8s.PersistentVolumeClaim {
    metadata = {
        name = "librechat-rag-hf-cache"
        namespace = _ns
    }
    spec = {
        accessModes = ["ReadWriteOnce"]
        storageClassName = _config.storageClass
        resources = {
            requests = {storage = lc.rag.hf_cache_size}
        }
    }
}

# --- Admin Panel (separate deployment, connects through LibreChat API) ---
_admin_panel_deployment = {
    apiVersion = "apps/v1"
    kind = "Deployment"
    metadata = {
        name = lc.admin_panel.name
        namespace = _ns
        labels = {"app" = lc.admin_panel.name}
    }
    spec = {
        replicas = 1
        strategy = {type = "Recreate"}
        selector = {
            matchLabels = {"app" = lc.admin_panel.name}
        }
        template = {
            metadata = {
                labels = {"app" = lc.admin_panel.name}
            }
            spec = {
                nodeSelector = _config.nodeSelector.worker
                containers = [{
                    name = "admin-panel"
                    image = lc.admin_panel.image
                    imagePullPolicy = "IfNotPresent"
                    ports = [{name = "http", containerPort = lc.admin_panel.port}]
                    env = [
                        {name = "PORT", value = "3000"}
                        {
                            name = "SESSION_SECRET"
                            valueFrom = {
                                secretKeyRef = {name = "librechat-admin-panel", key = "session-secret"}
                            }
                        }
                        {name = "SESSION_COOKIE_SECURE", value = "true"}
                        {name = "VITE_API_BASE_URL", value = "https://" + lc.ingress_host}
                        {name = "API_SERVER_URL", value = "http://librechat:3080"}
                        {name = "ADMIN_PANEL_TRUSTED_ORIGINS", value = "https://" + lc.admin_ingress_host}
                    ]
                    livenessProbe = {
                        httpGet = {path = "/health", port = "http"}
                        initialDelaySeconds = 10
                        periodSeconds = 30
                    }
                    readinessProbe = {
                        httpGet = {path = "/health", port = "http"}
                        initialDelaySeconds = 5
                        periodSeconds = 10
                    }
                    resources = {
                        requests = {
                            cpu = "50m"
                            memory = "128Mi"
                        }
                        limits = {
                            cpu = "500m"
                            memory = "512Mi"
                        }
                    }
                    securityContext = {
                        allowPrivilegeEscalation = False
                        capabilities = {drop = ["ALL"]}
                    }
                }]
            }
        }
    }
}

_admin_panel_service = {
    apiVersion = "v1"
    kind = "Service"
    metadata = {
        name = lc.admin_panel.name
        namespace = _ns
    }
    spec = {
        type = "ClusterIP"
        selector = {"app" = lc.admin_panel.name}
        ports = [{name = "http", port = 80, targetPort = lc.admin_panel.port}]
    }
}

# --- CodeAPI Helm chart Applications (stateless Code Interpreter + stateful remote-bridge) ---
_codeapi_values = lambda fullname: str, api_extra_env: [any], worker_enabled: bool, profile: str -> any {
    {
        fullnameOverride = fullname
        global = {storageClass = _config.storageClass}
        hardenedSandboxMode = True
        networkPolicy = {enabled = False}
        nodeSelector = _config.nodeSelector.worker
        internalServiceAuth = {token = lc.codeapi_internal_service_token}
        egressGrant = {secret = lc.codeapi_egress_grant_secret}
        executionManifest = {
            privateKey = lc.codeapi_execution_manifest_private_key
            publicKey = lc.codeapi_execution_manifest_public_key
        }
        executionProfile = profile
        redis = {
            enabled = True
            architecture = "standalone"
            image = {
                registry = "docker.io"
                repository = "bitnamilegacy/redis"
                tag = "8.0.1-debian-12-r0"
                pullPolicy = "IfNotPresent"
            }
            auth = {
                enabled = True
                password = lc.redis_password
                existingSecret = "${fullname}-secrets"
                existingSecretPasswordKey = "redis-password"
            }
            master = {
                nodeSelector = _config.nodeSelector.worker
                persistence = {
                    enabled = True
                    size = "1Gi"
                    storageClass = _config.storageClass
                }
                resources = {
                    requests = {
                        cpu = "50m"
                        memory = "128Mi"
                    }
                    limits = {
                        cpu = "500m"
                        memory = "512Mi"
                    }
                }
            }
        }
        minio = {
            enabled = True
            mode = "standalone"
            image = {
                registry = "docker.io"
                repository = "bitnamilegacy/minio"
                tag = "2025.7.23-debian-12-r5"
                pullPolicy = "IfNotPresent"
            }
            clientImage = {
                registry = "docker.io"
                repository = "bitnamilegacy/minio-client"
                tag = "2025.7.21-debian-12-r3"
            }
            auth = {
                rootUser = "librechat"
                rootPassword = lc.minio_root_password
                existingSecret = "${fullname}-secrets"
                rootUserSecretKey = "minio-access-key"
                rootPasswordSecretKey = "minio-secret-key"
            }
            console = {enabled = False}
            defaultBuckets = "codeapi-files"
            persistence = {
                enabled = True
                size = lc.storage.minio
                storageClass = _config.storageClass
            }
            nodeSelector = _config.nodeSelector.worker
        }
        fileServer = {
            enabled = True
            replicaCount = 1
            image = {
                repository = "ghcr.io/librechat-ai/code-interpreter-file-server"
                tag = lc.codeapi_image_tag
                pullPolicy = "IfNotPresent"
            }
            service = {type = "ClusterIP", port = 3000}
            resources = {
                requests = {
                    cpu = "50m"
                    memory = "128Mi"
                }
                limits = {
                    cpu = "500m"
                    memory = "512Mi"
                }
            }
        }
        toolCallServer = {
            enabled = True
            replicaCount = 1
            image = {
                repository = "ghcr.io/librechat-ai/code-interpreter-tool-call-server"
                tag = lc.codeapi_image_tag
                pullPolicy = "IfNotPresent"
            }
            service = {type = "ClusterIP", port = 3033}
            resources = {
                requests = {
                    cpu = "50m"
                    memory = "128Mi"
                }
                limits = {
                    cpu = "500m"
                    memory = "512Mi"
                }
            }
        }
        egressGateway = {
            enabled = True
            replicaCount = 1
            image = {
                repository = "ghcr.io/librechat-ai/code-interpreter-egress-gateway"
                tag = lc.codeapi_image_tag
                pullPolicy = "IfNotPresent"
            }
            service = {type = "ClusterIP", port = 3190}
            resources = {
                requests = {
                    cpu = "50m"
                    memory = "128Mi"
                }
                limits = {
                    cpu = "500m"
                    memory = "512Mi"
                }
            }
        }
        api = {
            enabled = True
            replicaCount = 1
            image = {
                repository = "ghcr.io/librechat-ai/code-interpreter-api"
                tag = lc.codeapi_image_tag
                pullPolicy = "IfNotPresent"
            }
            service = {type = "ClusterIP", port = 3112}
            strategy = {type = "Recreate"}
            ingress = {enabled = False}
            extraEnv = api_extra_env
            resources = {
                requests = {
                    cpu = "100m"
                    memory = "256Mi"
                }
                limits = {
                    cpu = "1000m"
                    memory = "1Gi"
                }
            }
        }
        workerSandbox = {
            enabled = worker_enabled
            replicaCount = 1
            workerImage = {
                repository = "ghcr.io/librechat-ai/code-interpreter-worker"
                tag = lc.codeapi_image_tag
                pullPolicy = "IfNotPresent"
            }
            sandboxImage = {
                repository = "ghcr.io/librechat-ai/code-interpreter-sandbox-runner"
                tag = lc.codeapi_image_tag
                pullPolicy = "IfNotPresent"
            }
            kvmEnabled = True
            kvmGid = 108
            launcher = {
                vcpus = 2
                ramMib = 2048
                logLevel = 3
                filterVsockEnotconn = True
            }
            resources = {
                requests = {
                    cpu = "500m"
                    memory = "1Gi"
                }
                limits = {
                    cpu = "2"
                    memory = "3Gi"
                }
            }
            config = {
                pythonConcurrency = 1
                otherConcurrency = 4
                jobWindow = 1000
                jobTimeout = 25000
            }
            sandbox = {
                port = 2000
                maxProcessCount = 100
                runCpuTime = 15000
                runTimeout = 15000
                compileCpuTime = 10000
                compileTimeout = 10000
                outputMaxSize = 65536
                maxOpenFiles = 2048
                executeBodyLimit = "50mb"
                disableNetworking = True
                maxConcurrentJobs = 4
                perJobUids = True
                jobUidBase = 200000
                jobGidBase = 200000
            }
            packages = {source = "image"}
            serviceWorker = {
                replicaCount = 1
                nodeSelector = _config.nodeSelector.worker
            }
            sandboxRunner = {
                replicaCount = 1
                privileged = True
                nodeSelector = _config.nodeSelector.worker
                gracefulDrain = {enabled = False}
                fdLivenessLimit = 40000
                clockSkewLivenessLimitSeconds = 10
                clockSkewLivenessJitterSeconds = 2
            }
        }
    }
}

_codeapi_auth_env = [
    {name = "CODEAPI_AUTH_PROVIDER", value = "librechat-jwt"}
    {
        name = "CODEAPI_JWT_PUBLIC_KEY"
        valueFrom = {
            secretKeyRef = {name = "librechat-codeapi-jwt", key = "public-key"}
        }
    }
    {name = "CODEAPI_JWT_KID", value = lc.codeapi_jwt_kid}
    {name = "CODEAPI_JWT_ISSUER", value = "librechat"}
    {name = "CODEAPI_JWT_AUDIENCE", value = "codeapi"}
    {name = "CODEAPI_JWT_SINGLE_TENANT_ID", value = "legacy"}
    {name = "CODEAPI_TENANT_ISOLATION_STRICT", value = "false"}
]

_codeapi_bridge_env = [
    {name = "CODEAPI_SANDBOX_BACKEND", value = "remote-bridge"}
    {name = "CODEAPI_RUNTIME_SESSION_MODE", value = "affinity"}
    {name = "CODEAPI_BRIDGE_AUTH_MODE", value = "paired"}
    {name = "CODEAPI_BRIDGE_DYNAMIC_WORKERS", value = "true"}
    {
        name = "CODEAPI_BRIDGE_TOKEN"
        valueFrom = {
            secretKeyRef = {name = "librechat-codeapi-bridge", key = "bridge-token"}
        }
    }
]

_codeapi_stateless_app = argoproj.Application {
    metadata = {
        name = "codeapi"
        namespace = _config.argocd.namespace
    }
    spec = {
        destination = {
            namespace = _ns
            name = "in-cluster"
        }
        project = "default"
        source = {
            repoURL = lc.codeapi_chart.repo_url
            path = lc.codeapi_chart.path
            targetRevision = "master"
            helm = {
                values = yaml.encode(_codeapi_values("codeapi", _codeapi_auth_env, True, "default"))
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

_codeapi_stateful_app = argoproj.Application {
    metadata = {
        name = "codeapi-stateful"
        namespace = _config.argocd.namespace
    }
    spec = {
        destination = {
            namespace = _ns
            name = "in-cluster"
        }
        project = "default"
        source = {
            repoURL = lc.codeapi_chart.repo_url
            path = lc.codeapi_chart.path
            targetRevision = "master"
            helm = {
                values = yaml.encode(_codeapi_values("codeapi-stateful", _codeapi_auth_env + _codeapi_bridge_env, False, "stateful"))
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

# --- Ingresses ---
_librechat_ingress = {
    apiVersion = "networking.k8s.io/v1"
    kind = "Ingress"
    metadata = {
        name = "librechat"
        namespace = _ns
        annotations = {
            "kubernetes.io/ingress.class" = "nginx"
            "nginx.ingress.kubernetes.io/proxy-body-size" = "0"
            "nginx.ingress.kubernetes.io/proxy-read-timeout" = "300"
            "nginx.ingress.kubernetes.io/proxy-send-timeout" = "300"
        }
    }
    spec = {
        tls = [{
            hosts = [lc.ingress_host]
            secretName = "mansion-net-tls"
        }]
        rules = [{
            host = lc.ingress_host
            http = {
                paths = [{
                    path = "/"
                    pathType = "Prefix"
                    backend = {
                        service = {
                            name = "librechat"
                            port = {number = 3080}
                        }
                    }
                }]
            }
        }]
    }
}

_librechat_admin_ingress = {
    apiVersion = "networking.k8s.io/v1"
    kind = "Ingress"
    metadata = {
        name = "librechat-admin-panel"
        namespace = _ns
        annotations = {
            "kubernetes.io/ingress.class" = "nginx"
            "nginx.ingress.kubernetes.io/proxy-body-size" = "50m"
            "nginx.ingress.kubernetes.io/proxy-read-timeout" = "120"
            "nginx.ingress.kubernetes.io/proxy-send-timeout" = "120"
        }
    }
    spec = {
        tls = [{
            hosts = [lc.admin_ingress_host]
            secretName = "mansion-net-tls"
        }]
        rules = [{
            host = lc.admin_ingress_host
            http = {
                paths = [{
                    path = "/"
                    pathType = "Prefix"
                    backend = {
                        service = {
                            name = lc.admin_panel.name
                            port = {number = 80}
                        }
                    }
                }]
            }
        }]
    }
}

_codeapi_stateful_ingress = {
    apiVersion = "networking.k8s.io/v1"
    kind = "Ingress"
    metadata = {
        name = "codeapi-bridge"
        namespace = _ns
        annotations = {
            "kubernetes.io/ingress.class" = "nginx"
            "nginx.ingress.kubernetes.io/proxy-body-size" = "50m"
            "nginx.ingress.kubernetes.io/proxy-read-timeout" = "300"
            "nginx.ingress.kubernetes.io/proxy-send-timeout" = "300"
        }
    }
    spec = {
        tls = [{
            hosts = [lc.codeapi_bridge_ingress_host]
            secretName = "mansion-net-tls"
        }]
        rules = [{
            host = lc.codeapi_bridge_ingress_host
            http = {
                paths = [{
                    path = "/"
                    pathType = "Prefix"
                    backend = {
                        service = {
                            name = "codeapi-stateful-api"
                            port = {number = 3112}
                        }
                    }
                }]
            }
        }]
    }
}

# --- Stateful/attached worker (built from pinned @librechat/code source) ---
_code_worker_pvc = k8s.PersistentVolumeClaim {
    metadata = {
        name = lc.worker.name + "-data"
        namespace = _ns
    }
    spec = {
        accessModes = ["ReadWriteOnce"]
        storageClassName = _config.storageClass
        resources = {
            requests = {storage = lc.worker.workspace_size}
        }
    }
}

_code_worker_script = """set -e
export DEBIAN_FRONTEND=noninteractive
apt-get update >/dev/null
apt-get install -y --no-install-recommends git ca-certificates bubblewrap socat ripgrep jq >/dev/null
umask 077
mkdir -p /data/workspaces /data/config/environments
chmod 700 /data/config /data/config/environments /data/workspaces
printf 'name: primary\nroot: /data/workspaces\n' > /data/config/environments/primary.yaml
chmod 600 /data/config/environments/primary.yaml
if [ ! -d /data/source/.git ]; then
  git clone --depth 1 --branch v1.29.2 https://github.com/LibreChat-AI/code-interpreter.git /data/source
fi
cd /data/source/packages/code
if [ ! -d node_modules/typescript ]; then
  npm ci --include=dev
fi
npm run build
npm link >/dev/null
if [ ! -f /data/config/identity.json ]; then
  echo "Worker is not paired yet; waiting for /data/config/identity.json"
  while [ ! -f /data/config/identity.json ]; do sleep 30; done
fi
export LIBRECHAT_CODE_URL="https://codeapi-bridge.mansion.metacoma.org/v1"
export LIBRECHAT_CODE_WORKER_ID="k8s-local"
export LIBRECHAT_CODE_IDENTITY_FILE="/data/config/identity.json"
exec librechat-code run --environment /data/config/environments/primary.yaml
"""

_code_worker_deployment = {
    apiVersion = "apps/v1"
    kind = "Deployment"
    metadata = {
        name = lc.worker.name
        namespace = _ns
        labels = {"app" = lc.worker.name}
    }
    spec = {
        replicas = 1
        strategy = {type = "Recreate"}
        selector = {
            matchLabels = {"app" = lc.worker.name}
        }
        template = {
            metadata = {
                labels = {"app" = lc.worker.name}
            }
            spec = {
                nodeSelector = _config.nodeSelector.worker
                containers = [{
                    name = "worker"
                    image = lc.worker_image
                    imagePullPolicy = "IfNotPresent"
                    command = ["/bin/bash", "-c", _code_worker_script]
                    env = [
                        {name = "HOME", value = "/root"}
                        {name = "NODE_ENV", value = "development"}
                    ]
                    securityContext = {
                        allowPrivilegeEscalation = True
                        runAsUser = 0
                    }
                    resources = {
                        requests = {
                            cpu = "200m"
                            memory = "512Mi"
                        }
                        limits = {
                            cpu = "2"
                            memory = "2Gi"
                        }
                    }
                    volumeMounts = [
                        {
                            name = "data"
                            mountPath = "/data"
                        }
                    ]
                }]
                volumes = [
                    {
                        name = "data"
                        persistentVolumeClaim = {claimName = lc.worker.name + "-data"}
                    }
                ]
            }
        }
    }
}

# --- Namespace and manifests ---
_namespace = k8s.Namespace {
    metadata = {
        name = _ns
    }
}

manifests = [_namespace] + [
    _librechat_secret
    _mongodb_secret
    _redis_secret
    _vectordb_secret
    _codeapi_jwt_secret
    _codeapi_bridge_secret
    _admin_panel_secret
    _librechat_app
    _rag_cache_pvc
    _admin_panel_deployment
    _admin_panel_service
    _codeapi_stateless_app
    _codeapi_stateful_app
    _librechat_ingress
    _librechat_admin_ingress
    _codeapi_stateful_ingress
    _code_worker_pvc
    _code_worker_deployment
]
