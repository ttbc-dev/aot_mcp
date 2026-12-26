# examples

Runnable consumer examples using only the documented public API
([docs/api-reference.md](../docs/api-reference.md)). The same source runs
on CRuby and compiles with the pinned Spinel toolchain.

- [stdio_server.rb](stdio_server.rb) — the reference three-tool server
  (`echo`, `status` with structured content, `word_count` from its own
  file) packaged as the native example binary. Session:
  [stdio_server/session.jsonl](stdio_server/session.jsonl).
- [quickstart_server.rb](quickstart_server.rb) — an independently
  authored two-tool example (`add` with `outputSchema`/structured
  content, `repeat` with bounded input). Session:
  [quickstart/session.jsonl](quickstart/session.jsonl).

Run on CRuby:

```sh
ruby examples/stdio_server.rb < examples/stdio_server/session.jsonl
ruby examples/quickstart_server.rb < examples/quickstart/session.jsonl
```

Compile with the pinned Spinel compiler (`tools/spinel_pin.sh --bin`):

```sh
SPINEL=$(./tools/spinel_pin.sh --bin)
mkdir -p .tmp/native
"$SPINEL" examples/stdio_server.rb -I lib -o .tmp/native/stdio_server
.tmp/native/stdio_server < examples/stdio_server/session.jsonl
"$SPINEL" examples/quickstart_server.rb -I lib -o .tmp/native/quickstart_server
.tmp/native/quickstart_server < examples/quickstart/session.jsonl
```

Adding a tool requires only a new plain Ruby class with one public
`call(arguments)` method and its declaration metadata, plus one
`register` line in the consumer entry point — no protocol, transport,
registry or dispatch edits.
