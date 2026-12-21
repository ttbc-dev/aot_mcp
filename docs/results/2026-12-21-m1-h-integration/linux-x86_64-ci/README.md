# linux-x86_64-ci evidence

Linux x86-64 leg of the M1-H integration work, harvested from
`workflow_dispatch` run `50699045218` (job `156443433874`,
`blacksmith-2vcpu-ubuntu-2404`) of `.github/workflows/native.yml` —
artifact `cross-platform-blacksmith-2vcpu-2404`, head `0da986e`.
Carried here: the required product-test leg (`native-test.log` plus the
new `boundary_test.rb` compile/run logs under `native-test/`), and the
M0 regression legs (`dist-verify.log`, `toolchain-repros.log`) that the
same job executed. Compiled binaries and unrelated artifacts are not
part of this citation. See the results doc:
[../../2026-12-21-m1-h-integration.md](../../2026-12-21-m1-h-integration.md).
