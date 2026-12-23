# syntax=docker/dockerfile:1
# Custom Open Terminal image with the Pi coding agent, KCL, ripgrep and kubectl baked in.
#
# Base image is pinned to the upstream Open Terminal release used by the cluster.
# KCL is copied from the same image the ArgoCD KCL plugin/CI uses
# (ghcr.io/metacoma/kcl-vals), keeping the KCL version in sync.
FROM ghcr.io/metacoma/kcl-vals:latest AS kcl-tools

FROM ghcr.io/open-webui/open-terminal:0.19.4

# Keep kubectl matched to the cluster API server and verify its checksum.
ARG KUBECTL_VERSION=v1.35.4
ARG KUBECTL_SHA256=b529430df69a688fd61b64ad2299edb5fd71cb58be2a4779dba624c7d3510efd

USER root

# ripgrep is used by Pi's grep/search workflows.
RUN apt-get update \
    && apt-get install -y --no-install-recommends ripgrep \
    && rm -rf /var/lib/apt/lists/*

# KCL 0.11.2 in the kcl-vals image; /usr/local/bin is already on PATH.
COPY --from=kcl-tools /usr/local/bin/kcl /usr/local/bin/kcl

RUN curl -fsSL "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/amd64/kubectl" \
      -o /usr/local/bin/kubectl \
    && echo "${KUBECTL_SHA256}  /usr/local/bin/kubectl" | sha256sum -c - \
    && chmod 0755 /usr/local/bin/kubectl

# Install the pinned Pi coding agent globally in /usr/local, matching the
# upstream Open Terminal agents target. Node.js 22.24.0 is already in the base.
RUN npm install --global --prefix /usr/local --include=optional \
      @earendil-works/pi-coding-agent@1.10.0 \
    && npm cache clean --force

USER user

# Verify the tools are executable by the non-root runtime user.
RUN pi --version \
    && kcl version \
    && rg --version \
    && kubectl version --client \
    && command -v pi \
    && command -v kcl \
    && command -v rg \
    && command -v kubectl
