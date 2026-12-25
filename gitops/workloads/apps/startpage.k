import argoproj.v1alpha1 as argoproj
import yaml
import file
import config as cfg

_config = cfg.config
startpage = _config.startpage

chart_values = {
    replicaCount = 1
    fullnameOverride = startpage.helm.release_name
    image = {
        repository = startpage.image.repository
        tag = startpage.image.tag
        pullPolicy = "IfNotPresent"
    }
    serviceAccount = {create = True}
    service = {
        type = "ClusterIP"
        port = 8080
    }
    ingress = {
        enabled = True
        className = "nginx"
        hosts = [{
            host = startpage.ingress_host
            paths = [{path = "/", pathType = "Prefix"}]
        }]
        tls = [{
            secretName = "mansion-net-tls"
            hosts = [startpage.ingress_host]
        }]
    }
    resources = startpage.resources
    nodeSelector = _config.nodeSelector.worker
    probs = {
        path = "/"
        initialDelaySeconds = 20
        periodSeconds = 30
        timeoutSeconds = 10
        failureThreshold = 5
    }
    env = {
        NODE_ENV = "production"
        PORT = 8080
        BASE_URL = "https://" + startpage.ingress_host
    }
    static = {
        enabled = True
        configMapContent = {
            conf = file.read("apps/startpage_data/conf.yml")
        }
    }
}

manifests = [
    argoproj.Application {
        metadata = {
            name = startpage.helm.release_name
            namespace = _config.argocd.namespace
        }
        spec = {
            project = "default"
            source = {
                chart = startpage.helm.chart_name
                repoURL = startpage.helm.repo
                targetRevision = startpage.helm.chart_version
                helm = {
                    values = yaml.encode(chart_values)
                }
            }
            destination = {
                server = "https://kubernetes.default.svc"
                namespace = startpage.namespace
            }
            syncPolicy = {
                automated = {
                    prune = True
                    selfHeal = True
                }
            }
        }
    }
]
