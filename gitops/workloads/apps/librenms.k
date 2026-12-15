import k8s.api.core.v1 as k8s
import argoproj.v1alpha1 as argoproj
import yaml
import config as cfg

_config = cfg.config
ln = _config.librenms

manifests = [
    # Namespace
    k8s.Namespace {
        metadata.name = ln.namespace
    }
    # ArgoCD Application — LibreNMS Helm chart
    argoproj.Application {
        metadata = {
            name = ln.helm.release_name
            namespace = _config.argocd.namespace
        }
        spec = {
            destination = {
                namespace = ln.namespace
                name = "in-cluster"
            }
            project = "default"
            source = {
                chart = ln.helm.chart_name
                repoURL = ln.helm.repo
                targetRevision = ln.helm.chart_version
                helm = {
                    values = yaml.encode({
                        librenms = {
                            appkey = ln.secrets.app_key
                            existingSecret = False
                            timezone = "UTC"
                            configuration = """
$config['distributed_poller'] = true;
$config['distributed_poller_group'] = '0';

$config['service_poller_workers'] = 4;
$config['service_discovery_workers'] = 4;
$config['service_services_workers'] = 2;
$config['service_poller_frequency'] = 300;
$config['service_services_frequency'] = 300;
$config['service_discovery_frequency'] = 21600;
$config['service_billing_frequency'] = 300;

$config['snmp']['timeout'] = 2;
$config['snmp']['retries'] = 2;
$config['snmp']['max_repeaters'] = 10;
$config['snmp']['max_oid'] = 10;
$config['snmp']['exec_timeout'] = 300;
$config['snmp']['transports'] = ['udp'];

$config['fping_options']['timeout'] = 300;
$config['fping_options']['count'] = 2;
$config['fping_options']['interval'] = 300;

$config['autodiscovery']['xdp'] = true;
$config['network_map_items'] = ['xdp'];
$config['nets'] = ['172.24.0.0/24', '172.25.0.0/24'];
$config['discovery_by_ip'] = true;
"""
                            frontend = {
                                enabled = True
                                replicas = 1
                                # fping needs CAP_NET_RAW; the chart exposes only the privileged flag
                                privileged = True
                                appUrl = "https://" + ln.ingress_host
                                appTrustedProxies = ["10.233.64.0/18"]
                                resources = ln.resources.frontend
                                nodeSelector = _config.nodeSelector.worker
                            }
                            poller = {
                                replicas = 1
                                # fping needs CAP_NET_RAW; the chart exposes only the privileged flag
                                privileged = True
                                resources = ln.resources.poller
                                nodeSelector = _config.nodeSelector.worker
                            }
                            rrdcached = {
                                enabled = True
                                persistence = {
                                    enabled = True
                                    rrdcached = {
                                        size = ln.storage.rrdcached
                                        storageClassName = _config.storageClass
                                    }
                                    journal = {
                                        size = ln.storage.journal
                                        storageClassName = _config.storageClass
                                    }
                                }
                                resources = ln.resources.rrdcached
                                nodeSelector = _config.nodeSelector.worker
                            }
                            snmp_scanner = {
                                enabled = False
                                cron = "0 3 * * *"
                                concurrencyPolicy = "Forbid"
                                resources = ln.resources.snmp_scanner
                                nodeSelector = _config.nodeSelector.worker
                            }
                        }
                        mysql = {
                            architecture = "standalone"
                            auth = {
                                username = "librenms"
                                database = "librenms"
                                rootPassword = ln.secrets.mysql_root_password
                                password = ln.secrets.mysql_password
                            }
                            config = {
                                myCnf = """
[mysqld]
character-set-server=utf8mb4
collation-server=utf8mb4_unicode_ci
skip-log-bin
innodb_flush_log_at_trx_commit=0
innodb_buffer_pool_size=256M
max_connections=100
"""
                            }
                            standalone = {
                                persistence = {
                                    enabled = True
                                    size = ln.storage.mysql
                                    storageClass = _config.storageClass
                                }
                                resources = ln.resources.mysql
                            }
                            nodeSelector = _config.nodeSelector.worker
                        }
                        redis = {
                            architecture = "standalone"
                            auth = {
                                enabled = False
                            }
                            standalone = {
                                persistence = {
                                    enabled = True
                                    size = ln.storage.redis
                                    storageClass = _config.storageClass
                                }
                                resources = ln.resources.redis
                            }
                            nodeSelector = _config.nodeSelector.worker
                        }
                        ingress = {
                            enabled = True
                            className = "nginx"
                            hosts = [{
                                host = ln.ingress_host
                                paths = [{
                                    path = "/"
                                    pathType = "Prefix"
                                }]
                            }]
                            tls = [{
                                hosts = [ln.ingress_host]
                                secretName = "mansion-net-tls"
                            }]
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
