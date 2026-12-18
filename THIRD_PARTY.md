# Third-party provenance

Upstream sources inspected for research live outside this repository;
their exact revisions are recorded in
[docs/pins/toolchain.json](docs/pins/toolchain.json) and summarized in
[docs/reference-implementation.md](docs/reference-implementation.md).
Material copied into this repository is recorded under "Copied material"
below.

Before any third-party material is copied in, record for each item:

- upstream URL and full commit SHA
- source paths and local paths
- original copyright holders and applicable license(s), with evidence
- NOTICE obligations and redistribution conditions
- every modification made

Include the actual required license/notice files in the repository.
Keep original-code licensing (see [docs/licensing.md](docs/licensing.md))
distinct from third-party licensing.

## Currently known candidate sources (research only — nothing copied)

| Source | Revision recorded in pins | License observed |
| --- | --- | --- |
| `modelcontextprotocol/ruby-sdk` | `87cb94cc` (2026-12-12) | MIT→Apache-2.0 transition; gemspec Apache-2.0; non-spec docs CC-BY-4.0 |
| `modelcontextprotocol/modelcontextprotocol` (spec + schema) | `f440e1ea` (2026-12-10) | same transition; specifications under their own terms — verify per file before reuse |
| `modelcontextprotocol/conformance` | `96a6f947` (2026-11-10) | verify per file before reuse |
| `matz/spinel` | `master-22e95820` → `22e95820` (untagged; previously tag `2026.11.29` → `355f03cb`) | MIT |

## Copied material

TTBC-internal spike assets (private work, no license file — internal
reuse permitted per [docs/licensing.md](docs/licensing.md); sanitize
private references before this repository goes public):

| Item | Source | Local path | Modifications |
| --- | --- | --- | --- |
| R01 `Set#select` dispatch repro set (4 files) | `shimpeiws/spike-spinel-devflow-r01-verify` @ `8b8de6e65ed7201f5aa80ace2499b0e86dd0bcf8`, `docs/results/2026-11-30-r01-set-select-investigation/repro/` | `experiments/toolchain/set_select_*.rb` | Provenance header comment added; program text verbatim |
| I02 stored-block + ensure repro (1 file) | `shimpeiws/spike-spinel-devflow` @ `0b14801fc33f953a1f5064186b4bf8d5e94d7939`, `probes/spinel_semantics/triage/stored_block_ensure.rb` | `experiments/toolchain/stored_block_ensure.rb` | Provenance header comment added; program text verbatim |
| Dist-name script | `shimpeiws/spike-spinel-devflow` @ `0b14801fc33f953a1f5064186b4bf8d5e94d7939`, `tools/dist_name.sh` | `tools/dist_name.sh` | Re-derived: artifact name `mcp-slice-server`, version read from the slice's `SERVER_VERSION` constant (the source read `spin.toml`) |
| Packaging script | same spike checkout, `tools/package.sh` | `tools/package.sh` | Re-derived: compiles `experiments/vertical-slice/mcp_slice_server.rb`, bundles `examples/session.jsonl`, README text rewritten; default toolchain is the pinned `$HOME/.local/spinel-<ref>` resolved by `tools/spinel_pin.sh` |
| Package inspector | same spike checkout, `tools/inspect_package.sh` | `tools/inspect_package.sh` | Whitelist entries re-derived for `bin/mcp-slice-server` + `examples/session.jsonl`; structure verbatim |
| Clean-runtime smoke | same spike checkout, `tools/clean_runtime_smoke.sh` | `tools/clean_runtime_smoke.sh` | `env -i` precondition and stripped-PATH pattern kept; assertions re-derived — MCP session wire replies instead of the spike's CLI fingerprint |
| Measurement harness | same spike checkout, `tools/measure.py` | `tools/measure.py` | wait4/RSS/sha256/atomic-report machinery kept; workloads re-derived for the stdio server (stdin-file driven), repo-relative path recording added |
