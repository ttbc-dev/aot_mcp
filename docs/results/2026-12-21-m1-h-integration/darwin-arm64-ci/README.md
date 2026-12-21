# darwin-arm64-ci evidence

macOS arm64 leg of the M1-H integration work, harvested from
`workflow_dispatch` run `50713747481` (job `156489953787`,
`blacksmith-6vcpu-macos-15`) of `.github/workflows/native.yml` —
artifact `cross-platform-blacksmith-6vcpu-macos-15`, head `afa2dd6`.
Carried here: the required product-test leg (`native-test.log` plus the
new `boundary_test.rb` compile/run logs under `native-test/`), and the
M0 regression legs (`dist-verify.log`, `toolchain-repros.log`) that the
same job executed. Compiled binaries and unrelated artifacts are not
part of this citation. See the results doc:
[../../2026-12-21-m1-h-integration.md](../../2026-12-21-m1-h-integration.md).
