import k8s.api.core.v1 as k8s
import argoproj.v1alpha1 as argoproj
import kubevirt.v1.k8s_cni_cncf_io_v1_network_attachment_definition as network_attach
import yaml
import json
import config as cfg

_config = cfg.config
sh = _config.shumoku

manifests = [
    # Namespace
    k8s.Namespace {
        metadata.name = sh.namespace
    }

    # Management interface for SNMP access to 172.24.0.0/16.
    # No default route: default traffic stays on Calico.
    network_attach.NetworkAttachmentDefinition {
        metadata = {
            name = sh.mgmt.nad
            namespace = sh.namespace
        }
        spec.config = json.encode({
            cniVersion = "0.3.1"
            name = sh.mgmt.nad
            type = "bridge"
            bridge = "br-management"
            hairpinMode = True
            ipam = {
                type = "static"
                addresses = [{
                    address = sh.mgmt.ip
                    gateway = sh.mgmt.gateway
                }]
            }
        })
    }

    # Password is used only for the first bootstrap; later stored as Argon2id hash.
    k8s.Secret {
        metadata = {
            name = "shumoku-admin"
            namespace = sh.namespace
        }
        type = "Opaque"
        stringData = {
            "admin-password" = sh.secrets.admin_password
        }
    }

    # Helm chart via ArgoCD
    argoproj.Application {
        metadata = {
            name = sh.helm.release_name
            namespace = _config.argocd.namespace
        }
        spec = {
            destination = {
                namespace = sh.namespace
                name = "in-cluster"
            }
            project = "default"
            source = {
                chart = sh.helm.chart_name
                repoURL = sh.helm.repo
                targetRevision = sh.helm.chart_version
                helm = {
                    values = yaml.encode({
                        replicaCount = 1
                        image = {
                            repository = "ghcr.io/konoe-akitoshi/shumoku"
                            tag = sh.helm.app_version
                            pullPolicy = "IfNotPresent"
                        }
                        serviceAccount = {
                            create = True
                        }
                        service = {
                            type = "ClusterIP"
                            port = 8080
                        }
                        ingress = {
                            enabled = True
                            className = "nginx"
                            annotations = {
                                "nginx.ingress.kubernetes.io/proxy-read-timeout" = "300"
                                "nginx.ingress.kubernetes.io/proxy-send-timeout" = "300"
                                "nginx.ingress.kubernetes.io/proxy-connect-timeout" = "10"
                            }
                            hosts = [{
                                host = sh.ingress_host
                                paths = [{
                                    path = "/"
                                    pathType = "Prefix"
                                }]
                            }]
                            tls = [{
                                hosts = [sh.ingress_host]
                                secretName = "mansion-net-tls"
                            }]
                        }
                        auth = {
                            existingSecret = "shumoku-admin"
                            passwordKey = "admin-password"
                            secureCookies = True
                            trustProxy = True
                        }
                        persistence = {
                            enabled = True
                            accessMode = "ReadWriteOnce"
                            size = sh.storage.size
                            storageClass = _config.storageClass
                        }
                        resources = sh.resources
                        podAnnotations = {
                            "k8s.v1.cni.cncf.io/networks" = json.encode([{
                                name = sh.mgmt.nad
                                namespace = sh.namespace
                                interface = "eth1"
                            }])
                        }
                        config = {
                            server = {
                                port = 8080
                                host = "0.0.0.0"
                                dataDir = "/data"
                                pollInterval = 30000
                                backgroundPollInterval = 60000
                                concurrencyLimit = 3
                            }
                        }
                        env = [{
                            name = "SHUMOKU_DISCOVERY_SCHEDULER"
                            value = "on"
                        }]
                        nodeSelector = _config.nodeSelector.worker
                        demoMode = False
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
