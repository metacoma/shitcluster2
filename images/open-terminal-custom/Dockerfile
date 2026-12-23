# syntax=docker/dockerfile:1
# Custom Open Terminal image with the Pi coding agent and the KCL CLI baked in.
#
# Base image is pinned to the upstream Open Terminal release used by the cluster.
# KCL is copied from the same image the ArgoCD KCL plugin/CI uses
# (ghcr.io/metacoma/kcl-vals), keeping the KCL version in sync.
FROM ghcr.io/metacoma/kcl-vals:latest AS kcl-tools

FROM ghcr.io/open-webui/open-terminal:0.19.4

USER root

# KCL 0.11.2 in the kcl-vals image; /usr/local/bin is already on PATH.
COPY --from=kcl-tools /usr/local/bin/kcl /usr/local/bin/kcl

# Install the pinned Pi coding agent globally in /usr/local, matching the
# upstream Open Terminal agents target. Node.js 22.24.0 is already in the base.
RUN npm install --global --prefix /usr/local --include=optional \
      @earendil-works/pi-coding-agent@1.10.0 \
    && npm cache clean --force

USER user

# Verify the tools are executable by the non-root runtime user.
RUN pi --version \
    && kcl version \
    && command -v pi \
    && command -v kcl
