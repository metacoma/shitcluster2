# syntax=docker/dockerfile:1
# Custom Open Terminal image with Pi, KCL, ripgrep, kubectl, jq, yq, gh, sshpass and Mermaid CLI.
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

USER root

# ripgrep for Pi's grep/search workflows; sshpass for non-interactive SSH auth;
# jq/gh/chromium are already in the base image (Open Terminal 0.19.4 ships
# Debian 13 with gh and Chromium), but list them explicitly so the image
# requirements stay self-documenting.
RUN apt-get update \
    && apt-get install -y --no-install-recommends ripgrep jq gh chromium sshpass \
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

# Use the Chromium already installed in the base image for Mermaid rendering.
ENV PUPPETEER_SKIP_DOWNLOAD=true \
    PUPPETEER_EXECUTABLE_PATH=/usr/bin/chromium

# Install the pinned Pi coding agent and Mermaid CLI globally in /usr/local.
# Node.js 22.24.0 is already in the base image (Mermaid CLI peer installs Puppeteer).
RUN npm install --global --prefix /usr/local --include=optional \
      @earendil-works/pi-coding-agent@1.10.0 \
      @mermaid-js/mermaid-cli@12.2.0 \
    && npm cache clean --force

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
    && command -v pi \
    && command -v kcl \
    && command -v rg \
    && command -v kubectl \
    && command -v jq \
    && command -v yq \
    && command -v gh \
    && command -v sshpass \
    && command -v mmdc
