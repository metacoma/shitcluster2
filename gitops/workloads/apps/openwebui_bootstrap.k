import k8s.api.core.v1 as k8s
import k8s.api.batch.v1 as batch
import config as cfg
import file

_config = cfg.config
ow = _config.openwebui
_ns = ow.namespace

# Declarative workspace data: skills, ChatGPT-like prompt, and model preset
# (toolIds + system prompt injected by reconciler + thinking model control).
_bootstrap_data_cm = k8s.ConfigMap {
    metadata = {
        name = "openwebui-bootstrap-data"
        namespace = _ns
        annotations = {
            "argocd.argoproj.io/sync-wave" = "-2"
        }
    }
    data = {
        "prompt.txt" = file.read("apps/openwebui_data/prompts/chatgpt-like.md")
        "model.json" = file.read("apps/openwebui_data/model.json")
        "skills.json" = file.read("apps/openwebui_data/skills.json")
        "avito-search.md" = file.read("apps/openwebui_data/skills/avito-search.md")
        "wildberries-search.md" = file.read("apps/openwebui_data/skills/wildberries-search.md")
        "saratov-cinema.md" = file.read("apps/openwebui_data/skills/saratov-cinema.md")
        "ozon-search.md" = file.read("apps/openwebui_data/skills/ozon-search.md")
        "visualize.md" = file.read("apps/openwebui_data/skills/visualize.md")
    }
}

_bootstrap_script_cm = k8s.ConfigMap {
    metadata = {
        name = "openwebui-bootstrap-script"
        namespace = _ns
        annotations = {
            "argocd.argoproj.io/sync-wave" = "-2"
        }
    }
    data = {
        "reconcile.py" = file.read("apps/openwebui_data/reconcile.py")
    }
}

# Sync hook placed in an early wave: runs before the permanently Progressing
# KnativeEventing resource blocks this Application's sync operation. The script
# waits for Open WebUI to become ready and idempotently reconciles workspace
# state through the admin API. Password comes from openwebui-secrets, never
# from Git.
_bootstrap_job = batch.Job {
    metadata = {
        name = "openwebui-bootstrap"
        namespace = _ns
        annotations = {
            "argocd.argoproj.io/hook" = "Sync"
            "argocd.argoproj.io/hook-delete-policy" = "BeforeHookCreation"
            "argocd.argoproj.io/sync-wave" = "-1"
        }
    }
    spec = {
        backoffLimit = 2
        activeDeadlineSeconds = 900
        template = {
            metadata = {labels = {app = "openwebui-bootstrap"}}
            spec = {
                restartPolicy = "Never"
                automountServiceAccountToken = False
                nodeSelector = _config.nodeSelector.worker
                # Prefer the node already running Open WebUI so the image is
                # already cached there. Keep it preferred-only: after Open WebUI
                # is rescheduled, the matching node may not have CPU for this Job.
                affinity = {
                    podAffinity = {
                        preferredDuringSchedulingIgnoredDuringExecution = [{
                            weight = 100
                            podAffinityTerm = {
                                labelSelector = {
                                    matchLabels = {
                                        "app.kubernetes.io/instance" = "openwebui"
                                        "app.kubernetes.io/component" = "open-webui"
                                    }
                                }
                                topologyKey = "kubernetes.io/hostname"
                            }
                        }]
                    }
                }
                containers = [{
                    name = "reconcile"
                    image = "ghcr.io/open-webui/open-webui:" + ow.helm.app_version
                    imagePullPolicy = "IfNotPresent"
                    command = ["python", "/scripts/reconcile.py"]
                    env = [
                        {
                            name = "OPENWEBUI_URL"
                            value = "http://openwebui.${_ns}.svc.k8s.mansion.shitcluster.io"
                        }
                        {
                            name = "OPENWEBUI_ADMIN_EMAIL"
                            value = ow.admin_email
                        }
                        {
                            name = "OPENWEBUI_ADMIN_PASSWORD"
                            valueFrom = {
                                secretKeyRef = {
                                    name = "openwebui-secrets"
                                    key = "WEBUI_ADMIN_PASSWORD"
                                }
                            }
                        }
                        {name = "PYTHONUNBUFFERED", value = "1"}
                        {name = "PYTHONDONTWRITEBYTECODE", value = "1"}
                        {name = "HOME", value = "/tmp"}
                    ]
                    volumeMounts = [
                        {name = "script", mountPath = "/scripts", readOnly = True}
                        {name = "config", mountPath = "/config", readOnly = True}
                        {name = "tmp", mountPath = "/tmp"}
                    ]
                    resources = {
                        requests = {cpu = "50m", memory = "128Mi"}
                        limits = {cpu = "500m", memory = "512Mi"}
                    }
                    securityContext = {
                        allowPrivilegeEscalation = False
                        capabilities = {drop = ["ALL"]}
                        privileged = False
                    }
                }]
                volumes = [
                    {
                        name = "script"
                        configMap = {name = _bootstrap_script_cm.metadata.name}
                    }
                    {
                        name = "config"
                        configMap = {name = _bootstrap_data_cm.metadata.name}
                    }
                    {
                        name = "tmp"
                        emptyDir = {}
                    }
                ]
            }
        }
    }
}

manifests = [
    _bootstrap_data_cm
    _bootstrap_script_cm
    _bootstrap_job
]
