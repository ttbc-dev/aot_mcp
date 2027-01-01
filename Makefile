.PHONY: check native-probes native-smoke native-test spinel-compat spinel-compat-cruby stdio-probes slice-probes transport-test server-test wire-test sdk-smoke sdk-cancel-smoke dist dist-inspect dist-smoke dist-verify dist-clean-runtime dist-measure m3-readiness slice-dist slice-dist-inspect slice-dist-smoke slice-dist-measure slice-dist-verify toolchain-repros gem gem-verify gem-install-test clean

RUBY ?= ruby
# The default compiler is the pin resolved from docs/pins/toolchain.json —
# the ambient PATH `spinel` is a different commit (b3719ce6) and is never
# used implicitly. An explicit `SPINEL=` override still wins (absolute
# path, relative path, or a PATH-searchable bare name — every consumer
# resolves all three the same way).
SPINEL ?= $(shell ./tools/spinel_pin.sh)
PYTHON ?= python3

# CRuby verification: syntax, smoke test, probe goldens, pins, doc links.
check:
	$(RUBY) tools/check.rb

# RubyGem packaging (issue #104): builds aot_mcp-<version>.gem from a
# clean checkout using the explicit allowlist, verifies the actual built
# gem (metadata, dependencies, file inventory, license/notice texts and
# public surface) and emits the bound candidate manifest. Run after
# committing the exact candidate; the gem is a pure-Ruby artifact and is
# independent of the native pinned-Spinel archive path.
AOT_MCP_VERSION := $(shell sed -n 's/^[[:space:]]*VERSION = "\([^"]*\)".*/\1/p' lib/aot_mcp/version.rb | head -1)
GEM_OUT ?= build/gems
GEM_FILE := $(GEM_OUT)/aot_mcp-$(AOT_MCP_VERSION).gem
GEM_MANIFEST := $(GEM_OUT)/aot_mcp-$(AOT_MCP_VERSION).manifest.json

# Local/non-release builds may run on post-tag commits that still carry the
# same version; the release staging/publish gate still requires the exact tag.
gem:
	$(RUBY) tools/gem_package.rb build --repo . --out "$(GEM_OUT)" \
		--version "$(AOT_MCP_VERSION)" --tag "v$(AOT_MCP_VERSION)" \
		--allow-existing-tag-mismatch

gem-verify: gem
	$(RUBY) tools/gem_package.rb verify "$(GEM_FILE)" --repo . \
		--version "$(AOT_MCP_VERSION)" --manifest "$(GEM_MANIFEST)"

SDK_LIB ?=
gem-install-test: gem
	$(RUBY) tools/gem_install_test.rb --gem "$(GEM_FILE)" --repo . \
		--version "$(AOT_MCP_VERSION)" \
		$(if $(SDK_LIB),--sdk-lib "$(SDK_LIB)",--allow-incomplete) \
		--out "$(GEM_OUT)/install-report.json"

# Native probes: compile each probe independently and diff its output
# against the golden file. Absent toolchain reports NOT RUN — absence is
# recorded, never faked. Compile/run logs stay under .tmp/native/ so a
# failure is evidence, not a silent pass.
native-probes:
	@status=0; \
	if ! [ -x "$(SPINEL)" ] && ! command -v "$(SPINEL)" >/dev/null 2>&1; then \
		echo "native probes: NOT RUN - $(SPINEL) absent"; \
	else \
		mkdir -p .tmp/native; \
		for src in probes/*_probe.rb probes/json.rb probes/registration.rb probes/exceptions.rb probes/streams.rb; do \
			[ -f "$$src" ] || continue; \
			name=$$(basename $$src .rb); \
			log=.tmp/native/$$name.compile.log; \
			if $(SPINEL) $$src -o .tmp/native/$$name > $$log 2>&1; then \
				if [ -f "probes/$$name.in" ]; then in="probes/$$name.in"; else in=/dev/null; fi; \
				if .tmp/native/$$name < $$in > .tmp/native/$$name.run.log 2>&1; then \
					if cmp -s .tmp/native/$$name.run.log probes/$$name.out; then \
						echo "$$name: PASS"; \
					else \
						echo "$$name: FAIL (output differs; .tmp/native/$$name.run.log)"; status=1; \
					fi; \
				else \
					rc=$$?; echo "$$name: FAIL (ran natively, exit $$rc; log .tmp/native/$$name.run.log)"; status=1; \
				fi; \
			else \
				echo "$$name: COMPILE-FAIL (log $$log)"; status=1; \
			fi; \
		done; \
		exit $$status; \
	fi

# Native smoke: compile and run the smoke test under the pinned Spinel.
native-smoke:
	@if ! [ -x "$(SPINEL)" ] && ! command -v "$(SPINEL)" >/dev/null 2>&1; then \
		echo "native smoke: NOT RUN - $(SPINEL) absent"; \
	else \
		mkdir -p build/bin .tmp/native; \
		$(SPINEL) test/smoke_test.rb -I lib -o build/bin/smoke_test \
			> .tmp/native/smoke.compile.log 2>&1 && \
		build/bin/smoke_test | grep -q "smoke: PASS" && \
		echo "native smoke: PASS"; \
	fi

# Native product tests (issue #24): tools/native_test.rb compiles and
# runs every test/**/*_test.rb entry point — the same set the CRuby
# runner executes — under the resolved pinned Spinel, with per-entry
# status, bounded compile/run waits, and fresh outputs. Absent
# toolchain reports NOT RUN locally; REQUIRE=1 (CI/manual required
# mode) makes absence exit nonzero. An explicit SPINEL= override is
# forwarded; the default resolves through tools/spinel_pin.sh.
native-test:
	$(RUBY) tools/native_test.rb \
		$(if $(filter file,$(origin SPINEL)),,--spinel "$(SPINEL)") \
		$(if $(filter 1 yes true,$(REQUIRE)),--require)

# Compatibility experiments (M0-A, issue #1 — not product verification):
# each experiments/spinel-compat/compat_*.rb exercises one recorded
# Spinel/CRuby divergence. Per-probe PASS / FAIL / COMPILE-FAIL results
# are the experiment output — an observed incompatibility is a finding,
# not a product defect. Every probe runs even after failures; compile
# and run logs stay under .tmp/spinel-compat/. The target exits nonzero
# only when the harness itself cannot evaluate a probe (missing golden,
# compile reported success but no binary) — ERROR marks an
# infrastructure fault, distinct from a recorded experiment result.
spinel-compat:
	@infra=0; pass=0; fail=0; cfail=0; \
	if ! [ -x "$(SPINEL)" ] && ! command -v "$(SPINEL)" >/dev/null 2>&1; then \
		echo "spinel-compat: NOT RUN - $(SPINEL) absent"; \
	else \
		mkdir -p .tmp/spinel-compat; \
		for src in experiments/spinel-compat/compat_*.rb; do \
			[ -f "$$src" ] || continue; \
			name=$$(basename $$src .rb); \
			golden=experiments/spinel-compat/$$name.out; \
			log=.tmp/spinel-compat/$$name.compile.log; \
			if [ ! -f "$$golden" ]; then \
				echo "$$name: ERROR (missing golden $$golden)"; infra=1; continue; \
			fi; \
			if $(SPINEL) $$src -o .tmp/spinel-compat/$$name > $$log 2>&1; then \
				if [ ! -x .tmp/spinel-compat/$$name ]; then \
					echo "$$name: ERROR (compile succeeded but no binary)"; infra=1; continue; \
				fi; \
				if .tmp/spinel-compat/$$name > .tmp/spinel-compat/$$name.run.log 2>&1; then \
					if cmp -s .tmp/spinel-compat/$$name.run.log $$golden; then \
						echo "$$name: PASS"; pass=$$((pass+1)); \
					else \
						echo "$$name: FAIL (output differs; .tmp/spinel-compat/$$name.run.log)"; fail=$$((fail+1)); \
					fi; \
				else \
					rc=$$?; echo "$$name: FAIL (ran, exit $$rc; log .tmp/spinel-compat/$$name.run.log)"; fail=$$((fail+1)); \
				fi; \
			else \
				echo "$$name: COMPILE-FAIL (log $$log)"; cfail=$$((cfail+1)); \
			fi; \
		done; \
		echo "spinel-compat: $$pass PASS / $$fail FAIL / $$cfail COMPILE-FAIL"; \
		exit $$infra; \
	fi

# CRuby oracle for the compat battery: each compat probe under $(RUBY)
# must reproduce its authored .out golden exactly. A mismatch here IS a
# harness failure — the golden is the expectation the Spinel experiment
# is measured against, so this target exits nonzero on any diff.
spinel-compat-cruby:
	@status=0; pass=0; fail=0; \
	mkdir -p .tmp/spinel-compat; \
	for src in experiments/spinel-compat/compat_*.rb; do \
		[ -f "$$src" ] || continue; \
		name=$$(basename $$src .rb); \
		golden=experiments/spinel-compat/$$name.out; \
		if [ ! -f "$$golden" ]; then \
			echo "$$name: FAIL (missing golden $$golden)"; fail=$$((fail+1)); status=1; continue; \
		fi; \
		if $(RUBY) $$src > .tmp/spinel-compat/$$name.cruby.log 2>&1 && \
			cmp -s .tmp/spinel-compat/$$name.cruby.log $$golden; then \
			echo "$$name: PASS"; pass=$$((pass+1)); \
		else \
			echo "$$name: FAIL (output differs or exit nonzero; .tmp/spinel-compat/$$name.cruby.log)"; fail=$$((fail+1)); status=1; \
		fi; \
	done; \
	echo "spinel-compat-cruby: $$pass PASS / $$fail FAIL"; \
	exit $$status

# stdio-transport matrix (M0-C, issue #4): runs the interactive case
# matrix on both runtimes via run.sh. Scratch transcripts land in
# .tmp/stdio-probes/ — a case FAIL there is a recorded divergence, not a
# gate. Curated evidence for a results doc is produced by passing an
# explicit outdir to experiments/stdio-transport/run.sh.
stdio-probes:
	experiments/stdio-transport/run.sh .tmp/stdio-probes $(if $(filter file,$(origin SPINEL)),,$(SPINEL))

# vertical-slice battery (M0-E, issue #6): same pattern as stdio-probes —
# scratch transcripts in .tmp/slice-probes/; curated evidence for a
# results doc comes from an explicit outdir. MCP_SDK_LIB (a ruby-sdk
# checkout's lib/) additionally runs the real-client smoke.
slice-probes:
	experiments/vertical-slice/run.sh .tmp/slice-probes $(if $(filter file,$(origin SPINEL)),,$(SPINEL))

# Product stdio transport driver (M2-F, issue #45): deadline-asserted
# external pipe matrix against the standalone fixture on CRuby and the
# pinned Spinel. Absent toolchain reports NOT RUN; a case FAIL exits
# nonzero. Logs/transcripts stay under .tmp/transport/. Fresh outputs
# only, same rule as tools/native_test.rb: prior summaries, transcripts,
# the compile log and the fixture binary are removed before any leg runs,
# so a stale PASS artifact can never survive a failed or skipped leg.
transport-test:
	@status=0; \
	mkdir -p .tmp/transport .tmp/native; \
	rm -f .tmp/native/stdio_fixture \
		.tmp/transport/summary-cruby.json .tmp/transport/transcript-cruby.jsonl \
		.tmp/transport/summary-native.json .tmp/transport/transcript-native.jsonl \
		.tmp/transport/native.compile.log; \
	$(RUBY) test/cruby_only/stdio_transport_driver.rb \
		--runtime cruby --server test/transport/fixtures/stdio_fixture.rb \
		--out .tmp/transport || status=1; \
	if ! [ -x "$(SPINEL)" ] && ! command -v "$(SPINEL)" >/dev/null 2>&1; then \
		echo "transport native: NOT RUN - $(SPINEL) absent"; \
	else \
		if $(SPINEL) test/transport/fixtures/stdio_fixture.rb -I lib \
			-o .tmp/native/stdio_fixture > .tmp/transport/native.compile.log 2>&1 \
			&& [ -x .tmp/native/stdio_fixture ]; then \
			$(RUBY) test/cruby_only/stdio_transport_driver.rb \
				--runtime native --bin .tmp/native/stdio_fixture \
				--out .tmp/transport || status=1; \
		else \
			echo "transport native: COMPILE-FAIL (log .tmp/transport/native.compile.log)"; \
			status=1; \
		fi; \
	fi; \
	exit $$status

# Product stdio server entry-point driver (M2-G, issue #46):
# deadline-asserted external pipe cases against examples/stdio_server.rb
# on CRuby and the compiled pinned Spinel binary. Absent toolchain
# reports NOT RUN; logs and transcripts stay under .tmp/server/.
server-test:
	@status=0; \
	mkdir -p .tmp/server .tmp/native; \
	$(RUBY) test/cruby_only/stdio_server_driver.rb \
		--runtime cruby --server examples/stdio_server.rb \
		--out .tmp/server || status=1; \
	if ! [ -x "$(SPINEL)" ] && ! command -v "$(SPINEL)" >/dev/null 2>&1; then \
		echo "server native: NOT RUN - $(SPINEL) absent"; \
	else \
		rm -f .tmp/native/stdio_server; \
		if $(SPINEL) examples/stdio_server.rb -I lib \
			-o .tmp/native/stdio_server > .tmp/server/native.compile.log 2>&1 \
			&& [ -x .tmp/native/stdio_server ]; then \
			$(RUBY) test/cruby_only/stdio_server_driver.rb \
				--runtime native --bin .tmp/native/stdio_server \
				--out .tmp/server || status=1; \
		else \
			echo "server native: COMPILE-FAIL (log .tmp/server/native.compile.log)"; \
			status=1; \
		fi; \
	fi; \
	exit $$status

# M2-H authored wire driver (issue #47): spec-derived expected results and
# deadline assertions (idle ping 1s, silence 1s, ordinary 10s) against the
# library-backed wire fixture on CRuby and the compiled pinned Spinel
# binary, including negative controls via --self-test. Logs/transcripts
# stay under .tmp/wire/.
wire-test:
	@status=0; \
	mkdir -p .tmp/wire .tmp/native; \
	$(RUBY) test/cruby_only/stdio_wire_driver.rb --self-test || status=1; \
	$(RUBY) test/cruby_only/stdio_wire_driver.rb \
		--runtime cruby --server test/server/fixtures/wire_fixture.rb \
		--logging-server test/server/fixtures/logging_fixture.rb \
		--out .tmp/wire || status=1; \
	if ! [ -x "$(SPINEL)" ] && ! command -v "$(SPINEL)" >/dev/null 2>&1; then \
		echo "wire native: NOT RUN - $(SPINEL) absent"; \
	else \
		rm -f .tmp/native/wire_fixture .tmp/native/logging_fixture \
			.tmp/wire/native.compile.log .tmp/wire/logging-native.compile.log; \
		if $(SPINEL) test/server/fixtures/wire_fixture.rb -I lib \
			-o .tmp/native/wire_fixture > .tmp/wire/native.compile.log 2>&1 \
			&& [ -x .tmp/native/wire_fixture ] \
			&& $(SPINEL) test/server/fixtures/logging_fixture.rb -I lib \
			-o .tmp/native/logging_fixture > .tmp/wire/logging-native.compile.log 2>&1 \
			&& [ -x .tmp/native/logging_fixture ]; then \
			$(RUBY) test/cruby_only/stdio_wire_driver.rb \
				--runtime native --bin .tmp/native/wire_fixture \
				--logging-bin .tmp/native/logging_fixture \
				--out .tmp/wire || status=1; \
		else \
			echo "wire native: COMPILE-FAIL (logs .tmp/wire/native.compile.log, .tmp/wire/logging-native.compile.log)"; \
			status=1; \
		fi; \
	fi; \
	exit $$status

# M2-H real SDK client smoke (issue #47): the pinned official ruby-sdk
# client (legacy 2025-11-25 mode, docs/pins/toolchain.json) drives the
# product example server on CRuby and the compiled pinned Spinel binary.
# It also runs the issue #119 logging real-client smoke against the
# logging fixture (capability/setLevel/notification tolerance; the
# client's lack of a logging notification callback is recorded by the
# smoke). The SDK checkout is resolved from MCP_SDK_LIB or the recorded
# default location; an absent checkout reports NOT RUN — never a fake pass.
sdk-smoke:
	@status=0; \
	mkdir -p .tmp/sdk .tmp/native; \
	if [ -n "$(MCP_SDK_LIB)" ]; then sdk_lib=$(MCP_SDK_LIB); \
	elif [ -d "$$HOME/.local/src/ruby-sdk/lib" ]; then sdk_lib=$$HOME/.local/src/ruby-sdk/lib; \
	else sdk_lib=""; fi; \
	if [ -z "$$sdk_lib" ]; then \
		echo "sdk smoke: NOT RUN - pinned ruby-sdk checkout absent (set MCP_SDK_LIB)"; \
	else \
		echo "sdk smoke: using $$sdk_lib"; \
		if $(RUBY) -I "$$sdk_lib" test/cruby_only/sdk_client_smoke.rb \
			--runtime cruby --server examples/stdio_server.rb \
			> .tmp/sdk/sdk-smoke-cruby.json 2>&1; then \
			cat .tmp/sdk/sdk-smoke-cruby.json; \
		else \
			cat .tmp/sdk/sdk-smoke-cruby.json; status=1; \
		fi; \
		if $(RUBY) -I "$$sdk_lib" test/cruby_only/logging_client_smoke.rb \
			--runtime cruby --server test/server/fixtures/logging_fixture.rb \
			> .tmp/sdk/logging-smoke-cruby.json 2>&1; then \
			cat .tmp/sdk/logging-smoke-cruby.json; \
		else \
			cat .tmp/sdk/logging-smoke-cruby.json; status=1; \
		fi; \
		if ! [ -x "$(SPINEL)" ] && ! command -v "$(SPINEL)" >/dev/null 2>&1; then \
			echo "sdk smoke native: NOT RUN - $(SPINEL) absent"; \
			echo "logging smoke native: NOT RUN - $(SPINEL) absent"; \
		else \
			rm -f .tmp/native/stdio_server .tmp/native/logging_fixture; \
			if $(SPINEL) examples/stdio_server.rb -I lib \
				-o .tmp/native/stdio_server > .tmp/sdk/native.compile.log 2>&1 \
				&& [ -x .tmp/native/stdio_server ]; then \
				if $(RUBY) -I "$$sdk_lib" test/cruby_only/sdk_client_smoke.rb \
					--runtime native --bin .tmp/native/stdio_server \
					> .tmp/sdk/sdk-smoke-native.json 2>&1; then \
					cat .tmp/sdk/sdk-smoke-native.json; \
				else \
					cat .tmp/sdk/sdk-smoke-native.json; status=1; \
				fi; \
			else \
				echo "sdk smoke native: COMPILE-FAIL (log .tmp/sdk/native.compile.log)"; \
				status=1; \
			fi; \
			if $(SPINEL) test/server/fixtures/logging_fixture.rb -I lib \
				-o .tmp/native/logging_fixture > .tmp/sdk/logging-native.compile.log 2>&1 \
				&& [ -x .tmp/native/logging_fixture ]; then \
				if $(RUBY) -I "$$sdk_lib" test/cruby_only/logging_client_smoke.rb \
					--runtime native --bin .tmp/native/logging_fixture \
					> .tmp/sdk/logging-smoke-native.json 2>&1; then \
					cat .tmp/sdk/logging-smoke-native.json; \
				else \
					cat .tmp/sdk/logging-smoke-native.json; status=1; \
				fi; \
			else \
				echo "logging smoke native: COMPILE-FAIL (log .tmp/sdk/logging-native.compile.log)"; \
				status=1; \
			fi; \
		fi; \
	fi; \
	exit $$status

# M2-H real SDK client cancellation smoke (issue #118): the pinned
# official ruby-sdk client (legacy 2025-11-25 mode, docs/pins/toolchain.json)
# cancels a bounded cooperative handler through MCP::Cancellation and the
# server fixture records its cancellation observation. Runs on CRuby and
# the compiled pinned Spinel binary; absent checkout/toolchain reports
# NOT RUN (never faked).
sdk-cancel-smoke:
	@status=0; \
	mkdir -p .tmp/sdk .tmp/native; \
	if [ -n "$(MCP_SDK_LIB)" ]; then sdk_lib=$(MCP_SDK_LIB); \
	elif [ -d "$$HOME/.local/src/ruby-sdk/lib" ]; then sdk_lib=$$HOME/.local/src/ruby-sdk/lib; \
	else sdk_lib=""; fi; \
	if [ -z "$$sdk_lib" ]; then \
		echo "sdk cancel smoke: NOT RUN - pinned ruby-sdk checkout absent (set MCP_SDK_LIB)"; \
	else \
		echo "sdk cancel smoke: using $$sdk_lib"; \
		if $(RUBY) -I "$$sdk_lib" test/cruby_only/cancel_client_smoke.rb \
			--runtime cruby --server test/server/fixtures/bounded_cancellation_fixture.rb \
			> .tmp/sdk/sdk-cancel-smoke-cruby.json 2>&1; then \
			cat .tmp/sdk/sdk-cancel-smoke-cruby.json; \
		else \
			cat .tmp/sdk/sdk-cancel-smoke-cruby.json; status=1; \
		fi; \
		if ! [ -x "$(SPINEL)" ] && ! command -v "$(SPINEL)" >/dev/null 2>&1; then \
			echo "sdk cancel smoke native: NOT RUN - $(SPINEL) absent"; \
		else \
			rm -f .tmp/native/bounded_cancellation_fixture; \
			if $(SPINEL) test/server/fixtures/bounded_cancellation_fixture.rb -I lib \
				-o .tmp/native/bounded_cancellation_fixture > .tmp/sdk/cancel-native.compile.log 2>&1 \
				&& [ -x .tmp/native/bounded_cancellation_fixture ]; then \
				if $(RUBY) -I "$$sdk_lib" test/cruby_only/cancel_client_smoke.rb \
					--runtime native --bin .tmp/native/bounded_cancellation_fixture \
					> .tmp/sdk/sdk-cancel-smoke-native.json 2>&1; then \
					cat .tmp/sdk/sdk-cancel-smoke-native.json; \
				else \
					cat .tmp/sdk/sdk-cancel-smoke-native.json; status=1; \
				fi; \
			else \
				echo "sdk cancel smoke native: COMPILE-FAIL (log .tmp/sdk/cancel-native.compile.log)"; \
				status=1; \
			fi; \
		fi; \
	fi; \
	exit $$status

# M3-B product distribution (issue #61), build-once-verify-many per the
# frozen contract (docs/m3-distribution-contract.md): the tarball is a
# real FILE target, so it is rebuilt only when a real product input
# drifts — every lib/ source file (the full transitive set, no hardcoded
# module list), the reference consumer source and its tools, the
# authored session, the packaging machinery, the pins file, or the
# pinned compiler binary itself. Repeated inspect/smoke/verify
# invocations consume the SAME artifact. The stale-artifact guard fires
# when package.sh RUNS: an absent toolchain makes it remove stale
# artifacts and report NOT RUN (never a fake pass), a dirty tree or a
# compiler that exits 0 without output fails the build, and
# tools/dist_require.sh distinguishes that NOT RUN from a real
# missing-artifact FAIL (toolchain present but no tarball). When inputs
# are unchanged the recipe never runs — an up-to-date tarball is
# verified as-is regardless of the current toolchain's presence; that
# recorded divergence is documented in the results doc.
DIST_TARBALL := $(shell ./tools/dist_name.sh)
# The pins file is a real input: a pin `ref` bump must force a rebuild —
# otherwise the old-pin artifact stays newer than every other input and
# verify targets would bless a stale binary.
PRODUCT_INPUTS := Makefile docs/pins/toolchain.json \
	LICENSE-MIT LICENSE-APACHE NOTICE THIRD_PARTY.md README.dist.txt \
	$(shell find lib examples licenses -type f 2>/dev/null) \
	tools/package.sh tools/dist_name.sh tools/spinel_pin.sh tools/dist_layout.sh
# The compiler as an mtime input. package.sh resolves $SPINEL (an env or
# command-line override — both reach the recipe environment) or falls
# back to the pinned install from tools/spinel_pin.sh, so the union of
# both candidates is tracked: `command -v` resolves an explicit path or
# a PATH-searchable bare name; the pin covers the default. Over-tracking
# only causes spurious rebuilds; under-tracking is the stale-artifact
# bug. A bare name unresolvable at parse time is covered by package.sh's
# NOT RUN guard.
PINNED_SPINEL := $(shell ./tools/spinel_pin.sh)
DIST_SPINEL := $(wildcard $(PINNED_SPINEL) $(shell command -v $(SPINEL) 2>/dev/null))

# Compiler identity as a content prerequisite: mtime tracking alone
# misses `SPINEL=<other-compiler> make dist` followed by plain `make
# dist` — the prerequisite set re-resolves to the pin while the
# foreign-built artifact still looks fresh. This stamp rewrites only
# when the resolved compiler path changes, so the tarball rebuilds on
# every identity switch in either direction. Shared by the product and
# slice dist graphs (same resolved compiler either way).
DIST_COMPILER_STAMP := build/dist/.compiler
$(DIST_COMPILER_STAMP): FORCE
	@resolved=$$( \
		if [ -n "$(SPINEL)" ] && [ -x "$(SPINEL)" ]; then printf '%s' "$(SPINEL)"; \
		elif [ -n "$(SPINEL)" ] && command -v "$(SPINEL)" >/dev/null 2>&1; then command -v "$(SPINEL)"; \
		else printf '%s' '$(PINNED_SPINEL)'; fi); \
	mkdir -p $(@D); \
	if ! [ -f $@ ] || [ "$$(cat $@)" != "$$resolved" ]; then printf '%s\n' "$$resolved" > $@; fi
FORCE:

dist: $(DIST_TARBALL)
	@if [ -z "$(DIST_TARBALL)" ]; then \
		echo "dist: FAIL - tools/dist_name.sh could not resolve the tarball name" >&2; exit 1; \
	fi; \
	if [ -f "$(DIST_TARBALL)" ]; then echo "dist: $(DIST_TARBALL) ready"; \
	else echo "dist: NOT RUN - $(DIST_TARBALL) absent"; fi

$(DIST_TARBALL): $(PRODUCT_INPUTS) $(DIST_SPINEL) $(DIST_COMPILER_STAMP)
	./tools/package.sh

dist-inspect: dist
	@./tools/dist_require.sh "$(DIST_TARBALL)" dist-inspect || exit 1; \
	[ -f "$(DIST_TARBALL)" ] || exit 0; \
	./tools/inspect_package.sh "$(DIST_TARBALL)"

dist-smoke: dist
	@./tools/dist_require.sh "$(DIST_TARBALL)" dist-smoke || exit 1; \
	[ -f "$(DIST_TARBALL)" ] || exit 0; \
	RUBY="$(RUBY)" ./tools/product_clean_smoke.sh "$(DIST_TARBALL)"

# The verify-many entry used by CI and for curated local evidence: all
# checks against ONE tarball, each bound to its source tree, tarball and
# extracted binary SHA256 in the verification manifest. A missing
# artifact is an explicit FAIL here — NOT RUN semantics live in the
# per-tool targets above. DIST_MANIFEST=<recorded manifest> binds the
# archive explicitly against an existing candidate manifest (issue #62);
# REQUIRE=1 makes SKIPPED/NOT RUN evidence nonzero. The packaged
# wire-matrix/real-client legs arrive with #63; measurement with #65
# (both plug in via --check NAME=COMMAND without rebuilding).
dist-verify: dist
	RUBY="$(RUBY)" ./tools/dist_verify.sh "$(DIST_TARBALL)" \
		$(if $(DIST_MANIFEST),--manifest "$(DIST_MANIFEST)",) \
		$(if $(filter 1 yes true,$(REQUIRE)),--require,) \
		--out .tmp/dist-verify

# M3-E clean-runtime + dependency/ABI + embedded-provenance gate (issue
# #64): runs the clean-runtime gate as a composable --check hook against
# the SAME candidate artifact dist_verify bound (no rebuild). --require is
# forwarded to the gate so missing client/toolchain evidence fails.
dist-clean-runtime: dist
	RUBY="$(RUBY)" ./tools/dist_verify.sh "$(DIST_TARBALL)" \
		$(if $(DIST_MANIFEST),--manifest "$(DIST_MANIFEST)",) \
		$(if $(filter 1 yes true,$(REQUIRE)),--require,) \
		--check 'clean-runtime=bash "$$DIST_REPO_ROOT/tools/clean_runtime_gate.sh" --from-env --require' \
		--out .tmp/dist-clean-runtime

# M3-D cross-runtime wire parity + independent real clients (issue
# #63): composable --check hook on the SAME candidate artifact dist_verify
# bound (no rebuild). Runs the authored distribution wire matrix on each
# supported CRuby series and the extracted packaged binary, checks each
# leg independently before normalized parity comparison, and drives the
# pinned ruby-sdk + pinned MCP Inspector 2.13.0 CLI. Missing CRuby
# series/client tooling is NOT RUN; REQUIRE=1 fails on missing evidence.
# DIST_WIRE_RUBIES="3.4.13=/path;4.0.10=/path;4.1.0=/path" overrides discovery;
# MCP_SDK_LIB / MCP_INSPECTOR_PREFIX override harness locations.
DIST_WIRE_HOOK := 'wire-parity=$$RUBY "$$DIST_REPO_ROOT/tools/wire_parity_gate.rb" --from-env$(if $(filter 1 yes true,$(REQUIRE)), --require,)'
dist-wire-parity: dist
	RUBY="$(RUBY)" ./tools/dist_verify.sh "$(DIST_TARBALL)" \
		$(if $(DIST_MANIFEST),--manifest "$(DIST_MANIFEST)",) \
		$(if $(filter 1 yes true,$(REQUIRE)),--require,) \
		--check $(DIST_WIRE_HOOK) \
		--out .tmp/dist-wire-parity

# M3-F product measurement observations (issue #65): composable --check
# hook on the SAME candidate artifact dist_verify bound (no rebuild).
# Runs the adapted tools/measure.py against the exact extracted
# candidate (six fresh-process workloads, semantic validation, hard
# deadlines, peak RSS + sizes), validates all required readings, runs
# the negative controls, and writes gate-measurement.json/details JSON.
# MEASURE_SAMPLES / MEASURE_WARMUP / MEASURE_BULK_CALLS override defaults.
DIST_MEASURE_HOOK := 'measurement=$$RUBY "$$DIST_REPO_ROOT/tools/measure_gate.rb" --from-env$(if $(filter 1 yes true,$(REQUIRE)), --require,)'
dist-measure: dist
	RUBY="$(RUBY)" ./tools/dist_verify.sh "$(DIST_TARBALL)" \
		$(if $(DIST_MANIFEST),--manifest "$(DIST_MANIFEST)",) \
		$(if $(filter 1 yes true,$(REQUIRE)),--require,) \
		--check $(DIST_MEASURE_HOOK) \
		--out .tmp/dist-measure

# M3-G distribution readiness gate (issue #66): validates the joined
# per-target evidence aggregates and native product-test reports for the
# required CI candidates (macOS 15 arm64 + Linux x86-64), with all
# required checks bound to one candidate per target and the same source
# tree/commit/pins. The recorded 2026-12-23 M3 evidence is immutable and
# predates the aot_mcp schema/version rename, so the current-schema gate
# requires an explicit current-schema candidate directory/inventory
# (M3_READINESS_DIR, optionally M3_INVENTORY) rather than mixing eras.
M3_READINESS_DIR ?=
M3_INVENTORY ?= $(if $(M3_READINESS_DIR),$(M3_READINESS_DIR)/evidence-inventory.json,docs/results/2026-12-30-aot-mcp-rename/evidence-inventory.json)
m3-readiness:
	@test -n "$(M3_READINESS_DIR)" || { echo "m3-readiness: FAIL - set M3_READINESS_DIR to a current-schema candidate evidence directory (historical 2026-12-23 evidence uses pre-rename schemas and is not mixed with the current inventory)" >&2; exit 2; }
	ruby tools/m3_readiness_gate.rb \
		--inventory "$(M3_INVENTORY)" \
		--target "darwin-arm64=$(M3_READINESS_DIR)/macos15/evidence-aggregate.json,$(M3_READINESS_DIR)/macos15/native-test-report.json" \
		--target "linux-x86_64=$(M3_READINESS_DIR)/linux/evidence-aggregate.json,$(M3_READINESS_DIR)/linux/native-test-report.json" \
		--out "$(M3_READINESS_DIR)/m3-readiness-report.json" --require

# Historical M0-F slice distribution (issue #7), preserved for
# experiment reproducibility (issue #61): the slice artifact and its
# verify chain are untouched under the slice-* names. The product
# dist* targets above replaced them as the distribution gate.
SLICE_TARBALL := $(shell ./tools/slice_dist_name.sh)
SLICE_INPUTS := docs/pins/toolchain.json \
	experiments/vertical-slice/mcp_slice_server.rb \
	experiments/vertical-slice/clean_session.jsonl \
	tools/package_slice.sh tools/slice_dist_name.sh tools/spinel_pin.sh tools/dist_layout.sh

slice-dist: $(SLICE_TARBALL)
	@if [ -z "$(SLICE_TARBALL)" ]; then \
		echo "slice-dist: FAIL - tools/slice_dist_name.sh could not resolve the tarball name" >&2; exit 1; \
	fi; \
	if [ -f "$(SLICE_TARBALL)" ]; then echo "slice-dist: $(SLICE_TARBALL) ready"; \
	else echo "slice-dist: NOT RUN - $(SLICE_TARBALL) absent"; fi

$(SLICE_TARBALL): $(SLICE_INPUTS) $(DIST_SPINEL) $(DIST_COMPILER_STAMP)
	./tools/package_slice.sh

slice-dist-inspect: slice-dist
	@./tools/dist_require.sh "$(SLICE_TARBALL)" slice-dist-inspect || exit 1; \
	[ -f "$(SLICE_TARBALL)" ] || exit 0; \
	./tools/inspect_package.sh --slice "$(SLICE_TARBALL)"

slice-dist-smoke: slice-dist
	@./tools/dist_require.sh "$(SLICE_TARBALL)" slice-dist-smoke || exit 1; \
	[ -f "$(SLICE_TARBALL)" ] || exit 0; \
	RUBY="$(RUBY)" ./tools/clean_runtime_smoke.sh "$(SLICE_TARBALL)"

slice-dist-measure: slice-dist
	@./tools/dist_require.sh "$(SLICE_TARBALL)" slice-dist-measure || exit 1; \
	[ -f "$(SLICE_TARBALL)" ] || exit 0; \
	$(PYTHON) tools/measure.py --profile slice --binary build/bin/mcp-slice-server \
		--session experiments/vertical-slice/clean_session.jsonl \
		--tarball "$(SLICE_TARBALL)" \
		--out .tmp/measure/measure-$$(uname -s | tr '[:upper:]' '[:lower:]')-$$(uname -m).json

slice-dist-verify: slice-dist
	RUBY="$(RUBY)" ./tools/slice_dist_verify.sh "$(SLICE_TARBALL)" \
		--out .tmp/slice-dist-verify --samples $(or $(MEASURE_SAMPLES),30) \
		$(if $(MCP_SDK_LIB),--sdk-lib "$(MCP_SDK_LIB)",)

# M0-F divergence check (issue #7): compile+run the toolchain repros
# under the pinned Spinel, logging observed-vs-expected per repro.
toolchain-repros:
	experiments/toolchain/run_repros.sh $(if $(filter file,$(origin SPINEL)),,$(SPINEL))

clean:
	rm -rf build .tmp
