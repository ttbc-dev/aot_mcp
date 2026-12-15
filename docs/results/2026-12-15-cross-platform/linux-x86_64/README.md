# linux-x86_64 evidence

Linux x86-64 leg of the M0-F cross-platform validation, harvested from
CI run `49473463510` (job `152299277471`,
`blacksmith-2vcpu-ubuntu-2404`) of `.github/workflows/native.yml` —
artifact `cross-platform-blacksmith-2vcpu-ubuntu-2404`, head `e938247`.
`manifest.json` binds every check result to the tarball/binary SHA256
(build-once-verify-many); `measure.json` reports `rss_unit: kilobytes`
(ru_maxrss base differs from macOS; never conflated). See the results
doc: [../../2026-12-15-cross-platform.md](../../2026-12-15-cross-platform.md).
