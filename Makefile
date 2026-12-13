.PHONY: check native-probes native-smoke clean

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
		for src in probes/*_probe.rb probes/compat_*.rb probes/json.rb probes/registration.rb probes/exceptions.rb probes/streams.rb; do \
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

clean:
	rm -rf build .tmp
