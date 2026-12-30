# ADR 0008: Rename the project and Ruby API to aot_mcp / AotMCP

- Status: **accepted** (issue #124, 2026-12-30)
- Scope: project/repository destination, RubyGem/gemspec name, require/entry
  point, public Ruby namespace/version constant, release tooling and
  generated identifiers
- Supersedes only the **name/require/namespace** portions of
  [ADR 0006](0006-v0x-public-consumer-api-freeze.md); the frozen API
  contract otherwise remains in force under the new names
- Related: [v0.1.1 release notes](../release-notes/v0.1.1.md),
  [rename verification/migration summary](../results/2026-12-30-aot-mcp-rename.md)

## Context

The provisional project name `ruby-mcp` and require/namespace
`ruby_mcp` / `RubyMCP` collide with the existing unrelated published
[`ruby_mcp` gem](https://rubygems.org/gems/ruby_mcp) and its
[`lib/ruby_mcp.rb`](https://github.com/codergeek121/ruby_mcp/blob/main/lib/ruby_mcp.rb)
entry point. A hyphenated gem-name workaround would not resolve the Ruby
load-path/namespace collision.

The maintainer decided to rename the project comprehensively to
**`aot_mcp`** before the first RubyGems release. The name describes the
project's AOT-first design without binding it to a particular compiler.
The rename is a deliberate breaking 0.x API/name change; no v0.1.1
publication or RubyGems name claim is authorized by this decision alone.

## Decision

| Surface | New canonical identity |
| --- | --- |
| Project / GitHub repository destination | `ttbc-dev/aot_mcp` |
| RubyGems package / gemspec | `aot_mcp` / `aot_mcp.gemspec` |
| Require / entry point | `require "aot_mcp"` / `lib/aot_mcp.rb` |
| Public namespace / version | `AotMCP` / `AotMCP::VERSION` |
| Positioning | An AOT-first MCP library for Ruby |

- Source layout `lib/ruby_mcp.rb` + `lib/ruby_mcp/**` becomes
  `lib/aot_mcp.rb` + `lib/aot_mcp/**`; every internal require follows.
- Gem metadata (`name`, homepage/source/docs/changelog/bug-tracker/security
  URIs), metadata `allowed_push_host` (`https://rubygems.org`), package
  filename (`aot_mcp-<version>.gem`), manifests and staging/install/audit
  gate identifiers carrying the old brand move to `aot_mcp`.
- **No backward compatibility alias or shim is shipped.** There is no
  `RubyMCP` constant and no `ruby_mcp.rb` compatibility require file.
  Shipping one would recreate the collision.
- The unrelated `ruby_mcp` gem is not imported, bundled or made a runtime
  dependency. `aot_mcp` must load and operate independently and coexist
  with an unrelated `ruby_mcp` load path without colliding; tests cover
  both source and installed-gem cases.
- MCP wire identifiers, `protocolVersion` `2025-11-25`, JSON-RPC method
  names/error codes, tool schema semantics and bounded validation behavior
  are **not** renamed. Example server identity strings change
  (`aot_mcp-example`, `aot_mcp-quickstart`).
- Generic native artifact names (`mcp-example-server-<version>-<os>-<arch>.tar.gz`,
  `bin/mcp-example-server`, `mcp-slice-server`) do not carry the old
  project brand and stay unchanged. Internal schema/identifier strings
  that do carry the old brand (`ruby-mcp-*/1` -> `aot_mcp-*/1`) are
  deliberately renamed; historical recorded evidence keeps its original
  schemas.
- Historical v0.1.0 release notes, publication record, prior
  `docs/results/**` evidence, historical ADRs and immutable
  commit/tag/asset identifiers keep their original `ruby-mcp` / `RubyMCP`
  identifiers. They are not rewritten to appear renamed
  retrospectively. Live active docs describe the v0.1.0 historical name
  where needed and use `aot_mcp` going forward.

### Migration

| Pre-rename (v0.1.0 source API; `ruby-mcp` gem never published) | Current `aot_mcp` |
| --- | --- |
| `require_relative "../lib/ruby_mcp"` / `require "ruby_mcp"` | `require_relative "../lib/aot_mcp"` / `require "aot_mcp"` |
| `RubyMCP::Server`, `RubyMCP::...`, `RubyMCP::VERSION` | `AotMCP::Server`, `AotMCP::...`, `AotMCP::VERSION` |
| `ruby-mcp.gemspec` / `gem "ruby-mcp"` (unpublished) | `aot_mcp.gemspec` / `gem "aot_mcp"` |
| `https://github.com/ttbc-dev/ruby-mcp` | `https://github.com/ttbc-dev/aot_mcp` |

Documented API methods, signatures, ownership guarantees and protocol
behavior are otherwise unchanged. Consumers update pinned source
dependencies and example server names. See
[README.md](../../README.md), [docs/installation.md](../installation.md)
and [docs/api-reference.md](../api-reference.md) for updated examples.

## Availability evidence (read-only, before any claim)

Recorded on 2026-12-30 in
[docs/results/2026-12-30-aot-mcp-rename/availability.txt](../results/2026-12-30-aot-mcp-rename/availability.txt):

- RubyGems API `GET /api/v1/gems/{aot_mcp,aot-mcp,aotmcp,AotMCP}.json`:
  all HTTP 404 (`This rubygem could not be found.`); search API queries
  for `aot_mcp`, `aot mcp` and `aotmcp` all return `[]`.
- Unrelated `ruby_mcp` gem is HTTP 200 (version 0.1.0, different author)
  and its `lib/ruby_mcp.rb` defines `module RubyMCP`; this is the
  collision being avoided.
- GitHub `ttbc-dev/aot_mcp` returns HTTP 404 and is absent from the
  `ttbc-dev` repository list.
- No placeholder gem, name claim, credential, repository replacement or
  publication was created. If any check became unavailable/conflicting,
  the rename would fail closed and be reported, not papered over.

## Repository rename execution plan (operator-owned, after authorization)

The code rename PR is prepared and reviewed independently from live
GitHub/RubyGems settings. It does not rename the live repository, change
GitHub settings/webhooks/environments, or configure Trusted Publishing.
The operator executes the following only after explicit maintainer
authorization for the exact live rename:

1. **Preconditions**: this rename code is reviewed/merged on `main`
   (against integrated latest main after #104/PR #107); maintainer
   approves the exact live rename window and operator-owned changes;
   release/publication workflows are not running; maintainer records the
   rename authorization in #124.
2. **Inventory and coordinate repository-bound settings** (before the
   live rename): GitHub Actions permissions/rulesets/environments; the
   protected `release` environment (required reviewer, no admin bypass,
   `main`-only branch policy, no environment secrets); branch protection
   (main is currently unprotected/404 — preserve or record the explicit
   maintainer decision); the active `pull_request` webhook and its
   receiver's same-repo/Hermes/coding-worker shadow-review allowlist and
   fail-closed policy; org profile README; automation/webhook receivers;
   downstream consumer pins and canonical URLs; RubyGems Trusted
   Publisher identity. Internal endpoints/credentials stay in the
   operator's secret store and are never copied into public evidence.
3. **Pause/adjust name-bound integrations**: temporarily pause or update
   webhook receivers/automation that hard-code the old repository path;
   confirm the receiver accepts the new repository and preserves
   same-repo fail-closed behavior. Do not assume redirects work for
   webhook payload URLs, Actions OIDC claims or clone URLs.
4. **Rename in place**: maintainer/operator renames the existing
   `ttbc-dev/ruby-mcp` repository to `ttbc-dev/aot_mcp` (GitHub in-place
   rename; same repository id; no replacement repository, no
   delete/recreate, no history rewrite). Issues, PRs, milestones and the
   `v0.1.0` tag/release/assets remain attached and immutable.
5. **Verify new canonical surfaces and redirects**:
   - `gh api repos/ttbc-dev/aot_mcp` shows the renamed public repository
     (same id/visibility/default branch `main`, Issues enabled);
   - canonical URLs `https://github.com/ttbc-dev/aot_mcp` and
     `.../blob/main/...` resolve; old `https://github.com/ttbc-dev/ruby-mcp`
     URLs redirect where GitHub provides redirects (do not assume every
     client/OIDC/webhook follows them);
   - `git clone https://github.com/ttbc-dev/aot_mcp.git` and `git fetch`
     on existing clones work (old remote redirects or consumers update
     remotes);
   - Issues/PRs/milestones and existing links remain reachable;
   - historical `v0.1.0` tag commit `1c701a8...`, release assets and
     digests match the immutable publication record; no retag/re-upload;
   - protected `release` environment still passes
     `tools/release_environment_gate.rb --repository ttbc-dev/aot_mcp
     --environment release --branch main --reviewer shimpeiws`;
   - Actions rules/permissions, branch protection/rulesets and
     environment branch policies are verified under the new name;
   - webhook deliveries/health and same-repo fail-closed policy are
     verified for the renamed repository; no delivery is approved while
     the receiver still rejects the new canonical repo;
   - org profile link update is coordinated with the owner (owner
     approval required).
6. **RubyGems Trusted Publisher setup**: configure the trusted publisher
   (or pending trusted publisher for the first upload with the account
   ID) for the **new canonical owner `ttbc-dev`, repository `aot_mcp`,
   workflow `.github/workflows/rubygems.yml`, environment `release`**
   before the first publish. Existing old-repository bindings do not
   follow a rename. This plan does not create credentials, claim the
   name or publish; the `publish-gem` workflow fails closed unless
   `GITHUB_REPOSITORY` is `ttbc-dev/aot_mcp`.
7. **Downstream coordination**: Dan migration issue
   [ttbc-dev/dan#98](https://github.com/ttbc-dev/dan/issues/98) tracks
   require/namespace, pinned-source dependency, canonical URL and
   optional MCP stdio integration re-verification; previously released
   Dan assets are untouched and native MCP support is not claimed without
   separate evidence. Other external references remain recorded as
   unresolved until updated by their owners.

If verification fails (e.g., webhook same-repo recognition, protected
environment, required redirects or Trusted Publisher binding), stop and
report BLOCKED; do not publish or claim availability until remediated.

## Consequences and non-goals

- No new MCP features, protocol changes, Spinel pin changes, runtime
  matrix changes, tag/release creation, RubyGems claim/publication,
  external announcement or history rewrite are part of this decision.
- Final v0.1.1 candidate artifact generation/publication approval remains
  issue #104; the rename must be verified before v0.1.1 Candidate Freeze.
- Historical identifiers remain where they describe the real v0.1.0
  edition, old evidence or immutable references.
