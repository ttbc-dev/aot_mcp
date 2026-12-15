# linux-x86_64 evidence (pending CI)

This directory holds the Linux x86-64 leg of the M0-F cross-platform
validation. The leg runs on CI via `.github/workflows/native.yml`
(`blacksmith-2vcpu-ubuntu-2404`), which uploads a `cross-platform-*`
artifact per matrix job; the harvested files are committed here after
each run. See the results doc:
[../../2026-12-15-cross-platform.md](../../2026-12-15-cross-platform.md).
