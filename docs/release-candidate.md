# Byte-bound release candidate and promotion runbook

Status (issue #126): **mandatory from the next release (`v0.2.0`) and any
intervening patch release.** The historical `v0.1.0`/`v0.1.1` tags,
releases, assets, evidence and publication records are immutable and keep
their original procedure. The older same-run `release.yml`
build/verify/promote/publish path and same-run `rubygems.yml`
build/stage/publish path are **disabled**; promotion now always consumes a
previously staged, byte-bound candidate artifact. The legacy
`tools/release_publish.rb --execute` and `tools/gem_release.rb publish`
CLI paths fail closed.

Workflows:

- `.github/workflows/release-candidate.yml` — strict read-only candidate
  generation (default `dry-run`; never creates a tag, release, asset or
  registry publication).
- `.github/workflows/release.yml` — separate authorized GitHub promotion
  (annotated tag + **draft** Release only; never final publication).
- `.github/workflows/rubygems.yml` — separate authorized RubyGems
  promotion (exact staged gem bytes, OIDC Trusted Publishing only, after
  the matching GitHub release is published; never overwrite/yank).

Control tooling: `tools/release_candidate.rb`, `tools/release_approval.rb`
(shared canonical digest/package verifier), plus the retained
`tools/release_build.rb`, `tools/release_promote.rb`,
`tools/release_publish.rb` validation helpers and
`tools/gem_package.rb`/`tools/gem_release.rb` staging helpers.

## Security and authority boundaries

- Only `workflow_dispatch`; no `push`, `pull_request`, `schedule` or tag
  trigger can publish. Candidate generation is read-only: every job has
  `contents: read`, no repository secrets, no persisted checkout
  credentials and standard GitHub-hosted runners.
- `release-candidate.yml` `preflight` and `stage-package` check out the
  trusted workflow/control tree at `github.sha` (`toolbox`) separately
  from the reviewed source at `source_commit` (`source`). Build/verify
  jobs run read-only source checks/tests and never write tags, releases,
  assets or registries.
- The only GitHub write job is `release.yml` `publish-draft`:
  `contents: write` + `actions: read`, protected `release` environment
  (required reviewer `shimpeiws`, no admin bypass, wait timer 0,
  `main`-only branch policy, no environment secrets). It checks out
  trusted control code at `github.sha`, never executes release control
  code from `source_commit`, and uses only the ephemeral job token for
  the explicit promotion call.
- The only RubyGems write job is `rubygems.yml` `publish-gem`:
  `id-token: write` + `actions: read` + `contents: read`, the same
  protected `release` environment, canonical repository identity
  `ttbc-dev/aot_mcp`, `rubygems/configure-rubygems-credentials` OIDC and
  no long-lived API key/repository secret. Ephemeral credentials are
  removed in an `if: always()` step. If Trusted Publisher binding needs a
  workflow identity/owner/repository change, STOP for maintainer approval
  of the Trusted Publisher migration instead of weakening or bypassing
  the binding.
- All actions are pinned to full commit SHAs; checkouts set
  `persist-credentials: false`; Ruby setup disables bundler cache; no
  dependency cache action or live repository secret is used.
- SRC/comparison: `release-candidate.yml` verification preserves the
  required CRuby 3.4.13/4.0.10/4.1.0 matrix (`tools/check.rb`), the
  separate 4.1.0 `--enable-frozen-string-literal` oracle, pinned Spinel
  `22e95820` native product/wire/clean-runtime/SDK/interop/distribution
  gates, M3 readiness join on both targets, gem build/install/wire checks
  on all pinned CRuby patches, packaging negative controls and license/
  notice/provenance checks. Compiler build host remains CRuby 4.0.10.
  The package does not claim optional surfaces were run; only recorded
  PASS evidence is publication eligible, and NOT RUN surfaces remain
  NOT RUN.

## Read-only candidate generation

Strict dispatch on trusted `main` (exact version, `v<version>` tag,
reviewed full 40-hex source commit equal to the dispatched `main` commit;
no existing tag/release conflict):

```sh
gh workflow run release-candidate.yml --ref main \
  -f version=0.2.0 -f tag=v0.2.0 \
  -f source_commit=<40-hex-reviewed-main-commit> \
  -f mode=dry-run
gh run watch "$(gh run list --workflow release-candidate.yml --limit 1 \
  --json databaseId --jq '.[0].databaseId')"
```

Optional hosted branch rehearsal (dry-run only; never publication
eligible; resulting package is explicitly `publication_eligible: false`
and rejected by every promotion workflow):

```sh
gh workflow run release-candidate.yml --ref issue-126-agent \
  -f version=0.2.0 -f tag=v0.2.0 \
  -f source_commit="$(git rev-parse HEAD)" \
  -f mode=dry-run -f candidate_override=true
```

The candidate run stages one final artifact
`release-candidate-<run_id>-<run_attempt>` containing:

- `github/` — exact verified native archives, approved license/notice
  files, `RELEASE_NOTES.md`, `release-manifest.json`, `SHA256SUMS` and
  verification evidence (evidence is staged for review and never uploaded
  as a release asset);
- `rubygems/` — exact verified `aot_mcp-<version>.gem`, gem manifest and
  pinned-CRuby install reports (verification-only material never embedded
  in the gem);
- `verification/` — required CRuby matrix / frozen-oracle / gem packaging
  control records tied to the exact source commit;
- `verification-record.json` — overall verification/provenance/retention
  summary;
- `approval-package.json` — deterministic, versioned canonical approval
  metadata (`aot_mcp-release-approval-package/1`) with
  `approval_digest` = SHA256 over recursively key-sorted compact JSON
  without `approval_digest`.

The package binds repository, version, tag, exact source commit/tree,
toolchain pins/evidence, release notes digest, both channel input
artifact IDs/names/run+attempt/retention, archive/gem/manifest/checksum
filename+size+SHA256, required verification results and publication
eligibility. Candidate artifacts (and their channel input artifacts) use
14-day retention; intermediate build/verify inputs use 7 days. The
approval package expires 168 hours (7 days) after `recorded_at` and
rejects stale/future-dated inputs. A rerun after changed bytes/source or
after expiry requires a new candidate run and new approval; job artifacts
from a different run/attempt or expired/missing artifacts are refused.

## Review and maintainer approval

Download and inspect the exact staged package (the package and digest are
human-readable/downloadable):

```sh
git fetch origin main
RUN_ID=<candidate-run-id>
RUN_ATTEMPT=<attempt; 1 unless rerun>
ARTIFACT="release-candidate-$RUN_ID-$RUN_ATTEMPT"
gh run download "$RUN_ID" --repo ttbc-dev/aot_mcp -n "$ARTIFACT" -D /tmp/aot-candidate
jq . /tmp/aot-candidate/approval-package.json
ruby tools/release_candidate.rb verify-staging \
  --staging /tmp/aot-candidate --repo . --repository ttbc-dev/aot_mcp \
  --version 0.2.0 --tag v0.2.0 --source-commit <40-hex-commit> \
  --candidate-run-id "$RUN_ID" --candidate-artifact-name "$ARTIFACT" \
  --approval-digest "$(jq -r .approval_digest /tmp/aot-candidate/approval-package.json)" \
  --channel github-release --require-publication-eligible
```

Record the maintainer approval in the release tracking issue naming the
exact candidate run/attempt/artifact name, `approval_digest`, source
commit/tree, both channel artifact digests and intended actions. Then
derive exact authorization strings:

```sh
DIGEST=$(jq -r .approval_digest /tmp/aot-candidate/approval-package.json)
GITHUB_AUTH="authorize-release-draft v0.2.0 <40-hex-commit> $DIGEST"
RUBYGEMS_AUTH="authorize-rubygems v0.2.0 <40-hex-commit> $DIGEST"
```

A retry that changes approved bytes, source, version, tag or notes
requires a new candidate run, new package and new approval. Approval of a
dry-run/rehearsal (`publication_eligible: false`) package is never valid
for promotion.

## 1. Authorized GitHub promotion (annotated tag + draft only)

```sh
gh workflow run release.yml --ref main \
  -f version=0.2.0 -f tag=v0.2.0 -f source_commit=<40-hex-commit> \
  -f mode=release-draft \
  -f candidate_run_id="$RUN_ID" \
  -f candidate_artifact_name="$ARTIFACT" \
  -f approval_digest="$DIGEST" \
  -f authorization="$GITHUB_AUTH"
```

`preflight` validates the previous run/artifact metadata, exact
source/toolchain and conflicts; `staging-check` downloads the exact
previous artifact by run/artifact name and verifies the canonical
package, digest, source tree/release notes/channel files and publication
eligibility. `publish-draft` re-downloads and re-verifies the exact
artifact, then runs
in the protected `release` environment, re-verifies the environment gate
and package before any write, creates (or safely reuses) an annotated tag
at the exact approved commit, creates a **draft** GitHub Release with
exactly the approved release assets, then downloads the draft assets and
verifies tag target, draft state, notes, asset metadata/digests and
downloaded bytes. It never publishes the draft, never rebuilds or
substitutes assets, never moves/retags a tag, and fails closed on a
lightweight/wrong-target tag, published release, mismatched draft or
unexpected asset.

Safe retry with the same candidate artifact/authorization reuses an
existing matching annotated tag and draft, uploading only missing
approved assets; any mismatch/conflict fails closed with no write.

## 2. Separate maintainer draft disposition and final publication

After the draft promotion run succeeds, separately review the draft
assets and verify bytes (still a draft; no public release yet):

```sh
gh api "repos/ttbc-dev/aot_mcp/releases?per_page=100" \
  --jq '.[] | select(.tag_name=="v0.2.0") | {id,tag_name,draft,name}'
# download draft assets via the release assets API to /tmp/aot-draft-assets
ruby tools/release_candidate.rb verify-release \
  --staging /tmp/aot-candidate --repo . \
  --repository ttbc-dev/aot_mcp \
  --version 0.2.0 --tag v0.2.0 --source-commit <40-hex-commit> \
  --candidate-run-id "$RUN_ID" --candidate-artifact-name "$ARTIFACT" \
  --approval-digest "$DIGEST" \
  --expect draft --download-dir /tmp/aot-draft-assets
```

Finalizing the draft is intentionally **not automated** and requires
separate explicit maintainer approval/action (`gh release edit v0.2.0
--draft=false --latest` after Gate 2 approval of exact staged artifacts).
No tag/asset mutation is allowed after approval.

## 3. Authorized RubyGems promotion (after GitHub final publication)

RubyGems publication is a separate explicit channel/action. It requires
the matching GitHub release to be already published (not draft) with
exact approved assets, exact `RUBYGEMS_AUTH`, protected `release`
environment approval and OIDC Trusted Publishing. Candidate generation
and GitHub draft creation never push to RubyGems.

```sh
gh workflow run rubygems.yml --ref main \
  -f version=0.2.0 -f tag=v0.2.0 -f source_commit=<40-hex-commit> \
  -f mode=rubygems-publish \
  -f candidate_run_id="$RUN_ID" \
  -f candidate_artifact_name="$ARTIFACT" \
  -f approval_digest="$DIGEST" \
  -f authorization="$RUBYGEMS_AUTH"
# Optional first-publish pending trusted publisher owner id:
# -f rubygems_owner_id=<account-id>
```

`publish-gem` re-verifies package/gem bytes and channel authorization,
checks the published GitHub tag/release/assets, checks the RubyGems
versions API for an existing version:
- if the exact version exists with the **same** sha256, it stops
  successfully without republishing (`already-published-exact`);
- if it exists with a **different** sha256, it fails closed (no
  overwrite/yank/republish);
- otherwise it pushes only the exact staged `.gem` file via the
  short-lived OIDC credential, verifies staged bytes unchanged and removes
  ephemeral credentials.

## Cross-channel sequencing, partial success and recovery

GitHub and RubyGems publication are not atomic. Required sequence:
candidate staging/approval → GitHub annotated tag + draft → separate
maintainer draft verification/final publication → RubyGems explicit
publication. Never publish RubyGems before final GitHub release
disposition; never yank/retag/overwrite/auto-republish to recover.

- **GitHub draft failure** (`publish-draft` exit nonzero): inspect the
  failed run; no final publication occurred. Re-run the same promotion
  with the same candidate run/artifact/digest/authorization. If an
  annotated tag or draft was partially created matching the approved
  package, safe retry reuses it; if state is mismatched/corrupt, stop,
  inspect with the maintainer, remove only an incomplete draft after
  explicit maintainer review, and use a new candidate + approval if
  source/notes/bytes changed.
- **GitHub final publication success, RubyGems failure**: GitHub bytes
  are already public and immutable. Verify published GitHub assets/digests
  and the exact staged gem digest; retry RubyGems promotion only with the
  same exact approved package/authorization after diagnosing the failure.
  Never rebuild/repackage or publish a conflicting gem; if the RubyGems
  channel cannot be recovered with the approved exact bytes, record the
  partial success and escalate to a new release version/decision rather
  than mutating published artifacts.
- **RubyGems success, GitHub already published**: no recovery write is
  needed; verify RubyGems anonymous fetch/checksum and record both
  channels. If GitHub was public with different bytes, stop and mark
  BLOCKED — do not overwrite either channel.
- **Artifact expiry/missing/rerun**: artifact retention is 14 days and
  package validity 168 hours. Promotion refuses missing/expired/stale
  artifacts; rerun candidate generation and obtain a fresh approval
  package/digest. Partial job reruns must produce the exact per-run
  attempt artifact names; never merge files from different attempts/runs.
- **Trusted Publisher mismatch/migration**: if canonical
  `ttbc-dev/aot_mcp` / `.github/workflows/rubygems.yml` / `release`
  identity must change, stop and obtain explicit maintainer approval for
  the Trusted Publisher migration before any push; never fall back to a
  long-lived key/secret.

## Post-publication verification and closure

After both channels are published, run anonymous/read-only checks and
record PASS/FAIL/NOT RUN separately with concrete evidence (never mark
unrun checks PASS):

```sh
gh release download v0.2.0 --repo ttbc-dev/aot_mcp --dir /tmp/aot-published
ruby tools/release_candidate.rb verify-release \
  --staging /tmp/aot-candidate --repo . \
  --repository ttbc-dev/aot_mcp \
  --version 0.2.0 --tag v0.2.0 --source-commit <40-hex-commit> \
  --candidate-run-id "$RUN_ID" --candidate-artifact-name "$ARTIFACT" \
  --approval-digest "$DIGEST" \
  --expect published --download-dir /tmp/aot-published

# Verify native archive checksums/manifest/quickstart smoke for both
# targets from the downloaded public bytes; record local execution or
# NOT RUN honestly (for example no Linux host).
# Verify RubyGems anonymous download/checksum/install/Bundler on pinned CRuby:
gem fetch aot_mcp -v 0.2.0
gem install --local aot_mcp-0.2.0.gem --install-dir /tmp/aot-gem-install --no-document
# run isolated require + minimal MCP stdio smoke, compare fetched gem sha256
```

Closure requires: published GitHub release/tag target and anonymous asset
digests match the approval package; RubyGems anonymous fetch/checksum/
install/Bundler/metadata match the approved gem bytes; docs/license/
release-note links resolve publicly; public required CI is green on the
released source; result and evidenced commands are recorded under
`docs/results/` and roadmap/README updated. Historical release evidence
is never rewritten. Local environment checks that cannot run are recorded
as `NOT RUN` (with reason), separate from CI PASS.

## Legacy path removal

For releases from `v0.2.0` forward (including intervening patch releases),
the mandatory path is the one above. The old same-run workflow inputs
(`release.yml` without previous-run candidate identity/approval digest;
`rubygems.yml` build/stage/publish in one dispatch) are no longer
authorized; the workflows fail preflight without the candidate run,
artifact name, approval digest and exact authorization. Direct
`tools/release_publish.rb --execute` and `tools/gem_release.rb publish`
fail closed. The candidate package/digest is the only accepted
authorization binding for both channels.
