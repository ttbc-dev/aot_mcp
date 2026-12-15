.PHONY: check native-probes native-smoke spinel-compat spinel-compat-cruby stdio-probes slice-probes dist dist-inspect dist-smoke dist-measure toolchain-repros clean

RUBY ?= ruby
SPINEL ?= spinel

# CRuby verification: syntax, smoke test, probe goldens, pins, doc links.
check:
	$(RUBY) tools/check.rb

# Native probes: compile each probe independently and diff its output
# against the golden file. Absent toolchain reports NOT RUN — absence is
# recorded, never faked. Compile/run logs stay under .tmp/native/ so a
# failure is evidence, not a silent pass.
native-probes:
	@status=0; \
	if ! command -v $(SPINEL) >/dev/null 2>&1; then \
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
	@if ! command -v $(SPINEL) >/dev/null 2>&1; then \
		echo "native smoke: NOT RUN - $(SPINEL) absent"; \
	else \
		mkdir -p build/bin .tmp/native; \
		$(SPINEL) test/smoke_test.rb -I lib -o build/bin/smoke_test \
			> .tmp/native/smoke.compile.log 2>&1 && \
		build/bin/smoke_test | grep -q "smoke: PASS" && \
		echo "native smoke: PASS"; \
	fi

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
	if ! command -v $(SPINEL) >/dev/null 2>&1; then \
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

# M0-F distribution targets (issue #7). `dist` compiles and packs the
# slice binary; inspect/smoke/measure depend on it so they always consume
# the freshly built, deterministically named artifact — never a stale or
# glob-picked tarball. Like native-probes, `dist` reports
# NOT RUN when the pinned toolchain is absent.
DIST_TARBALL := $(shell ./tools/dist_name.sh)

dist:
	./tools/package.sh

dist-inspect: dist
	@if [ ! -f "$(DIST_TARBALL)" ]; then echo "dist-inspect: NOT RUN - $(DIST_TARBALL) absent"; else \
		./tools/inspect_package.sh "$(DIST_TARBALL)"; fi

dist-smoke: dist
	@if [ ! -f "$(DIST_TARBALL)" ]; then echo "dist-smoke: NOT RUN - $(DIST_TARBALL) absent"; else \
		./tools/clean_runtime_smoke.sh "$(DIST_TARBALL)"; fi

dist-measure: dist
	@if [ ! -f "$(DIST_TARBALL)" ]; then echo "dist-measure: NOT RUN - $(DIST_TARBALL) absent"; else \
		python3 tools/measure.py --binary build/bin/mcp-slice-server \
			--session experiments/vertical-slice/clean_session.jsonl \
			--tarball "$(DIST_TARBALL)" \
			--out .tmp/measure/measure-$$(uname -s | tr '[:upper:]' '[:lower:]')-$$(uname -m).json; fi

# M0-F divergence check (issue #7): compile+run the toolchain repros
# under the pinned Spinel, logging observed-vs-expected per repro.
toolchain-repros:
	experiments/toolchain/run_repros.sh $(if $(filter file,$(origin SPINEL)),,$(SPINEL))

clean:
	rm -rf build .tmp
