# open-terminal-custom

Custom image based on `ghcr.io/open-webui/open-terminal:0.19.4` with:

- Pi coding agent `@earendil-works/pi-coding-agent@1.10.0` installed globally under `/usr/local`
- KCL CLI `0.11.2` copied from `ghcr.io/metacoma/kcl-vals:latest` (the same image used by the ArgoCD KCL plugin)
- `ripgrep` installed from Debian packages
- `kubectl` `v1.35.4` (matching the cluster API server), downloaded and checksum-verified
- `jq` and GitHub CLI `gh` (already available in the Open Terminal base image)
- `sshpass` installed from Debian packages
- `yq` `v4.55.1`, downloaded and checksum-verified
- Mermaid CLI `mmdc` `12.2.0` (with the base image's Chromium for rendering)

Built by `.github/workflows/open-terminal-custom.yml` and pushed to:

```text
ghcr.io/metacoma/open-terminal-custom
```

Tags:

- `0.19.4`
- `0.19.4-pi1.10.0-kcl0.11.2`
- `sha-<commit>`

The workflow smoke-tests the built image (`pi`, `kcl`, `rg`, `kubectl`, `jq`, `yq`, `gh`, `sshpass`, `mmdc`) and renders a small Mermaid SVG before pushing.
