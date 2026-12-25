# syntax=docker/dockerfile:1
# Custom Open Terminal image with Pi, KCL, ripgrep, kubectl, jq, yq, gh, sshpass,
# SOPS/age, Ansible (Vault import), GNU make/git, SNMP/LLDP clients, and Mermaid CLI.
#
# Base image is pinned to the upstream Open Terminal release used by the cluster.
# KCL is copied from the same image the ArgoCD KCL plugin/CI uses
# (ghcr.io/metacoma/kcl-vals), keeping the KCL version in sync.
FROM ghcr.io/metacoma/kcl-vals:latest AS kcl-tools

FROM ghcr.io/open-webui/open-terminal:0.19.4

# Keep kubectl matched to the cluster API server and verify its checksum.
ARG KUBECTL_VERSION=v1.35.4
ARG KUBECTL_SHA256=b529430df69a688fd61b64ad2299edb5fd71cb58be2a4779dba624c7d3510efd
ARG YQ_VERSION=v4.55.1
ARG YQ_SHA256=6e92be74575f4a03255b0aff9f7fcba37071a26c955387d4f62ca21ed4e190e9
ARG SOPS_VERSION=v3.13.3
ARG SOPS_SHA256=e5bec3346a873ae91d871550f3e698c1aad962aff462a080e40f25fde17fef6b
ARG ANSIBLE_VERSION=11.13.0
ARG ANSIBLE_COLLECTIONS_VERSION=6.2.1
ARG HVAC_VERSION=2.4.0
ARG OPENVIKING_PI_VERSION=v0.6.0

USER root

# ripgrep for Pi's grep/search workflows; sshpass for non-interactive SSH auth;
# jq/gh/chromium are already in the base image (Open Terminal 0.19.4 ships
# Debian 13 with gh and Chromium), but list them explicitly so the image
# requirements stay self-documenting.
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
         ripgrep jq gh chromium sshpass age make git \
         snmp lldpd \
         python3 python3-venv python3-pip \
    && rm -rf /var/lib/apt/lists/*

# KCL 0.11.2 in the kcl-vals image; /usr/local/bin is already on PATH.
COPY --from=kcl-tools /usr/local/bin/kcl /usr/local/bin/kcl

RUN curl -fsSL "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/amd64/kubectl" \
      -o /usr/local/bin/kubectl \
    && echo "${KUBECTL_SHA256}  /usr/local/bin/kubectl" | sha256sum -c - \
    && chmod 0755 /usr/local/bin/kubectl

RUN curl -fsSL "https://github.com/mikefarah/yq/releases/download/${YQ_VERSION}/yq_linux_amd64" \
      -o /usr/local/bin/yq \
    && echo "${YQ_SHA256}  /usr/local/bin/yq" | sha256sum -c - \
    && chmod 0755 /usr/local/bin/yq

# SOPS for decrypting repo secrets (Makefile's sops_to_vault) and updating them.
RUN curl -fsSL "https://github.com/getsops/sops/releases/download/${SOPS_VERSION}/sops-${SOPS_VERSION}.linux.amd64" \
      -o /usr/local/bin/sops \
    && echo "${SOPS_SHA256}  /usr/local/bin/sops" | sha256sum -c - \
    && chmod 0755 /usr/local/bin/sops

# Ansible + hvac + community.hashi_vault for make sops_to_vault.
# The venv lives under /opt so the PVC mounted at /home/user cannot hide it.
ENV ANSIBLE_COLLECTIONS_PATH=/opt/ansible-collections
RUN python3 -m venv /opt/sops-to-vault/venv \
    && /opt/sops-to-vault/venv/bin/pip install --no-cache-dir --disable-pip-version-check \
         "ansible==${ANSIBLE_VERSION}" \
         "cryptography==46.0.7" \
         "jmespath==1.1.0" \
         "netaddr==1.3.0" \
         "PyYAML==6.0.5" \
         "hvac==${HVAC_VERSION}" \
         "distlib" \
    && printf 'collections:\n  - name: community.hashi_vault\n    version: "%s"\n' \
         "${ANSIBLE_COLLECTIONS_VERSION}" > /tmp/ansible-requirements.yml \
    && ANSIBLE_COLLECTIONS_PATH=/opt/ansible-collections \
       /opt/sops-to-vault/venv/bin/ansible-galaxy collection install \
         -p /opt/ansible-collections -r /tmp/ansible-requirements.yml \
    && rm -f /tmp/ansible-requirements.yml

# Debian ships lldpcli setuid _lldpd with mode 0750 (group adm), so the non-root
# runtime user cannot execute it by default. Allow execution by all (keeping the
# setuid bit) and expose both names in /usr/local/bin.
RUN chmod 4755 /usr/sbin/lldpcli \
    && ln -s /usr/sbin/lldpcli /usr/local/bin/lldpcli \
    && ln -s /usr/sbin/lldpctl /usr/local/bin/lldpctl

# Static in-cluster kubeconfig. The mounted ServiceAccount token is referenced
# via tokenFile, which client-go/kubectl reloads as kubelet rotates the token.
# No initContainer or generated helper script is required.
RUN mkdir -p /etc/kubernetes
COPY kubeconfig /etc/kubernetes/kubeconfig

ENV KUBECONFIG=/etc/kubernetes/kubeconfig
ENV PATH="/opt/sops-to-vault/venv/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

# Also expose Ansible entrypoints in /usr/local/bin so login shells that reset
# PATH still find them (the workflow smoke test and runtime shells may use -l).
RUN ln -s /opt/sops-to-vault/venv/bin/ansible-playbook /usr/local/bin/ansible-playbook \
    && ln -s /opt/sops-to-vault/venv/bin/ansible-galaxy /usr/local/bin/ansible-galaxy

# Use the Chromium already installed in the base image for Mermaid rendering.
ENV PUPPETEER_SKIP_DOWNLOAD=true \
    PUPPETEER_EXECUTABLE_PATH=/usr/bin/chromium

# Install the pinned Pi coding agent and Mermaid CLI globally in /usr/local.
# Node.js 22.24.0 is already in the base image (Mermaid CLI peer installs Puppeteer).
RUN npm install --global --prefix /usr/local --include=optional \
      @earendil-works/pi-coding-agent@1.10.0 \
      @mermaid-js/mermaid-cli@12.2.0 \
    && npm cache clean --force

# OpenViking Pi memory extension, baked into the image at /opt/openviking-pi-extension.
# The init container copies it into the Pi PVC (~/.pi/agent/extensions/openviking);
# Pi auto-discovers that directory without a packages entry, avoiding double loading.
RUN git clone --depth 1 --branch "${OPENVIKING_PI_VERSION}" \
      https://github.com/volcengine/OpenViking.git /opt/openviking-src \
    && cd /opt/openviking-src \
    && node examples/memory-plugin-shared/sync.mjs \
    && mkdir -p /opt/openviking-pi-extension \
    && cp -R examples/pi-coding-agent-extension/. /opt/openviking-pi-extension/ \
    && npm ci --prefix /opt/openviking-pi-extension --omit=dev --ignore-scripts \
    && rm -rf /opt/openviking-src \
    && chmod -R a+rX /opt/openviking-pi-extension

USER user

# Verify the tools are executable by the non-root runtime user.
RUN pi --version \
    && kcl version \
    && rg --version \
    && kubectl version --client \
    && jq --version \
    && yq --version \
    && gh --version \
    && sshpass -V \
    && mmdc --version \
    && sops --version \
    && make --version \
    && ansible-playbook --version \
    && ansible-galaxy collection list community.hashi_vault | grep -q community.hashi_vault \
    && /opt/sops-to-vault/venv/bin/python -c 'import hvac, yaml' \
    && snmpget --version >/dev/null \
    && snmpwalk --version >/dev/null \
    && kubectl config view --minify >/dev/null \
    && command -v pi \
    && command -v kcl \
    && command -v rg \
    && command -v kubectl \
    && command -v jq \
    && command -v yq \
    && command -v gh \
    && command -v sshpass \
    && command -v mmdc \
    && command -v sops \
    && command -v age \
    && command -v ansible-playbook \
    && command -v snmpget \
    && command -v snmpwalk \
    && command -v snmpbulkwalk \
    && command -v lldpctl \
    && command -v lldpcli \
    && test -f /opt/openviking-pi-extension/index.ts \
    && test -d /opt/openviking-pi-extension/shared \
    && test -d /opt/openviking-pi-extension/node_modules/@modelcontextprotocol/client
