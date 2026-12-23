# open-terminal-custom

Custom image based on `ghcr.io/open-webui/open-terminal:0.19.4` with:

- Pi coding agent `@earendil-works/pi-coding-agent@1.10.0` installed globally under `/usr/local`
- KCL CLI `0.11.2` copied from `ghcr.io/metacoma/kcl-vals:latest` (the same image used by the ArgoCD KCL plugin)
- `ripgrep` installed from Debian packages
- `kubectl` `v1.35.4` (matching the cluster API server), downloaded and checksum-verified

Built by `.github/workflows/open-terminal-custom.yml` and pushed to:

```text
ghcr.io/metacoma/open-terminal-custom
```

Tags:

- `0.19.4`
- `0.19.4-pi1.10.0-kcl0.11.2`
- `sha-<commit>`

The workflow smoke-tests the built image (`pi --version`, `kcl version`, `rg --version`, `kubectl version --client`) before pushing.
