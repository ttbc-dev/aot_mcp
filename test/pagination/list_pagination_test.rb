# frozen_string_literal: true

# Product contract test for v0.2.0 bounded cursor pagination of tools/list
# (issue #115, ADR 0012). Exercises the real ToolRegistry, ToolDispatch,
# Boundary::Surface and Server over in-memory streams on CRuby and pinned
# Spinel: page boundaries/order/completeness, cursor opacity/round-trip/
# tamper/forgery/foreign/wrong-type/empty policy, exact -32602 mapping,
# JSON envelopes/id echo/no data/no handler invocation, immutable metadata,
# list/page bounds, over-limit atomic failure/recovery and default v0.1
# compatibility. No pagination state is retained between calls.

require "json"
require_relative "../support/assertions"
require_relative "../../lib/aot_mcp"

Registry = AotMCP::ToolRegistry
Payload = AotMCP::Protocol::Payload
Codec = AotMCP::Protocol::JSONCodec
Dispatch = AotMCP::ToolDispatch
Boundary = AotMCP::Protocol::Boundary
Envelope = AotMCP::Protocol::Envelope
ListPagination = AotMCP::Protocol::ListPagination
Server = AotMCP::Server

SERVER_INFO = { "name" => "pagination-test", "version" => "1.0.0" }.freeze

class PaginationNoopHandler
  attr_reader :calls

  def initialize
    @calls = 0
  end

  def call(_arguments)
    @calls += 1
    { "content" => [] }
  end
end

class PaginationBoundaryHandler < Boundary::Handler
  attr_reader :calls

  def initialize
    @calls = 0
  end

  def invoke(_name, _arguments)
    @calls += 1
    { "content" => [] }
  end
end

class PaginationMemoryInput
  def initialize(bytes)
    @bytes = String.new(bytes)
    @offset = 0
  end

  def readpartial(max_bytes)
    raise EOFError, "end of input" if @offset >= @bytes.bytesize

    remaining = @bytes.bytesize - @offset
    size = remaining < max_bytes ? remaining : max_bytes
    chunk = @bytes.slice(@offset, size)
    @offset += size
    chunk
  end
end

class PaginationMemoryOutput
  attr_reader :writes

  def initialize
    @writes = []
  end

  def write(data)
    @writes << String.new(data)
    data.bytesize
  end

  def flush
    nil
  end
end

def pagination_tool(name, description = nil)
  declaration = {
    "name" => name,
    "inputSchema" => { "type" => "object" }
  }
  declaration["description"] = description unless description.nil?
  declaration
end

def build_registry(names)
  registry = Registry.new
  i = 0
  while i < names.length
    registry.register(pagination_tool(names[i]), PaginationNoopHandler.new)
    i += 1
  end
  registry.seal
  registry
end

def registry_state(registry)
  [
    registry.sealed?,
    registry.size,
    registry.names,
    registry.list_result.to_h
  ]
end

def collect_pages(registry, page_size)
  pages = []
  seen = {}
  cursor = nil
  loop do
    result = registry.list_result(cursor: cursor, page_size: page_size)
    pages << result
    next_cursor = result.next_cursor
    break if next_cursor.nil?

    assert(next_cursor.is_a?(String) && !next_cursor.empty?,
           "nextCursor is a non-empty String")
    assert(!seen.key?(next_cursor), "nextCursor is not repeated in a cursor chain")
    seen[next_cursor] = true
    cursor = next_cursor
  end
  pages
end

def dispatch_frame(dispatch, id, method, params = :absent)
  frame = { "jsonrpc" => "2.0", "id" => id, "method" => method }
  frame["params"] = params unless params == :absent
  dispatch.handle_classified(Envelope.classify(frame))
end

def reply_decoded(outcome, label)
  assert_equal(Boundary::Reply, outcome.class, "#{label}: Reply outcome")
  Codec.decode(outcome.json)
end

def assert_page_result(outcome, id, label)
  decoded = reply_decoded(outcome, label)
  assert_equal(["id", "jsonrpc", "result"], decoded.keys.sort,
               "#{label}: exact result envelope keys")
  assert_equal("2.0", decoded["jsonrpc"], "#{label}: jsonrpc 2.0")
  assert_equal(id.class, decoded["id"].class, "#{label}: exact id type")
  assert_equal(id, decoded["id"], "#{label}: exact id echo")
  assert_equal(false, outcome.error?, "#{label}: Reply#error? false")
  assert_equal(Payload::ListToolsResult,
               Payload.validate_list_tools_result(decoded["result"]).class,
               "#{label}: result re-validates as ListToolsResult")
  assert(Codec.encode(decoded["result"]).bytesize <= Registry::MAX_LIST_BYTES,
         "#{label}: result bytes within MAX_LIST_BYTES")
  decoded["result"]
end

def assert_cursor_error(outcome, id, label)
  decoded = reply_decoded(outcome, label)
  assert_equal(["error", "id", "jsonrpc"], decoded.keys.sort,
               "#{label}: exact error envelope keys")
  assert_equal("2.0", decoded["jsonrpc"], "#{label}: jsonrpc 2.0")
  assert_equal(id.class, decoded["id"].class, "#{label}: exact id type")
  assert_equal(id, decoded["id"], "#{label}: exact id echo")
  assert_equal([-32_602, "Invalid params"], [decoded["error"]["code"], decoded["error"]["message"]],
               "#{label}: pinned -32602 Invalid params")
  assert_equal(["code", "message"], decoded["error"].keys.sort,
               "#{label}: error has no data or extra members")
  assert_equal(true, outcome.error?, "#{label}: Reply#error? true")
end

def boundary_request(id, method, params = :absent)
  frame = { "jsonrpc" => "2.0", "id" => id, "method" => method }
  frame["params"] = params unless params == :absent
  frame
end

# --- page_size option validation is eager and consistent ---------------

sealed_empty = Registry.new
sealed_empty.seal
boundary_handler = PaginationBoundaryHandler.new
invalid_page_sizes = [0, 257, -1, 1.5, "1", true, false, nil, :two]
invalid_page_sizes.each do |value|
  assert_raises(ArgumentError, "list_result rejects page_size #{value.inspect}") do
    sealed_empty.list_result(page_size: value)
  end
  assert_raises(ArgumentError, "Server.new rejects page_size #{value.inspect}") do
    Server.new(server_info: SERVER_INFO, page_size: value)
  end
  assert_raises(ArgumentError, "ToolDispatch.new rejects page_size #{value.inspect}") do
    Dispatch.new(registry: sealed_empty, server_info: SERVER_INFO, page_size: value)
  end
  assert_raises(ArgumentError, "Surface.new rejects page_size #{value.inspect}") do
    Boundary::Surface.new(
      server_info: SERVER_INFO, tools: [], handler: boundary_handler, page_size: value
    )
  end
end
assert_equal({ "tools" => [] }, sealed_empty.list_result(page_size: 1).to_h,
             "page_size 1 is accepted on an empty registry")
assert_equal({ "tools" => [] }, sealed_empty.list_result(page_size: 256).to_h,
             "page_size 256 is accepted on an empty registry")

# --- default single page and empty/single/page-boundary behavior -------

empty_state_before = registry_state(sealed_empty)
assert_equal({ "tools" => [] }, sealed_empty.list_result.to_h,
             "default empty registry result unchanged")
assert_raises(Registry::InvalidCursorError, "empty registry rejects non-nil cursor") do
  sealed_empty.list_result(cursor: "v1-0-1-00000000-00000000", page_size: 1)
end
assert_equal(empty_state_before, registry_state(sealed_empty),
             "empty registry unchanged after invalid cursor")

single = build_registry(["only"])
single_page = single.list_result(page_size: 1)
assert_equal(["only"], single_page.to_h["tools"].map { |tool| tool["name"] },
             "single tool page_size 1 returns the tool")
assert_equal(false, single_page.to_h.key?("nextCursor"),
             "single tool page_size 1 omits nextCursor")
assert_equal(false, single.list_result.to_h.key?("nextCursor"),
             "default single tool result omits nextCursor")

five = build_registry(["t0", "t1", "t2", "t3", "t4"])
pages = collect_pages(five, 2)
assert_equal([2, 2, 1], pages.map { |page| page.to_h["tools"].length },
             "page_size 2 slices five tools 2/2/1")
assert_equal([["t0", "t1"], ["t2", "t3"], ["t4"]],
             pages.map { |page| page.to_h["tools"].map { |tool| tool["name"] } },
             "page boundaries preserve insertion order")
assert_equal(true, pages[0].to_h.key?("nextCursor"),
             "first page emits nextCursor when later tools exist")
assert_equal(true, pages[1].to_h.key?("nextCursor"),
             "second page emits nextCursor when a later tool exists")
assert_equal(false, pages[2].to_h.key?("nextCursor"),
             "last partial page omits nextCursor")

exact_page = five.list_result(page_size: 5)
assert_equal(5, exact_page.to_h["tools"].length,
             "page_size equal to registry size returns all tools")
assert_equal(false, exact_page.to_h.key?("nextCursor"),
             "exactly one page omits nextCursor")

size_one_pages = collect_pages(five, 1)
assert_equal([1, 1, 1, 1, 1], size_one_pages.map { |page| page.to_h["tools"].length },
             "page_size 1 returns one tool per page")
assert_equal(5, size_one_pages.length, "page_size 1 produced five pages")

partial = build_registry(["p0", "p1", "p2", "p3", "p4", "p5", "p6"])
partial_pages = collect_pages(partial, 3)
assert_equal([3, 3, 1], partial_pages.map { |page| page.to_h["tools"].length },
             "seven tools page_size 3 yields 3/3/1 final partial page")
assert_equal(["p6"], partial_pages.last.to_h["tools"].map { |tool| tool["name"] },
             "final partial page contains the remaining tool")
assert_equal(false, partial_pages.last.to_h.key?("nextCursor"),
             "final partial page has no nextCursor")

# --- cursor opacity, round-trip and idempotence ------------------------

first = five.list_result(page_size: 2)
cursor = first.next_cursor
assert(cursor.is_a?(String) && !cursor.empty?, "issued cursor is a non-empty String")
assert(cursor.bytesize <= 256, "issued cursor is at most 256 bytes")
assert(cursor.valid_encoding?, "issued cursor has valid encoding")
cursor.each_byte do |byte|
  assert(byte > 32 && byte < 127 && byte != 46, "cursor byte #{byte} is opaque ASCII without whitespace")
end
assert_equal(false, cursor.include?("\n"), "cursor has no LF")
assert_equal(false, cursor.include?(" "), "cursor has no whitespace")
assert(cursor.encoding == Encoding::UTF_8 || cursor.encoding == Encoding::US_ASCII,
       "cursor is UTF-8/US-ASCII")
assert(cursor.frozen?, "issued cursor is frozen")

round_trip = five.list_result(cursor: cursor, page_size: 2)
assert_equal(["t2", "t3"], round_trip.to_h["tools"].map { |tool| tool["name"] },
             "cursor round-trip returns the next page in order")
assert_equal(round_trip.to_h, five.list_result(cursor: cursor, page_size: 2).to_h,
             "repeated cursor is idempotent and returns the same page")
assert_equal(first.to_h, five.list_result(page_size: 2).to_h,
             "repeated first-page call without cursor is deterministic")
assert_equal(first.next_cursor, five.list_result(page_size: 2).next_cursor,
             "issued cursor is deterministic for unchanged registry/page_size")

# --- invalid, forged, foreign and malformed cursor policy --------------

fp = ListPagination.registry_fingerprint(five.list)
valid_cursor = first.next_cursor
invalid_cases = {
  "empty string" => "",
  "whitespace" => " ",
  "cursor with LF" => valid_cursor + "\n",
  "cursor with trailing space" => valid_cursor + " ",
  "truncated cursor" => valid_cursor.slice(0, valid_cursor.length - 1),
  "extended cursor" => valid_cursor + "x",
  "tampered offset digit" => valid_cursor.sub("-2-", "-1-"),
  "tampered page size digit" => valid_cursor.sub("-2-", "-3-"),
  "tampered integrity digit" => valid_cursor[0, valid_cursor.length - 1] + "0",
  "forged random string" => "page-2",
  "forged valid shape bad mac" => "v1-2-2-00000000-00000000",
  "wrong offset alignment" => ListPagination.encode_cursor(1, 2, fp),
  "unissued first-page offset zero" => ListPagination.encode_cursor(0, 2, fp),
  "out-of-range offset equal to size" => ListPagination.encode_cursor(5, 2, fp),
  "out-of-range offset beyond size" => ListPagination.encode_cursor(8, 2, fp),
  "too long string" => "a" * 257,
  "non-string integer" => 5,
  "non-string boolean" => true,
  "non-string array" => [],
  "non-string object" => {},
  "non-encodable binary string" => String.new("v1").force_encoding(Encoding::ASCII_8BIT)
}
state_before_cursor_errors = registry_state(five)
invalid_cases.each do |label, value|
  assert_raises(Registry::InvalidCursorError, "list_result rejects #{label}") do
    five.list_result(cursor: value, page_size: 2)
  end
end
assert_equal(state_before_cursor_errors, registry_state(five),
             "invalid cursor errors leave registry state unchanged")

other_registry = build_registry(["o0", "o1", "o2", "o3", "o4"])
assert_raises(Registry::InvalidCursorError, "other registry cursor is rejected") do
  five.list_result(cursor: other_registry.list_result(page_size: 2).next_cursor,
                   page_size: 2)
end
different_metadata = Registry.new
different_metadata.register(pagination_tool("t0", "changed description"), PaginationNoopHandler.new)
different_metadata.register(pagination_tool("t1"), PaginationNoopHandler.new)
different_metadata.register(pagination_tool("t2"), PaginationNoopHandler.new)
different_metadata.register(pagination_tool("t3"), PaginationNoopHandler.new)
different_metadata.register(pagination_tool("t4"), PaginationNoopHandler.new)
different_metadata.seal
assert_raises(Registry::InvalidCursorError,
              "cursor for different registry metadata is rejected") do
  different_metadata.list_result(cursor: valid_cursor, page_size: 2)
end
assert_raises(Registry::InvalidCursorError, "cursor for different page_size is rejected") do
  five.list_result(cursor: valid_cursor, page_size: 3)
end

# --- large registry enumeration without gaps/duplicates -----------------

large_names = []
i = 0
while i < Registry::MAX_TOOLS
  large_names << "tool#{i}"
  i += 1
end
large = build_registry(large_names)
large_handler = large.handler_for("tool0")
large_pages = collect_pages(large, 1)
assert_equal(Registry::MAX_TOOLS, large_pages.length,
             "256-tool registry page_size 1 yields 256 pages")
enumerated = large_pages.map { |page| page.to_h["tools"][0]["name"] }
assert_equal(large_names, enumerated,
             "large registry enumeration yields every tool once in insertion order")
large_pages.each do |page|
  wire_page = page.to_h
  assert_equal(Payload::ListToolsResult,
               Payload.validate_list_tools_result(wire_page).class,
               "every emitted large page re-validates")
  assert(Codec.encode(wire_page).bytesize <= Registry::MAX_LIST_BYTES,
         "every emitted large page fits MAX_LIST_BYTES")
end
assert_equal(0, large_handler.calls,
             "enumerating 256 pages never invokes a handler")

# --- immutable metadata and validated page results ---------------------

frozen_page = five.list_result(page_size: 2)
assert_equal(true, frozen_page.frozen?, "page result object is frozen")
assert_equal(true, frozen_page.tools.frozen?, "page tools array is frozen")
assert_equal(true, frozen_page.tools[0].frozen?, "page tool metadata is frozen")
assert_equal(true, frozen_page.next_cursor.frozen?, "page cursor string is frozen")
first_wire = frozen_page.to_h
begin
  first_wire["tools"][0]["inputSchema"]["type"] = "array"
  raised = false
rescue FrozenError
  raised = true
end
assert(raised, "returned page metadata nested schema copy is immutable")
first_wire["tools"].clear
assert_equal(["t0", "t1"], five.list_result(page_size: 2).to_h["tools"].map { |tool| tool["name"] },
             "mutating returned page copy cannot alter registry state")

# --- payload builder additive next_cursor keyword ----------------------

built = Payload.build_list_tools_result(tools: frozen_page.tools, next_cursor: "c1")
assert_equal("c1", built.next_cursor, "Payload builder stores next_cursor")
assert_equal("c1", built.to_h["nextCursor"], "Payload builder emits nextCursor when supplied")
built_default = Payload.build_list_tools_result(tools: frozen_page.tools)
assert_equal(false, built_default.to_h.key?("nextCursor"),
             "Payload builder default keeps no nextCursor")

# --- dispatch/surface/server invalid cursor and exact wire channels ----

consumer_registry = build_registry(["d0", "d1", "d2", "d3", "d4"])
consumer_handler = consumer_registry.handler_for("d0")
dispatch = Dispatch.new(registry: consumer_registry, server_info: SERVER_INFO, page_size: 2)

dispatch_page1 = assert_page_result(
  dispatch_frame(dispatch, "page-1", "tools/list"), "page-1", "dispatch first page"
)
assert_equal(["d0", "d1"], dispatch_page1["tools"].map { |tool| tool["name"] },
             "dispatch first page tools")
assert_equal(true, dispatch_page1.key?("nextCursor"), "dispatch first page emits nextCursor")
dispatch_page2 = assert_page_result(
  dispatch_frame(dispatch, 2, "tools/list", { "cursor" => dispatch_page1["nextCursor"] }),
  2, "dispatch second page"
)
assert_equal(["d2", "d3"], dispatch_page2["tools"].map { |tool| tool["name"] },
             "dispatch second page tools")
dispatch_page3 = assert_page_result(
  dispatch_frame(dispatch, 3, "tools/list", { "cursor" => dispatch_page2["nextCursor"] }),
  3, "dispatch final page"
)
assert_equal(["d4"], dispatch_page3["tools"].map { |tool| tool["name"] },
             "dispatch final page tools")
assert_equal(false, dispatch_page3.key?("nextCursor"),
             "dispatch final page omits nextCursor")

dispatch_invalid = [
  ["empty", { "cursor" => "" }],
  ["null", { "cursor" => nil }],
  ["non-string", { "cursor" => 5 }],
  ["forged", { "cursor" => "whatever" }],
  ["tampered", { "cursor" => dispatch_page1["nextCursor"] + "x" }]
]
dispatch_invalid.each do |label, params|
  assert_cursor_error(
    dispatch_frame(dispatch, "bad-#{label}", "tools/list", params),
    "bad-#{label}", "dispatch cursor #{label}"
  )
end

wrong_size_dispatch = Dispatch.new(
  registry: consumer_registry, server_info: SERVER_INFO, page_size: 3
)
assert_cursor_error(
  dispatch_frame(wrong_size_dispatch, 11, "tools/list",
                 { "cursor" => dispatch_page1["nextCursor"] }),
  11, "dispatch cursor from different page_size"
)
dispatch_recovery = assert_page_result(
  dispatch_frame(dispatch, "recover", "tools/list"), "recover",
  "dispatch recovers after invalid cursors"
)
assert_equal(dispatch_page1, dispatch_recovery,
             "dispatch first page is identical after cursor errors")

surface_tools = [
  pagination_tool("s0"), pagination_tool("s1"), pagination_tool("s2")
]
surface_handler = PaginationBoundaryHandler.new
surface = Boundary::Surface.new(
  server_info: SERVER_INFO, tools: surface_tools, handler: surface_handler, page_size: 2
)
surface_first = Boundary.handle_value(
  boundary_request("s-page", "tools/list"), surface
)
surface_first_decoded = assert_page_result(surface_first, "s-page", "surface first page")
assert_equal(["s0", "s1"], surface_first_decoded["tools"].map { |tool| tool["name"] },
             "surface first page tools")
surface_bad = Boundary.handle_value(
  boundary_request("s-bad", "tools/list", { "cursor" => "forged" }), surface
)
assert_cursor_error(surface_bad, "s-bad", "surface forged cursor")
surface_empty = Boundary.handle_value(
  boundary_request("s-empty", "tools/list", { "cursor" => "" }), surface
)
assert_cursor_error(surface_empty, "s-empty", "surface empty cursor")
surface_null = Boundary.handle_value(
  boundary_request("s-null", "tools/list", { "cursor" => nil }), surface
)
assert_cursor_error(surface_null, "s-null", "surface null cursor")
surface_non_string = Boundary.handle_value(
  boundary_request("s-int", "tools/list", { "cursor" => 7 }), surface
)
assert_cursor_error(surface_non_string, "s-int", "surface non-string cursor")
surface_second = assert_page_result(
  Boundary.handle_value(
    boundary_request("s-next", "tools/list",
                     { "cursor" => surface_first_decoded["nextCursor"] }),
    surface
  ),
  "s-next", "surface second page"
)
assert_equal(["s2"], surface_second["tools"].map { |tool| tool["name"] },
             "surface final page tools")
assert_equal(false, surface_second.key?("nextCursor"),
             "surface final page omits nextCursor")
assert_equal(0, surface_handler.calls, "surface tools/list never invokes handler")

server_registry = build_registry(["w0", "w1", "w2", "w3", "w4"])
server = Server.new(server_info: SERVER_INFO, page_size: 2)
server_handler = PaginationNoopHandler.new
server.register(pagination_tool("w0"), server_handler)
server.register(pagination_tool("w1"), server_handler)
server.register(pagination_tool("w2"), server_handler)
server.register(pagination_tool("w3"), server_handler)
server.register(pagination_tool("w4"), server_handler)
server.seal
server_frames = []
server_frames << JSON.generate("jsonrpc" => "2.0", "id" => "w-page-1", "method" => "tools/list") + "\n"
# Capture the first cursor from an in-memory direct registry snapshot:
server_cursor1 = ListPagination.encode_cursor(2, 2, ListPagination.registry_fingerprint(server_registry.list))
server_cursor2 = ListPagination.encode_cursor(4, 2, ListPagination.registry_fingerprint(server_registry.list))
server_frames << JSON.generate("jsonrpc" => "2.0", "id" => 2, "method" => "tools/list",
                               "params" => { "cursor" => server_cursor1 }) + "\n"
server_frames << JSON.generate("jsonrpc" => "2.0", "id" => 3, "method" => "tools/list",
                               "params" => { "cursor" => server_cursor2 }) + "\n"
server_frames << JSON.generate("jsonrpc" => "2.0", "id" => "w-empty", "method" => "tools/list",
                               "params" => { "cursor" => "" }) + "\n"
server_frames << JSON.generate("jsonrpc" => "2.0", "id" => 5, "method" => "tools/list",
                               "params" => { "cursor" => nil }) + "\n"
server_frames << JSON.generate("jsonrpc" => "2.0", "id" => 6, "method" => "tools/list",
                               "params" => { "cursor" => 5 }) + "\n"
server_frames << JSON.generate("jsonrpc" => "2.0", "id" => "w-tamper", "method" => "tools/list",
                               "params" => { "cursor" => server_cursor1 + "x" }) + "\n"
server_frames << JSON.generate("jsonrpc" => "2.0", "id" => "w-recover", "method" => "tools/list") + "\n"

server_output = PaginationMemoryOutput.new
server_status = server.serve_stdio(
  input: PaginationMemoryInput.new(server_frames.join), output: server_output
)
assert_equal(0, server_status, "server pagination session clean EOF")
replies = server_output.writes.map do |write|
  assert(write.bytesize <= AotMCP::Transport::Stdio::MAX_OUTPUT_BYTES + 1,
         "server wire reply fits output bound")
  assert_equal("\n", write.slice(write.bytesize - 1, 1),
               "server wire reply ends with one LF")
  Codec.decode(write.slice(0, write.bytesize - 1))
end
assert_equal(8, replies.length, "server pagination session reply count")
assert_equal(["id", "jsonrpc", "result"], replies[0].keys.sort,
             "server first page exact envelope keys")
assert_equal("w-page-1", replies[0]["id"], "server first page string id echoed")
assert_equal(["w0", "w1"], replies[0]["result"]["tools"].map { |tool| tool["name"] },
             "server first page tools")
server_cursor_issued = replies[0]["result"]["nextCursor"]
assert_equal(server_cursor1, server_cursor_issued,
             "server cursor matches deterministic stateless encoding")
assert_equal(["w2", "w3"], replies[1]["result"]["tools"].map { |tool| tool["name"] },
             "server second page tools")
assert_equal(2, replies[1]["id"], "server second page integer id echoed")
assert_equal(["w4"], replies[2]["result"]["tools"].map { |tool| tool["name"] },
             "server final page tools")
assert_equal(false, replies[2]["result"].key?("nextCursor"),
             "server final page omits nextCursor")
assert_equal(["error", "id", "jsonrpc"], replies[3].keys.sort,
             "server empty cursor exact error keys")
assert_equal(-32_602, replies[3]["error"]["code"], "server empty cursor -32602")
assert_equal("w-empty", replies[3]["id"], "server empty cursor exact id")
assert_equal(["code", "message"], replies[3]["error"].keys.sort,
             "server empty cursor error has no data")
assert_equal(-32_602, replies[4]["error"]["code"], "server null cursor -32602")
assert_equal(5, replies[4]["id"], "server null cursor exact id")
assert_equal(-32_602, replies[5]["error"]["code"], "server non-string cursor -32602")
assert_equal(6, replies[5]["id"], "server non-string cursor exact id")
assert_equal(-32_602, replies[6]["error"]["code"], "server tampered cursor -32602")
assert_equal("w-tamper", replies[6]["id"], "server tampered cursor exact id")
assert_equal(["w0", "w1"], replies[7]["result"]["tools"].map { |tool| tool["name"] },
             "server recovers after invalid cursor errors")
assert_equal(0, server_handler.calls, "server tools/list pagination never invokes handler")

# --- bounds: total/page byte cap, over-limit failure and recovery ------

big_tool = Payload.build_tool(
  name: "big", input_schema: { "type" => "object" }, description: ""
)
small_tool = Payload.build_tool(
  name: "small", input_schema: { "type" => "object" }
)
base_bytes = Codec.encode(
  Payload.build_list_tools_result(tools: [big_tool, small_tool]).to_h
).bytesize
fill = Registry::MAX_LIST_BYTES - base_bytes
assert(fill > 0, "list bound leaves room for big description fill")
exact_registry = Registry.new
exact_registry.register(
  { "name" => "big", "description" => "a" * fill,
    "inputSchema" => { "type" => "object" } },
  PaginationNoopHandler.new
)
exact_registry.register(pagination_tool("small"), PaginationNoopHandler.new)
exact_registry.seal
exact_total_bytes = Codec.encode(exact_registry.list_result.to_h).bytesize
assert_equal(Registry::MAX_LIST_BYTES, exact_total_bytes,
             "two-tool registry total list is exactly MAX_LIST_BYTES")
exact_page = exact_registry.list_result(page_size: 1)
assert_equal(true, exact_page.to_h.key?("nextCursor"),
             "first page near list bound emits compact cursor")
assert(Codec.encode(exact_page.to_h).bytesize <= Registry::MAX_LIST_BYTES,
       "first page with nextCursor fits MAX_LIST_BYTES")
exact_last = exact_registry.list_result(cursor: exact_page.next_cursor, page_size: 1)
assert_equal(["small"], exact_last.to_h["tools"].map { |tool| tool["name"] },
             "last page near list bound returns remaining tool")
assert_equal(false, exact_last.to_h.key?("nextCursor"),
             "last page near list bound omits nextCursor")

over_registry = Registry.new
huge_name = "huge"
assert_raises(Registry::LimitExceededError, "over-limit list registration rejected atomically") do
  over_registry.register(
    { "name" => huge_name,
      "description" => "a" * (Registry::MAX_LIST_BYTES + 100),
      "inputSchema" => { "type" => "object" } },
    PaginationNoopHandler.new
  )
end
assert_equal(false, over_registry.sealed?, "failed over-limit registration leaves unsealed state")
assert_equal([], over_registry.names, "failed over-limit registration leaves registry empty")
over_registry.register(pagination_tool("after"), PaginationNoopHandler.new)
over_registry.seal
assert_equal(["after"], over_registry.list_result.to_h["tools"].map { |tool| tool["name"] },
             "registration/list recovers after over-limit failure")

huge_decl = {
  "name" => "huge",
  "description" => "a" * (Registry::MAX_LIST_BYTES + 100),
  "inputSchema" => { "type" => "object" }
}
bounded_surface = Boundary::Surface.new(
  server_info: SERVER_INFO,
  tools: [huge_decl, pagination_tool("tiny")],
  handler: PaginationBoundaryHandler.new,
  page_size: 1
)
bounded_surface_output = Boundary.handle_value(
  boundary_request("huge-page", "tools/list"), bounded_surface
)
huge_decoded = reply_decoded(bounded_surface_output, "over-limit page")
assert_equal(["error", "id", "jsonrpc"], huge_decoded.keys.sort,
             "over-limit page emits sanitized error envelope")
assert_equal(-32_603, huge_decoded["error"]["code"],
             "over-limit page maps to sanitized -32603")
assert_equal("huge-page", huge_decoded["id"], "over-limit page preserves exact id")
assert_equal(["code", "message"], huge_decoded["error"].keys.sort,
             "over-limit page error carries no data")
bounded_fp = ListPagination.registry_fingerprint(bounded_surface.tools)
tiny_cursor = ListPagination.encode_cursor(1, 1, bounded_fp)
tiny_page = assert_page_result(
  Boundary.handle_value(
    boundary_request("tiny-page", "tools/list", { "cursor" => tiny_cursor }),
    bounded_surface
  ),
  "tiny-page", "recovery page after over-limit error"
)
assert_equal(["tiny"], tiny_page["tools"].map { |tool| tool["name"] },
             "subsequent valid page succeeds after over-limit failure")

puts "list_pagination: PASS"
