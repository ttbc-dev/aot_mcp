# Third-party provenance

Bootstrap copies no third-party code, tests, fixtures, binaries, or
license text. Upstream sources inspected for research live outside this
repository; their exact revisions are recorded in
[docs/pins/toolchain.json](docs/pins/toolchain.json) and summarized in
[docs/reference-implementation.md](docs/reference-implementation.md).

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
| `matz/spinel` | tag `2026.11.29` → `355f03cb` | MIT |
