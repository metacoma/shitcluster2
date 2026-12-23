import k8s.api.core.v1 as k8s
import config as cfg
import ..argoproj.v1alpha1 as argoproj
import yaml


_config = cfg.config
observability = _config.observability

observability_app = lambda helm : any, values : any, sync : any -> argoproj.Application {
  argoproj.Application {
    metadata = {
        name = helm.release_name
        namespace = _config.argocd.namespace
    }
    spec = {
        destination = {
            namespace = observability.namespace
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
    metadata.name = observability.namespace
  }
  observability_app(
    observability.vlogs.helm, values = {
      server = {
        retentionPeriod = "14d"
        retentionMaxDiskUsagePercent = "80"
        nodeSelector = _config.nodeSelector.worker
        persistentVolume = {
          enabled = True
          size = "20Gi"
          accessModes = [ "ReadWriteOnce" ]
          storageClassName = _config.storageClass
        }
      }
    }
    sync = {}
  )

  observability_app(
    observability.tempo.helm, values = {
      nodeSelector = _config.nodeSelector.worker
      tempo = {
        structuredConfig = {
          stream_over_http_enabled = True
        }
      }
      persistence = {
        enalbed = True
        size = "10Gi"
        storageClass = _config.storageClass
        mountPath = "/var/tempo"
      }
    }
    sync = {}
  )

  observability_app(
    observability.otlp.helm, values = {
      nodeSelector = _config.nodeSelector.worker
      mode = "deployment"
      image = {
        repository = "otel/opentelemetry-collector-contrib"
        digest = ""
      }
      config = {
        receivers = {
          otlp.protocols = {
              grpc.endpoint = "0.0.0.0:4317"
              http = {
                endpoint = "0.0.0.0:4318"
                cors.allowed_origins = [ "http://*", "https://*" ]
              }
          }
        }
        exporters = {
          #debug.verbosity = "detailed"
          "otlp/tempo" = {
            endpoint = "${observability.tempo.helm.release_name}:4317"
            tls.insecure = True
          }
          "otlphttp/victoriametrics" = {
            endpoint = "http://${_config.monitoring.vm_single.helm.release_name}-victoria-metrics-single-server.${_config.monitoring.namespace}.svc:8428/opentelemetry"
            tls.insecure = True
          }
          # OTLP HTTP exporter appends /v1/logs to endpoint, so use
          # logs_endpoint with the full VictoriaLogs ingestion path instead.
          "otlphttp/vlogs" = {
            logs_endpoint = "http://${observability.vlogs.helm.release_name}-victoria-logs-single-server.${observability.namespace}.svc:9428/insert/opentelemetry/v1/logs"
            tls.insecure = True
            headers = {
              "VL-Stream-Fields" = "k8s.namespace.name,k8s.container.name,service.name"
            }
          }

        }

        service = {
          #telemetry.logs.level = "debug"
          pipelines = {
            logs = {
              receivers = ["otlp"]
              processors = ["memory_limiter", "batch"]
              exporters = ["otlphttp/vlogs"]
            }
            traces = {
              receivers = ["otlp"]
              processors = ["memory_limiter", "batch"]
              exporters = ["otlp/tempo"]
            }
            metrics = {
              receivers = ["otlp"]
              processors = ["memory_limiter", "batch"]
              exporters = ["otlphttp/victoriametrics"]
            }
          }
        }
      }
      #ports.metrics.enabled = True
      #serviceMonitor.enabled = True
      #podMonitor.enabled = True
    }
    sync = {}
  )

  {
    apiVersion = "networking.k8s.io/v1"
    kind = "Ingress"
    metadata = {
      name = "otlp-ingress"
      namespace = observability.namespace
      annotations = {
        "kubernetes.io/ingress.class" = "nginx"
      }
    }
    spec = {
      tls = [
        {
          hosts = [observability.otlp.ingress_host]
          secretName = "mansion-net-tls"
        }
      ]
      rules = [
        {
          host = observability.otlp.ingress_host
          http = {
            paths = [
              {
                path = "/"
                pathType = "Prefix"
                backend = {
                  service = {
                    name = "${observability.otlp.helm.release_name}-opentelemetry-collector"
                    port = {
                      number = 4318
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
]
