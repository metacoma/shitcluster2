import k8s.api.core.v1 as k8s
import argoproj.v1alpha1 as argoproj
import yaml
import json
import config as cfg

_config = cfg.config
ow = _config.openwebui
ov = _config.openviking
pg = ow.postgres
term = ow.terminal
pi = ow.pi
_ns = ow.namespace

_default_model = "openai/deepseek-v4.1-flash"

_terminal_resource_name = lambda profile : any -> str {
    term.name + "-" + profile.name
}

# --- Connection JSON values (refs are resolved by vals at render time) ---
# `+` terminates a vals expression embedded inside a larger string / JSON value.
_tool_server_connections = json.encode([
    {
        type = "mcp"
        url = ow.research_mcp_url
        path = "openapi.json"
        auth_type = "bearer"
        key = ow.research_mcp_token + "+"
        headers = {}
        config = {
            enable = True
            access_grants = []
        }
        info = {
            id = "research_mcp"
            name = "Research MCP"
            description = "Optimized web search, Markdown page reading, grep, links and browser_raw"
        }
    }
    {
        type = "mcp"
        url = ov.mcp_url
        path = "mcp"
        auth_type = "bearer"
        key = ov.user_api_key + "+"
        headers = {}
        config = {
            enable = True
            access_grants = []
        }
        info = {
            id = "openviking"
            name = "OpenViking"
            description = "OpenViking context database: long-term memory, knowledge RAG and skills"
        }
    }
])

_machine_connections = json.encode([
    {
        id = profile.name
        name = profile.name
        enabled = True
        url = "http://" + _terminal_resource_name(profile) + ":" + str(term.port)
        key = ow.open_terminal_api_key + "+"
        auth_type = "bearer"
        config = {
            access_grants = []
        }
    }
    for profile in term.profiles
])

_database_url = "postgresql://${pg.user}:${ow.db_password}+@${pg.name}:5432/${pg.database}"

# --- Secrets (all values resolved by vals from Vault at render time) ---
_openwebui_secret = k8s.Secret {
    metadata = {
        name = "openwebui-secrets"
        namespace = _ns
    }
    type = "Opaque"
    stringData = {
        WEBUI_SECRET_KEY = ow.webui_secret_key
        OPENAI_API_KEY = ow.litellm_api_key
        WEBUI_ADMIN_PASSWORD = ow.admin_password
        DATABASE_URL = _database_url
        TOOL_SERVER_CONNECTIONS = _tool_server_connections
        MACHINE_CONNECTIONS = _machine_connections
        RESEARCH_MCP_TOKEN = ow.research_mcp_token
        GH_TOKEN = ow.github_token
        OPEN_TERMINAL_API_KEY = ow.open_terminal_api_key
        OPENVIKING_API_KEY = ov.user_api_key
    }
}

_openwebui_db_secret = k8s.Secret {
    metadata = {
        name = "openwebui-db"
        namespace = _ns
    }
    type = "Opaque"
    stringData = {
        POSTGRES_PASSWORD = ow.db_password
    }
}

# --- PostgreSQL + pgvector ---
_postgres_statefulset = {
    apiVersion = "apps/v1"
    kind = "StatefulSet"
    metadata = {
        name = pg.name
        namespace = _ns
        labels = {app = pg.name}
    }
    spec = {
        serviceName = pg.name
        replicas = 1
        selector = {
            matchLabels = {app = pg.name}
        }
        template = {
            metadata = {
                labels = {app = pg.name}
            }
            spec = {
                nodeSelector = _config.nodeSelector.worker
                securityContext = {
                    fsGroup = 1001
                    fsGroupChangePolicy = "Always"
                }
                containers = [{
                    name = "postgresql"
                    image = pg.image
                    imagePullPolicy = "IfNotPresent"
                    securityContext = {
                        allowPrivilegeEscalation = False
                        capabilities = {drop = ["ALL"]}
                        privileged = False
                        readOnlyRootFilesystem = True
                        runAsGroup = 1001
                        runAsNonRoot = True
                        runAsUser = 1001
                        seccompProfile = {type = "RuntimeDefault"}
                    }
                    ports = [{
                        name = "tcp-postgresql"
                        containerPort = pg.port
                        protocol = "TCP"
                    }]
                    env = [
                        {name = "BITNAMI_DEBUG", value = "false"}
                        {name = "POSTGRESQL_PORT_NUMBER", value = "5432"}
                        {name = "POSTGRESQL_VOLUME_DIR", value = "/bitnami/postgresql"}
                        {name = "PGDATA", value = "/bitnami/postgresql/data"}
                        {
                            name = "POSTGRES_PASSWORD"
                            valueFrom = {
                                secretKeyRef = {
                                    name = "openwebui-db"
                                    key = "POSTGRES_PASSWORD"
                                }
                            }
                        }
                        {name = "POSTGRES_DATABASE", value = pg.database}
                        {name = "POSTGRESQL_ENABLE_LDAP", value = "no"}
                        {name = "POSTGRESQL_ENABLE_TLS", value = "no"}
                        {name = "POSTGRESQL_LOG_HOSTNAME", value = "false"}
                        {name = "POSTGRESQL_LOG_CONNECTIONS", value = "false"}
                        {name = "POSTGRESQL_LOG_DISCONNECTIONS", value = "false"}
                        {name = "POSTGRESQL_PGAUDIT_LOG_CATALOG", value = "off"}
                        {name = "POSTGRESQL_CLIENT_MIN_MESSAGES", value = "error"}
                        {name = "POSTGRESQL_SHARED_PRELOAD_LIBRARIES", value = "pgaudit"}
                    ]
                    volumeMounts = [
                        {
                            name = "empty-dir"
                            mountPath = "/tmp"
                            subPath = "tmp-dir"
                        }
                        {
                            name = "empty-dir"
                            mountPath = "/opt/bitnami/postgresql/conf"
                            subPath = "app-conf-dir"
                        }
                        {
                            name = "empty-dir"
                            mountPath = "/opt/bitnami/postgresql/tmp"
                            subPath = "app-tmp-dir"
                        }
                        {
                            name = "dshm"
                            mountPath = "/dev/shm"
                        }
                        {
                            name = "data"
                            mountPath = "/bitnami/postgresql"
                        }
                    ]
                    livenessProbe = {
                        exec = {
                            command = [
                                "/bin/sh"
                                "-c"
                                "exec pg_isready -U " + pg.user + " -d dbname=" + pg.database + " -h 127.0.0.1 -p 5432"
                            ]
                        }
                        failureThreshold = 6
                        initialDelaySeconds = 30
                        periodSeconds = 10
                        timeoutSeconds = 5
                    }
                    readinessProbe = {
                        exec = {
                            command = [
                                "/bin/sh"
                                "-c"
                                "exec pg_isready -U " + pg.user + " -d dbname=" + pg.database + " -h 127.0.0.1 -p 5432"
                            ]
                        }
                        failureThreshold = 6
                        initialDelaySeconds = 20
                        periodSeconds = 10
                        timeoutSeconds = 5
                    }
                    resources = {
                        requests = {
                            cpu = "100m"
                            memory = "256Mi"
                        }
                        limits = {
                            cpu = "500m"
                            memory = "1Gi"
                        }
                    }
                }]
                volumes = [
                    {name = "empty-dir", emptyDir = {}}
                    {name = "dshm", emptyDir = {medium = "Memory"}}
                ]
            }
        }
        volumeClaimTemplates = [{
            metadata = {
                name = "data"
            }
            spec = {
                accessModes = ["ReadWriteOnce"]
                storageClassName = _config.storageClass
                resources = {
                    requests = {
                        storage = ow.storage.postgres
                    }
                }
            }
        }]
    }
}

_postgres_service = {
    apiVersion = "v1"
    kind = "Service"
    metadata = {
        name = pg.name
        namespace = _ns
        labels = {app = pg.name}
    }
    spec = {
        type = "ClusterIP"
        selector = {app = pg.name}
        ports = [{
            name = "tcp-postgresql"
            port = pg.port
            targetPort = "tcp-postgresql"
        }]
    }
}

# --- Pi coding agent config for Open Terminal ---
# models.json keeps the LiteLLM key out of Git: Pi expands $LITELLM_API_KEY from
# the container env, which is sourced from openwebui-secrets (OPENAI_API_KEY).
_pi_models_json_for = lambda profile : any -> str {
    json.encode({
        providers = {
            litellm = {
                name = "LiteLLM (ai.mansion.metacoma.org)"
                baseUrl = pi.litellm_base_url
                api = "openai-completions"
                apiKey = "$LITELLM_API_KEY"
                models = [{
                    id = pi.model
                    name = "DeepSeek V4.1 Flash"
                    reasoning = True
                    # Project Maya's current deepseek-v4.1-flash run has context 1048576
                    # and vision enabled (images: true, input modalities text+image).
                    input = ["text", "image"]
                    contextWindow = 1048576
                    maxTokens = profile.maxTokens
                    # Pi hides xhigh/max unless explicitly mapped. Deep needs
                    # thinkingLevelMap max -> max so defaultThinkingLevel=max
                    # is not clamped to high.
                    thinkingLevelMap = profile.thinkingLevelMap
                }]
            }
        }
    })
}

_pi_settings_json_for = lambda profile : any -> str {
    json.encode({
        defaultProvider = pi.provider
        defaultModel = pi.model
        defaultProjectTrust = "always"
        defaultThinkingLevel = profile.thinkingLevel
        compaction = {enabled = False}
        theme = "dark"
    })
}

_pi_mcp_json = json.encode({
    mcpServers = {
        mcphub = {
            url = pi.mcphub_url
            exposure = "direct"
            description = "MCPhub MCP gateway"
        }
        "research-mcp" = {
            url = ow.research_mcp_url
            headers = {
                Authorization = "Bearer \${RESEARCH_MCP_TOKEN}"
            }
            exposure = "direct"
            description = "Research MCP: optimized web search, Markdown page reading, grep, links and browser_raw"
        }
    }
})

# OpenViking Pi extension settings (credentials come from OPENVIKING_URL/API_KEY env).
# Embedding-backed searches can exceed the default 15s MCP tool-call timeout under
# load (TEI embedding calls observed at 30-90s), so allow Pi tool calls to wait.
_pi_openviking_config_json = json.encode({
    url = ov.public_url
    plugin = {
        pi = {
            enabled = True
            autoCapture = True
            takeoverEnabled = False
            timeoutMs = 120000
        }
    }
})

# Appended to Pi's system prompt via ~/.pi/agent/APPEND_SYSTEM.md.
# Pi loads Open WebUI skills through the Open Terminal tunnel's owui CLI.
_pi_append_system_md = """When the user references a skill using $<skill-name>:

1. Run `owui skills list` to resolve its ID.
2. Run `owui skills get <skill-id>` to download it.
3. Read `skills/<skill-id>/SKILL.md`.
4. Follow the skill instructions.
5. Use its supporting files when necessary.
"""

_open_terminal_pi_configs = [
    k8s.ConfigMap {
        metadata = {
            name = _terminal_resource_name(profile) + "-pi-config"
            namespace = _ns
        }
        data = {
            "models.json" = _pi_models_json_for(profile)
            "settings.json" = _pi_settings_json_for(profile)
            "mcp.json" = _pi_mcp_json
            "APPEND_SYSTEM.md" = _pi_append_system_md
            "ovcli.conf" = _pi_openviking_config_json
        }
    }
    for profile in term.profiles
]

# --- Open Terminal (code execution "machines") ---
_terminal_service_account = term.name

# The image ships a static in-cluster kubeconfig at /etc/kubernetes/kubeconfig;
# the mounted ServiceAccount token is read via tokenFile by kubectl/client-go.
_open_terminal_rbac = [
    k8s.ServiceAccount {
        metadata = {
            name = _terminal_service_account
            namespace = _ns
        }
    },
    {
        apiVersion = "rbac.authorization.k8s.io/v1"
        kind = "ClusterRoleBinding"
        metadata = {
            name = _terminal_service_account + "-admin"
        }
        roleRef = {
            apiGroup = "rbac.authorization.k8s.io"
            kind = "ClusterRole"
            name = "cluster-admin"
        }
        subjects = [{
            kind = "ServiceAccount"
            name = _terminal_service_account
            namespace = _ns
        }]
    }
]

_open_terminal_pvcs = [
    k8s.PersistentVolumeClaim {
        metadata = {
            name = _terminal_resource_name(profile) + "-data"
            namespace = _ns
        }
        spec = {
            accessModes = ["ReadWriteOnce"]
            storageClassName = _config.storageClass
            resources = {
                requests = {
                    storage = ow.storage.terminal
                }
            }
        }
    }
    for profile in term.profiles
]

_open_terminal_deployments = [
    {
        apiVersion = "apps/v1"
        kind = "Deployment"
        metadata = {
            name = _terminal_resource_name(profile)
            namespace = _ns
            labels = {app = _terminal_resource_name(profile)}
        }
        spec = {
            replicas = 1
            strategy = {type = "Recreate"}
            selector = {
                matchLabels = {app = _terminal_resource_name(profile)}
            }
            template = {
                metadata = {
                    labels = {app = _terminal_resource_name(profile)}
                    annotations = {
                        # Roll the pod on ConfigMap changes; subPath mounts do not hot-reload.
                        "openwebui.metacoma.org/pi-config-revision" = json.encode({
                            models = _pi_models_json_for(profile)
                            settings = _pi_settings_json_for(profile)
                            mcp = _pi_mcp_json
                            append = _pi_append_system_md
                            openviking = _pi_openviking_config_json
                        })
                    }
                }
                spec = {
                    nodeSelector = _config.nodeSelector.worker
                    serviceAccountName = _terminal_service_account
                    # Open Terminal image runs as uid 1000 ("user"); make the fresh Longhorn
                    # volume writable for the container's non-root user.
                    securityContext = {fsGroup = 1000}
                    initContainers = [{
                        # Pi and KCL are baked into term.image; prepare writable PVC
                        # directories and drop the old Pi symlink installed by earlier
                        # revisions so /usr/local/bin/pi from the image is used.
                        name = "prepare"
                        image = term.image
                        imagePullPolicy = "IfNotPresent"
                        securityContext = {runAsUser = 0, runAsGroup = 0}
                        command = ["sh", "-ce", "set -eu; rm -f /home/user/.local/bin/pi; rm -rf /home/user/.pi/agent/extensions/openviking; mkdir -p /home/user/.pi/agent/sessions /home/user/.pi/agent/extensions/openviking /home/user/.openviking /home/user/.cache/kcl; cp -a /opt/openviking-pi-extension/. /home/user/.pi/agent/extensions/openviking/; chown -R 1000:1000 /home/user/.pi /home/user/.openviking /home/user/.cache/kcl"]
                        volumeMounts = [{name = "data", mountPath = "/home/user"}]
                    }]
                    containers = [{
                        name = "open-terminal"
                        image = term.image
                        imagePullPolicy = "IfNotPresent"
                        ports = [{
                            name = "http"
                            containerPort = term.port
                        }]
                        env = [{
                            name = "OPEN_TERMINAL_API_KEY"
                            valueFrom = {
                                secretKeyRef = {
                                    name = "openwebui-secrets"
                                    key = "OPEN_TERMINAL_API_KEY"
                                }
                            }
                        }, {
                            name = "LITELLM_API_KEY"
                            valueFrom = {
                                secretKeyRef = {
                                    name = "openwebui-secrets"
                                    key = "OPENAI_API_KEY"
                                }
                            }
                        }, {
                            name = "KCL_CACHE_PATH"
                            value = "/home/user/.cache/kcl"
                        }, {
                            name = "KCL_PKG_PATH"
                            value = "/home/user/.cache/kcl"
                        }, {
                            name = "RESEARCH_MCP_TOKEN"
                            valueFrom = {
                                secretKeyRef = {
                                    name = "openwebui-secrets"
                                    key = "RESEARCH_MCP_TOKEN"
                                }
                            }
                        }, {
                            name = "GH_TOKEN"
                            valueFrom = {
                                secretKeyRef = {
                                    name = "openwebui-secrets"
                                    key = "GH_TOKEN"
                                }
                            }
                        }, {
                            name = "OPENVIKING_API_KEY"
                            valueFrom = {
                                secretKeyRef = {
                                    name = "openwebui-secrets"
                                    key = "OPENVIKING_API_KEY"
                                }
                            }
                        }, {
                            name = "OPENVIKING_URL"
                            value = ov.public_url
                        }, {
                            name = "KUBECONFIG"
                            value = "/etc/kubernetes/kubeconfig"
                        }]
                        volumeMounts = [
                            {
                                name = "data"
                                mountPath = "/home/user"
                            }
                            {
                                name = "pi-config"
                                mountPath = "/home/user/.pi/agent/models.json"
                                subPath = "models.json"
                                readOnly = True
                            }
                            {
                                name = "pi-config"
                                mountPath = "/home/user/.pi/agent/settings.json"
                                subPath = "settings.json"
                                readOnly = True
                            }
                            {
                                name = "pi-config"
                                mountPath = "/home/user/.pi/agent/mcp.json"
                                subPath = "mcp.json"
                                readOnly = True
                            }
                            {
                                name = "pi-config"
                                mountPath = "/home/user/.pi/agent/APPEND_SYSTEM.md"
                                subPath = "APPEND_SYSTEM.md"
                                readOnly = True
                            }
                            {
                                name = "pi-config"
                                mountPath = "/home/user/.openviking/ovcli.conf"
                                subPath = "ovcli.conf"
                                readOnly = True
                            }
                        ]
                        livenessProbe = {
                            httpGet = {path = "/health", port = "http"}
                            periodSeconds = 30
                            timeoutSeconds = 5
                            failureThreshold = 3
                        }
                        readinessProbe = {
                            httpGet = {path = "/health", port = "http"}
                            periodSeconds = 10
                            timeoutSeconds = 5
                        }
                        resources = {
                            requests = {
                                cpu = "200m"
                                memory = "512Mi"
                            }
                            limits = {
                                cpu = "1"
                                memory = "2Gi"
                            }
                        }
                    }]
                    volumes = [{
                        name = "data"
                        persistentVolumeClaim = {
                            claimName = _terminal_resource_name(profile) + "-data"
                        }
                    }, {
                        name = "pi-config"
                        configMap = {
                            name = _terminal_resource_name(profile) + "-pi-config"
                        }
                    }]
                }
            }
        }
    }
    for profile in term.profiles
]

_open_terminal_services = [
    {
        apiVersion = "v1"
        kind = "Service"
        metadata = {
            name = _terminal_resource_name(profile)
            namespace = _ns
            labels = {app = _terminal_resource_name(profile)}
        }
        spec = {
            type = "ClusterIP"
            selector = {app = _terminal_resource_name(profile)}
            ports = [{
                name = "http"
                port = term.port
                targetPort = "http"
            }]
        }
    }
    for profile in term.profiles
]

# --- Open WebUI Helm chart values ---
_openwebui_values = {
    fullnameOverride = "openwebui"
    workload = {kind = "Deployment"}
    strategy = {type = "Recreate"}
    image = {
        repository = "ghcr.io/open-webui/open-webui"
        tag = ow.helm.app_version
        pullPolicy = "IfNotPresent"
    }
    ollama = {enabled = False}
    pipelines = {enabled = False}
    terminals = {enabled = False}
    tika = {enabled = False}
    replicaCount = 1
    websocket = {
        enabled = True
        manager = ""
        redis = {enabled = False}
    }
    persistence = {
        enabled = True
        provider = "local"
        storageClass = _config.storageClass
        accessModes = ["ReadWriteOnce"]
        size = ow.storage.data
        annotations = {"helm.sh/resource-policy" = "keep"}
    }
    service = {
        type = "ClusterIP"
        port = 80
        containerPort = 8080
    }
    ingress = {
        enabled = True
        class = "nginx"
        host = ow.ingress_host
        additionalHosts = [ow.chat_ingress_host]
        tls = True
        existingSecret = "mansion-net-tls"
        annotations = {
            "nginx.ingress.kubernetes.io/proxy-body-size" = "0"
            "nginx.ingress.kubernetes.io/proxy-buffering" = "off"
            "nginx.ingress.kubernetes.io/proxy-read-timeout" = "300"
            "nginx.ingress.kubernetes.io/proxy-send-timeout" = "300"
        }
    }
    enableOpenaiApi = True
    openaiBaseApiUrl = ow.litellm_base_url
    openaiApiKeyExistingSecret = "openwebui-secrets"
    openaiApiKeyExistingSecretKey = "OPENAI_API_KEY"
    nodeSelector = _config.nodeSelector.worker
    startupProbe = {
        httpGet = {path = "/health", port = "http"}
        periodSeconds = 10
        timeoutSeconds = 5
        failureThreshold = 60
    }
    readinessProbe = {
        httpGet = {path = "/ready", port = "http"}
        periodSeconds = 10
        timeoutSeconds = 5
    }
    livenessProbe = {
        httpGet = {path = "/health", port = "http"}
        periodSeconds = 30
        timeoutSeconds = 5
        failureThreshold = 3
    }
    resources = {
        requests = {
            cpu = "500m"
            memory = "1Gi"
        }
        limits = {
            cpu = "2"
            memory = "4Gi"
        }
    }
    extraEnvVars = {
        WEBUI_SECRET_KEY = {
            valueFrom = {
                secretKeyRef = {name = "openwebui-secrets", key = "WEBUI_SECRET_KEY"}
            }
        }
        WEBUI_URL = {value = "https://" + ow.ingress_host}
        WEBUI_ADMIN_EMAIL = {value = ow.admin_email}
        WEBUI_ADMIN_NAME = {value = ow.admin_name}
        WEBUI_ADMIN_PASSWORD = {
            valueFrom = {
                secretKeyRef = {name = "openwebui-secrets", key = "WEBUI_ADMIN_PASSWORD"}
            }
        }
        ENABLE_PERSISTENT_CONFIG = {value = "False"}
        WEBUI_AUTH = {value = "True"}
        ENABLE_SIGNUP = {value = "False"}
        DEFAULT_USER_ROLE = {value = "pending"}
        WEBUI_SESSION_COOKIE_SECURE = {value = "True"}
        WEBUI_AUTH_COOKIE_SECURE = {value = "True"}
        UVICORN_WORKERS = {value = "1"}
        ENABLE_DB_MIGRATIONS = {value = "True"}
        DATABASE_URL = {
            valueFrom = {
                secretKeyRef = {name = "openwebui-secrets", key = "DATABASE_URL"}
            }
        }
        VECTOR_DB = {value = "pgvector"}
        PGVECTOR_CREATE_EXTENSION = {value = "True"}
        PGVECTOR_INITIALIZE_MAX_VECTOR_LENGTH = {value = "384"}
        EMBEDDING_MODEL = {value = "sentence-transformers/all-MiniLM-L6-v2"}
        EMBEDDING_MODEL_AUTO_UPDATE = {value = "False"}
        EMBEDDING_ENGINE = {value = ""}
        ENABLE_OPENAI_API = {value = "True"}
        DEFAULT_MODELS = {value = _default_model}
        ENABLE_MEMORIES = {value = "True"}
        ENABLE_SUBAGENTS = {value = "True"}
        SKILL_CONTENT_MAX_CHARS = {value = "50000"}
        ENABLE_WEB_SEARCH = {value = "True"}
        WEB_SEARCH_ENGINE = {value = "duckduckgo"}
        WEB_SEARCH_RESULT_COUNT = {value = "3"}
        WEB_SEARCH_CONCURRENT_REQUESTS = {value = "1"}
        ENABLE_CODE_EXECUTION = {value = "True"}
        CODE_EXECUTION_ENGINE = {value = "pyodide"}
        ENABLE_CODE_INTERPRETER = {value = "True"}
        CODE_INTERPRETER_ENGINE = {value = "pyodide"}
        ENABLE_COMMUNITY_SHARING = {value = "False"}
        ENABLE_VERSION_UPDATE_CHECK = {value = "False"}
        MCP_INITIALIZE_TIMEOUT = {value = "60"}
        AIOHTTP_CLIENT_TIMEOUT_TOOL_SERVER = {value = "120"}
        TOOL_SERVER_CONNECTIONS = {
            valueFrom = {
                secretKeyRef = {name = "openwebui-secrets", key = "TOOL_SERVER_CONNECTIONS"}
            }
        }
        MACHINE_CONNECTIONS = {
            valueFrom = {
                secretKeyRef = {name = "openwebui-secrets", key = "MACHINE_CONNECTIONS"}
            }
        }
    }
}

_openwebui_app = argoproj.Application {
    metadata = {
        name = ow.helm.release_name
        namespace = _config.argocd.namespace
    }
    spec = {
        destination = {
            namespace = _ns
            name = "in-cluster"
        }
        project = "default"
        source = {
            chart = ow.helm.chart_name
            repoURL = ow.helm.repo
            targetRevision = ow.helm.chart_version
            helm = {
                values = yaml.encode(_openwebui_values)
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

_namespace = k8s.Namespace {
    metadata = {
        name = _ns
    }
}

manifests = [
    _namespace
    _openwebui_secret
    _openwebui_db_secret
    _postgres_statefulset
    _postgres_service
    _open_terminal_rbac
    _open_terminal_pvcs
    _open_terminal_pi_configs
    _open_terminal_deployments
    _open_terminal_services
    _openwebui_app
]
