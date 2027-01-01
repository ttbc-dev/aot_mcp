# frozen_string_literal: true

# Product contract test for v0.2.0-E tool result content blocks (issue
# #116; ADR 0012 "Tool result content block contract"). Re-derives the
# five MCP 2025-11-25 content block types, annotations/_meta rules,
# embedded text/blob shapes, RFC 4648 base64 syntax, content bounds and
# frozen/domain ownership as authored assertions against the product
# validator/builder and value classes.

require "json"
require_relative "../support/assertions"
require_relative "../../lib/aot_mcp/protocol/json_codec"
require_relative "../../lib/aot_mcp/protocol/payload"

Payload = AotMCP::Protocol::Payload
Codec = AotMCP::Protocol::JSONCodec
InvalidResult = AotMCP::Protocol::Payload::InvalidResult
Unsupported = AotMCP::Protocol::Payload::Unsupported

def round_trip(hash, label)
  encoded = Codec.encode(hash)
  decoded = Codec.decode(encoded)
  assert_equal(hash, decoded, label)
  encoded
end

def assert_failure(outcome, klass, path, label)
  assert_equal(klass, outcome.class, "#{label}: failure class")
  if path.nil?
    assert_equal(false, outcome.respond_to?(:path), "#{label}: no path on failure")
  else
    assert_equal(path, outcome.path, "#{label}: failure path")
  end
  assert(outcome.reason.is_a?(String) && !outcome.reason.empty?,
         "#{label}: failure carries a reason")
  outcome
end

def assert_frozen_value(value, label)
  assert_equal(true, value.frozen?, "#{label} frozen")
end

def validate_content(blocks)
  Payload.validate_call_tool_result({ "content" => blocks })
end

def image_block
  {
    "type" => "image",
    "data" => "Zg==",
    "mimeType" => "image/png",
    "annotations" => {
      "audience" => ["user", "assistant"],
      "priority" => 0.5,
      "lastModified" => "2025-01-12T15:00:58Z"
    },
    "_meta" => { "trace" => "t1", "nested" => [1, true, nil] }
  }
end

def audio_block
  {
    "type" => "audio",
    "data" => "Zm9v",
    "mimeType" => "audio/wav",
    "_meta" => { "source" => "mic" }
  }
end

def resource_link_block
  {
    "type" => "resource_link",
    "name" => "guide",
    "title" => "User guide",
    "description" => "Reference document",
    "uri" => "file:///docs/guide.md",
    "icons" => [
      {
        "src" => "https://example.com/icon.png",
        "mimeType" => "image/png",
        "sizes" => ["48x48"],
        "theme" => "light"
      }
    ],
    "mimeType" => "text/markdown",
    "size" => 123,
    "annotations" => { "audience" => ["user"], "priority" => 1 },
    "_meta" => { "ref" => "r1" }
  }
end

def embedded_text_block
  {
    "type" => "resource",
    "resource" => {
      "uri" => "file:///docs/note.txt",
      "mimeType" => "text/plain",
      "text" => "embedded text",
      "_meta" => { "embedded" => true }
    },
    "annotations" => { "audience" => ["assistant"], "priority" => 0 },
    "_meta" => { "trace" => "e1" }
  }
end

def embedded_blob_block
  {
    "type" => "resource",
    "resource" => {
      "uri" => "file:///docs/blob.bin",
      "mimeType" => "application/octet-stream",
      "blob" => "AAAA"
    }
  }
end

def all_blocks
  [
    { "type" => "text", "text" => "mixed text" },
    image_block,
    audio_block,
    resource_link_block,
    embedded_text_block,
    embedded_blob_block
  ]
end

assert_equal(256, Payload::MAX_CONTENT_BLOCKS, "MAX_CONTENT_BLOCKS constant")
assert_equal(1_048_576, Payload::MAX_CONTENT_BLOCK_BYTES,
             "MAX_CONTENT_BLOCK_BYTES constant")
assert_equal(4_194_304, Payload::MAX_CONTENT_TOTAL_BYTES,
             "MAX_CONTENT_TOTAL_BYTES constant")
assert_equal(Class, Payload::ImageContent.class, "ImageContent class is public")
assert_equal(Class, Payload::AudioContent.class, "AudioContent class is public")
assert_equal(Class, Payload::ResourceLink.class, "ResourceLink class is public")
assert_equal(Class, Payload::TextResourceContents.class,
             "TextResourceContents class is public")
assert_equal(Class, Payload::BlobResourceContents.class,
             "BlobResourceContents class is public")
assert_equal(Class, Payload::EmbeddedResource.class, "EmbeddedResource class is public")

# --- empty content and existing text result remain valid ---------------

empty = Payload.validate_call_tool_result({ "content" => [] })
assert_equal(Payload::CallToolResult, empty.class, "empty content accepted")
assert_equal({ "content" => [] }, empty.to_h, "empty content to_h")

text_only = Payload.validate_call_tool_result(
  { "content" => [{ "type" => "text", "text" => "ok" }] }
)
assert_equal(
  { "content" => [{ "type" => "text", "text" => "ok" }] },
  text_only.to_h,
  "text-only result wire shape unchanged"
)
assert_equal(Payload::TextContent, text_only.content[0].class, "text block class unchanged")

# --- image content -----------------------------------------------------

image_result = validate_content([image_block])
image = image_result.content[0]
assert_equal(Payload::ImageContent, image.class, "image block typed")
assert_equal("Zg==", image.data, "ImageContent#data")
assert_equal("image/png", image.mime_type, "ImageContent#mime_type")
assert_equal(["user", "assistant"], image.annotations.audience, "image annotations audience")
assert_equal(0.5, image.annotations.priority, "image annotations priority")
assert_equal("2025-01-12T15:00:58Z", image.annotations.last_modified,
             "image annotations lastModified")
assert_equal({ "trace" => "t1", "nested" => [1, true, nil] }, image.meta, "image meta")
assert_equal(image_block, image.to_h, "image to_h exactly as validated")
round_trip(image_result.to_h, "image CallToolResult round-trips")

empty_image = validate_content(
  [{ "type" => "image", "data" => "", "mimeType" => "image/svg+xml" }]
)
assert_equal("", empty_image.content[0].data, "empty image base64 is valid zero bytes")
assert_equal("image/svg+xml", empty_image.content[0].mime_type,
             "mimeType is not sniffed or content-type verified")

# --- audio content -----------------------------------------------------

audio_result = validate_content([audio_block])
audio = audio_result.content[0]
assert_equal(Payload::AudioContent, audio.class, "audio block typed")
assert_equal("Zm9v", audio.data, "AudioContent#data")
assert_equal("audio/wav", audio.mime_type, "AudioContent#mime_type")
assert_equal({ "source" => "mic" }, audio.meta, "audio meta")
assert_equal(audio_block, audio.to_h, "audio to_h exactly as validated")
round_trip(audio_result.to_h, "audio CallToolResult round-trips")

empty_audio = validate_content(
  [{ "type" => "audio", "data" => "", "mimeType" => "audio/mpeg", "annotations" => {} }]
)
assert_equal("", empty_audio.content[0].data, "empty audio base64 accepted")
assert_equal({ "type" => "audio", "data" => "", "mimeType" => "audio/mpeg",
               "annotations" => {} }, empty_audio.to_h["content"][0],
             "empty annotations object preserved")

# --- resource_link content ---------------------------------------------

link_result = validate_content([resource_link_block])
link = link_result.content[0]
assert_equal(Payload::ResourceLink, link.class, "resource_link block typed")
assert_equal("guide", link.name, "ResourceLink#name")
assert_equal("User guide", link.title, "ResourceLink#title")
assert_equal("Reference document", link.description, "ResourceLink#description")
assert_equal("file:///docs/guide.md", link.uri, "ResourceLink#uri")
assert_equal(1, link.icons.length, "ResourceLink#icons length")
assert_equal(Payload::Icon, link.icons[0].class, "ResourceLink icons use Icon")
assert_equal("https://example.com/icon.png", link.icons[0].src, "resource link icon src")
assert_equal(["48x48"], link.icons[0].sizes, "resource link icon sizes")
assert_equal("light", link.icons[0].theme, "resource link icon theme")
assert_equal("text/markdown", link.mime_type, "ResourceLink#mime_type")
assert_equal(123, link.size, "ResourceLink#size")
assert_equal(["user"], link.annotations.audience, "resource link annotations")
assert_equal({ "ref" => "r1" }, link.meta, "resource link meta")
assert_equal(resource_link_block, link.to_h, "resource_link to_h exactly as validated")
round_trip(link_result.to_h, "resource_link CallToolResult round-trips")

minimal_link = validate_content(
  [{ "type" => "resource_link", "name" => "n", "uri" => "relative/opaque-uri",
     "title" => "", "description" => "", "mimeType" => "x/y", "size" => 0,
     "icons" => [] }]
)
assert_equal({ "type" => "resource_link", "name" => "n", "title" => "",
               "description" => "", "uri" => "relative/opaque-uri",
               "icons" => [], "mimeType" => "x/y", "size" => 0 },
             minimal_link.to_h["content"][0],
             "resource_link optional fields and opaque URI not parsed or fetched")

large_size_link = validate_content(
  [{ "type" => "resource_link", "name" => "big", "uri" => "u",
     "size" => 9_007_199_254_740_993 }]
)
assert_equal(9_007_199_254_740_993, large_size_link.content[0].size,
             "resource_link large integer size preserved")

# --- embedded resource text/blob ---------------------------------------

embedded_text_result = validate_content([embedded_text_block])
embedded_text = embedded_text_result.content[0]
assert_equal(Payload::EmbeddedResource, embedded_text.class, "embedded resource typed")
assert_equal(Payload::TextResourceContents, embedded_text.resource.class,
             "embedded text resource contents typed")
assert_equal("file:///docs/note.txt", embedded_text.resource.uri, "text resource uri")
assert_equal("text/plain", embedded_text.resource.mime_type, "text resource mimeType")
assert_equal("embedded text", embedded_text.resource.text, "text resource text")
assert_equal({ "embedded" => true }, embedded_text.resource.meta, "text resource meta")
assert_equal(["assistant"], embedded_text.annotations.audience, "embedded annotations")
assert_equal({ "trace" => "e1" }, embedded_text.meta, "embedded block meta")
assert_equal(embedded_text_block, embedded_text.to_h,
             "embedded text resource to_h exactly as validated")
round_trip(embedded_text_result.to_h, "embedded text resource round-trips")

empty_text_resource = validate_content(
  [{ "type" => "resource", "resource" => { "uri" => "file:///empty", "text" => "" } }]
)
assert_equal("", empty_text_resource.content[0].resource.text,
             "empty embedded resource text allowed")
assert_equal({ "uri" => "file:///empty", "text" => "" },
             empty_text_resource.to_h["content"][0]["resource"],
             "optional resource mimeType/meta omitted")

embedded_blob_result = validate_content([embedded_blob_block])
embedded_blob = embedded_blob_result.content[0]
assert_equal(Payload::BlobResourceContents, embedded_blob.resource.class,
             "embedded blob resource contents typed")
assert_equal("file:///docs/blob.bin", embedded_blob.resource.uri, "blob resource uri")
assert_equal("application/octet-stream", embedded_blob.resource.mime_type,
             "blob resource mimeType")
assert_equal("AAAA", embedded_blob.resource.blob, "blob resource blob")
assert_equal(embedded_blob_block, embedded_blob.to_h,
             "embedded blob resource to_h exactly as validated")
round_trip(embedded_blob_result.to_h, "embedded blob resource round-trips")

empty_blob = validate_content(
  [{ "type" => "resource", "resource" => { "uri" => "u", "blob" => "" } }]
)
assert_equal("", empty_blob.content[0].resource.blob,
             "empty blob is valid zero-byte base64")

# --- mixed arrays and builder value-class inputs -----------------------

mixed = validate_content(all_blocks)
assert_equal(Payload::CallToolResult, mixed.class, "mixed content result typed")
assert_equal(6, mixed.content.length, "mixed content preserves all blocks")
assert_equal(Payload::TextContent, mixed.content[0].class, "mixed[0] text")
assert_equal(Payload::ImageContent, mixed.content[1].class, "mixed[1] image")
assert_equal(Payload::AudioContent, mixed.content[2].class, "mixed[2] audio")
assert_equal(Payload::ResourceLink, mixed.content[3].class, "mixed[3] resource_link")
assert_equal(Payload::EmbeddedResource, mixed.content[4].class, "mixed[4] resource text")
assert_equal(Payload::EmbeddedResource, mixed.content[5].class, "mixed[5] resource blob")
assert_equal({ "content" => all_blocks }, mixed.to_h, "mixed to_h preserves order and values")
round_trip(mixed.to_h, "mixed content CallToolResult round-trips")

built_typed = Payload.build_call_tool_result(content: mixed.content)
assert_equal(Payload::CallToolResult, built_typed.class,
             "builder accepts validated content block value classes")
assert_equal(mixed.to_h, built_typed.to_h,
             "builder from typed blocks matches validated to_h")

built_raw = Payload.build_call_tool_result(content: all_blocks)
assert_equal(mixed.to_h, built_raw.to_h, "builder accepts raw shape hashes")

result_meta = {
  "content" => all_blocks,
  "structuredContent" => { "ok" => true },
  "isError" => false,
  "_meta" => { "result" => "meta" }
}
with_meta = Payload.validate_call_tool_result(result_meta)
assert_equal({ "ok" => true }, with_meta.structured_content,
             "structuredContent remains accepted with mixed content")
assert_equal(false, with_meta.is_error, "explicit isError false preserved with mixed content")
assert_equal({ "result" => "meta" }, with_meta.meta, "result _meta preserved")
assert_equal(result_meta, with_meta.to_h, "result channels unchanged with mixed content")

# --- invalid shape / wrong type / unknown type / unknown member --------

assert_failure(validate_content([{ "type" => "video" }]),
               InvalidResult, "$.content[0].type", "unknown block type rejected")
assert_failure(validate_content([{ "type" => "" }]),
               InvalidResult, "$.content[0].type", "empty block type rejected")
assert_failure(validate_content([{ "type" => 5 }]),
               InvalidResult, "$.content[0].type", "non-string block type rejected")
assert_failure(validate_content([{}]),
               InvalidResult, "$.content[0].type", "block type required")
assert_failure(validate_content(["x"]),
               InvalidResult, "$.content[0]", "non-object block rejected")

# image/audio
%w[image audio].each do |type|
  assert_failure(validate_content([{ "type" => type, "mimeType" => "image/png" }]),
                 InvalidResult, "$.content[0].data", "#{type} data required")
  assert_failure(validate_content([{ "type" => type, "data" => 5, "mimeType" => "image/png" }]),
                 InvalidResult, "$.content[0].data", "#{type} data must be string")
  assert_failure(validate_content([{ "type" => type, "data" => "Zg==" }]),
                 InvalidResult, "$.content[0].mimeType", "#{type} mimeType required")
  assert_failure(validate_content([{ "type" => type, "data" => "Zg==", "mimeType" => "" }]),
                 InvalidResult, "$.content[0].mimeType", "#{type} empty mimeType rejected")
  assert_failure(validate_content([{ "type" => type, "data" => "Zg==", "mimeType" => 5 }]),
                 InvalidResult, "$.content[0].mimeType", "#{type} non-string mimeType rejected")
  assert_failure(validate_content([{ "type" => type, "data" => "Zg==", "mimeType" => "x/y",
                                    "annotations" => "x" }]),
                 InvalidResult, "$.content[0].annotations", "#{type} annotations object required")
  assert_failure(validate_content([{ "type" => type, "data" => "Zg==", "mimeType" => "x/y",
                                    "_meta" => 5 }]),
                 InvalidResult, "$.content[0]._meta", "#{type} meta object required")
  assert_failure(validate_content([{ "type" => type, "data" => "Zg==", "mimeType" => "x/y",
                                    "futureMember" => true }]),
                 Unsupported, "$.content[0].futureMember",
                 "#{type} unknown member is Unsupported")
end

# resource_link
base_link = { "type" => "resource_link", "name" => "n", "uri" => "u" }
assert_failure(validate_content([{ "type" => "resource_link", "uri" => "u" }]),
               InvalidResult, "$.content[0].name", "resource_link name required")
assert_failure(validate_content([{ "type" => "resource_link", "name" => "n" }]),
               InvalidResult, "$.content[0].uri", "resource_link uri required")
assert_failure(validate_content([{ "type" => "resource_link", "name" => "", "uri" => "u" }]),
               InvalidResult, "$.content[0].name", "resource_link name non-empty")
assert_failure(validate_content([{ "type" => "resource_link", "name" => "n", "uri" => "" }]),
               InvalidResult, "$.content[0].uri", "resource_link uri non-empty")
assert_failure(validate_content([base_link.merge("name" => 5)]),
               InvalidResult, "$.content[0].name", "resource_link name string type")
assert_failure(validate_content([base_link.merge("title" => 5)]),
               InvalidResult, "$.content[0].title", "resource_link title string type")
assert_failure(validate_content([base_link.merge("description" => 5)]),
               InvalidResult, "$.content[0].description", "resource_link description string type")
assert_failure(validate_content([base_link.merge("icons" => "x")]),
               InvalidResult, "$.content[0].icons", "resource_link icons array required")
assert_failure(validate_content([base_link.merge("icons" => [{ "mimeType" => "image/png" }])]),
               InvalidResult, "$.content[0].icons[0].src", "resource_link icon src required")
assert_failure(validate_content([base_link.merge("icons" => [{ "src" => "s", "theme" => "sepia" }])]),
               InvalidResult, "$.content[0].icons[0].theme", "resource_link icon theme enum")
assert_failure(validate_content([base_link.merge("icons" => [{ "src" => "s", "sizes" => "48x48" }])]),
               InvalidResult, "$.content[0].icons[0].sizes", "resource_link icon sizes array")
assert_failure(validate_content([base_link.merge("mimeType" => "")]),
               InvalidResult, "$.content[0].mimeType", "resource_link mimeType non-empty")
assert_failure(validate_content([base_link.merge("mimeType" => 5)]),
               InvalidResult, "$.content[0].mimeType", "resource_link mimeType string")
assert_failure(validate_content([base_link.merge("size" => -1)]),
               InvalidResult, "$.content[0].size", "resource_link negative size rejected")
assert_failure(validate_content([base_link.merge("size" => 1.5)]),
               InvalidResult, "$.content[0].size", "resource_link float size rejected")
assert_failure(validate_content([base_link.merge("size" => "10")]),
               InvalidResult, "$.content[0].size", "resource_link string size rejected")
assert_failure(validate_content([base_link.merge("size" => true)]),
               InvalidResult, "$.content[0].size", "resource_link boolean size rejected")
assert_failure(validate_content([base_link.merge("annotations" => [])]),
               InvalidResult, "$.content[0].annotations", "resource_link annotations object")
assert_failure(validate_content([base_link.merge("_meta" => "x")]),
               InvalidResult, "$.content[0]._meta", "resource_link meta object")
assert_failure(validate_content([base_link.merge("futureMember" => 1)]),
               Unsupported, "$.content[0].futureMember", "resource_link unknown member Unsupported")

# embedded resource text/blob
base_embedded_text = { "type" => "resource",
                       "resource" => { "uri" => "u", "text" => "t" } }
base_embedded_blob = { "type" => "resource",
                       "resource" => { "uri" => "u", "blob" => "AAAA" } }
assert_failure(validate_content([{ "type" => "resource" }]),
               InvalidResult, "$.content[0].resource", "embedded resource required")
assert_failure(validate_content([{ "type" => "resource", "resource" => "x" }]),
               InvalidResult, "$.content[0].resource", "embedded resource object required")
assert_failure(validate_content([{ "type" => "resource",
                                   "resource" => { "uri" => "u", "text" => "t", "blob" => "AAAA" } }]),
               InvalidResult, "$.content[0].resource",
               "embedded resource with both text and blob rejected")
assert_failure(validate_content([{ "type" => "resource", "resource" => { "uri" => "u" } }]),
               InvalidResult, "$.content[0].resource",
               "embedded resource with neither text nor blob rejected")
assert_failure(validate_content([{ "type" => "resource", "resource" => { "text" => "t" } }]),
               InvalidResult, "$.content[0].resource.uri", "embedded resource uri required")
assert_failure(validate_content([{ "type" => "resource",
                                   "resource" => { "uri" => "", "text" => "t" } }]),
               InvalidResult, "$.content[0].resource.uri", "embedded resource uri non-empty")
assert_failure(validate_content([{ "type" => "resource",
                                   "resource" => { "uri" => "u", "mimeType" => "",
                                                   "text" => "t" } }]),
               InvalidResult, "$.content[0].resource.mimeType",
               "embedded resource mimeType non-empty")
assert_failure(validate_content([{ "type" => "resource",
                                   "resource" => { "uri" => "u", "text" => 5 } }]),
               InvalidResult, "$.content[0].resource.text", "embedded resource text string")
assert_failure(validate_content([{ "type" => "resource",
                                   "resource" => { "uri" => "u", "blob" => 5 } }]),
               InvalidResult, "$.content[0].resource.blob", "embedded resource blob string")
assert_failure(validate_content([{ "type" => "resource",
                                   "resource" => { "uri" => "u", "text" => "t",
                                                   "annotations" => {} } }]),
               Unsupported, "$.content[0].resource.annotations",
               "resource contents unknown member annotations Unsupported")
assert_failure(validate_content([{ "type" => "resource",
                                   "resource" => base_embedded_text["resource"].merge("extra" => 1) }]),
               Unsupported, "$.content[0].resource.extra",
               "embedded text resource unknown member Unsupported")
assert_failure(validate_content([{ "type" => "resource",
                                   "resource" => base_embedded_blob["resource"].merge("extra" => 1) }]),
               Unsupported, "$.content[0].resource.extra",
               "embedded blob resource unknown member Unsupported")
assert_failure(validate_content([base_embedded_text.merge("annotations" => 5)]),
               InvalidResult, "$.content[0].annotations", "embedded annotations object required")
assert_failure(validate_content([base_embedded_text.merge("_meta" => 5)]),
               InvalidResult, "$.content[0]._meta", "embedded meta object required")
assert_failure(validate_content([base_embedded_text.merge("futureMember" => 5)]),
               Unsupported, "$.content[0].futureMember", "embedded unknown block member Unsupported")

# --- annotations bounds and _meta rules --------------------------------

# allowed boundaries
[{ "audience" => ["user"] }, { "audience" => ["assistant"] }, { "audience" => [] },
 { "priority" => 0 }, { "priority" => 1 }, { "priority" => 0.0 },
 { "priority" => 1.0 }, { "lastModified" => "" },
 { "lastModified" => "not-a-timestamp" }].each_with_index do |annotations, index|
  out = validate_content([{ "type" => "image", "data" => "", "mimeType" => "x/y",
                            "annotations" => annotations }])
  assert_equal(Payload::CallToolResult, out.class, "annotation boundary #{index} accepted")
end

[
  [{ "audience" => ["system"] }, "$.content[0].annotations.audience[0]"],
  [{ "audience" => "user" }, "$.content[0].annotations.audience"],
  [{ "audience" => [1] }, "$.content[0].annotations.audience[0]"],
  [{ "priority" => -0.1 }, "$.content[0].annotations.priority"],
  [{ "priority" => 1.1 }, "$.content[0].annotations.priority"],
  [{ "priority" => "high" }, "$.content[0].annotations.priority"],
  [{ "priority" => Float::NAN }, "$.content[0].annotations.priority"],
  [{ "priority" => Float::INFINITY }, "$.content[0].annotations.priority"],
  [{ "lastModified" => 5 }, "$.content[0].annotations.lastModified"]
].each_with_index do |pair, index|
  annotations, path = pair
  assert_failure(validate_content([{ "type" => "audio", "data" => "", "mimeType" => "x/y",
                                    "annotations" => annotations }]),
                 InvalidResult, path, "annotation boundary #{index} rejected")
end
assert_failure(validate_content([{ "type" => "resource_link", "name" => "n", "uri" => "u",
                                   "annotations" => { "futureAnnotation" => true } }]),
               Unsupported, "$.content[0].annotations.futureAnnotation",
               "unknown annotation member Unsupported on resource_link")

# _meta: String-keyed JSON object, unknown keys passed through
meta_ok = validate_content([{ "type" => "image", "data" => "Zg==", "mimeType" => "x/y",
                              "_meta" => { "a" => { "nested" => [1, "x", false] } } }])
assert_equal({ "a" => { "nested" => [1, "x", false] } }, meta_ok.content[0].meta,
             "_meta string-keyed object preserved on image")
assert_failure(validate_content([{ "type" => "image", "data" => "Zg==", "mimeType" => "x/y",
                                   "_meta" => { 1 => "x" } }]),
               InvalidResult, "$.content[0]._meta", "non-string _meta key rejected")
assert_failure(validate_content([{ "type" => "resource",
                                   "resource" => { "uri" => "u", "text" => "",
                                                   "_meta" => { :sym => 1 } } }]),
               InvalidResult, "$.content[0].resource._meta",
               "non-string embedded resource _meta key rejected")
assert_failure(validate_content([{ "type" => "image", "data" => "Zg==", "mimeType" => "x/y",
                                   "_meta" => { "nested" => { 1 => 2 } } }]),
               InvalidResult, "$.content[0]", "nested non-string _meta key rejected")
assert_failure(validate_content([{ "type" => "image", "data" => "Zg==", "mimeType" => "x/y",
                                   "_meta" => { "nested" => Object.new } }]),
               InvalidResult, "$.content[0]", "non-JSON _meta value rejected")


# --- base64 syntax/padding/whitespace ----------------------------------

valid_base64 = ["", "AA==", "AAA=", "AAAA", "Zg==", "Zm8=", "Zm9v", "/+8="]
valid_base64.each_with_index do |data, index|
  %w[image audio].each do |type|
    out = validate_content([{ "type" => type, "data" => data, "mimeType" => "x/y" }])
    assert_equal(Payload::CallToolResult, out.class,
                 "valid base64 #{index} accepted for #{type}")
  end
  blob = validate_content(
    [{ "type" => "resource", "resource" => { "uri" => "u", "blob" => data } }]
  )
  assert_equal(Payload::CallToolResult, blob.class,
               "valid base64 #{index} accepted for embedded blob")
end

invalid_base64 = [
  "Zg", "Zg=", "Zg===", "====", "Z===", "A===", "Zg=A", "Zg=a",
  "AB==", "AAB=", "Zg==AAAA", "Zg==Zg==", "AAA=AAAA", "AA==AA==",
  "Zm9v\n", "Zm9v ", "Zm9v\t", "Zm9-v", "Zm9_v",
  "Zm9v!", "Zm\n9v", "日本語"
]
invalid_base64.each_with_index do |data, index|
  assert_failure(validate_content([{ "type" => "image", "data" => data,
                                     "mimeType" => "image/png" }]),
                 InvalidResult, "$.content[0].data",
                 "invalid image base64 #{index} rejected")
  assert_failure(validate_content([{ "type" => "audio", "data" => data,
                                     "mimeType" => "audio/wav" }]),
                 InvalidResult, "$.content[0].data",
                 "invalid audio base64 #{index} rejected")
  assert_failure(validate_content(
                   [{ "type" => "resource", "resource" => { "uri" => "u", "blob" => data } }]
                 ),
                 InvalidResult, "$.content[0].resource.blob",
                 "invalid embedded blob base64 #{index} rejected")
end

# --- content bounds -----------------------------------------------------

# Block count: exactly MAX_CONTENT_BLOCKS accepted, one more rejected.
blocks_at_limit = []
i = 0
while i < Payload::MAX_CONTENT_BLOCKS
  blocks_at_limit << { "type" => "text", "text" => "" }
  i += 1
end
at_limit = validate_content(blocks_at_limit)
assert_equal(Payload::MAX_CONTENT_BLOCKS, at_limit.content.length,
             "exactly MAX_CONTENT_BLOCKS blocks accepted")
blocks_over_limit = blocks_at_limit + [{ "type" => "text", "text" => "" }]
assert_failure(validate_content(blocks_over_limit),
               InvalidResult, "$.content",
               "MAX_CONTENT_BLOCKS + 1 blocks rejected")

# Per-block size: exact limit accepted, one byte over rejected.
empty_text_block_bytes = Codec.encode({ "type" => "text", "text" => "" }).bytesize
at_block_text_length = Payload::MAX_CONTENT_BLOCK_BYTES - empty_text_block_bytes
exact_block_result = validate_content(
  [{ "type" => "text", "text" => "x" * at_block_text_length }]
)
assert_equal(at_block_text_length, exact_block_result.content[0].text.bytesize,
             "text block exactly at MAX_CONTENT_BLOCK_BYTES accepted")
assert_equal(Payload::MAX_CONTENT_BLOCK_BYTES,
             Codec.encode(exact_block_result.content[0].to_h).bytesize,
             "exact block serializes to MAX_CONTENT_BLOCK_BYTES")
over_block_result = validate_content(
  [{ "type" => "text", "text" => "x" * (at_block_text_length + 1) }]
)
assert_failure(over_block_result, InvalidResult, "$.content[0]",
               "text block one byte over MAX_CONTENT_BLOCK_BYTES rejected")

# A single arbitrarily large exact-JSON block (and a heavily escaped string
# whose raw bytes fit but encoded JSON exceeds the cap) is rejected by the
# bounded walker before any whole-block JSON encoding/generation.
huge_text = "x" * (Payload::MAX_CONTENT_BLOCK_BYTES * 3)
assert_failure(validate_content([{ "type" => "text", "text" => huge_text }]),
               InvalidResult, "$.content[0]",
               "single 3 MiB over-limit block rejected before encoding")
escaped_over = "\\\"" * (Payload::MAX_CONTENT_BLOCK_BYTES / 3)
assert_failure(validate_content([{ "type" => "text", "text" => escaped_over }]),
               InvalidResult, "$.content[0]",
               "heavily escaped over-limit block rejected by bounded accounting")

# Base64 block boundary: largest canonical padded-free base64 fits, one
# quartet more exceeds the block bound.
empty_image_bytes = Codec.encode(
  { "type" => "image", "data" => "", "mimeType" => "image/png" }
).bytesize
base64_quartets = (Payload::MAX_CONTENT_BLOCK_BYTES - empty_image_bytes) / 4
image_at_limit_data = "AAAA" * base64_quartets
image_at_limit_result = validate_content(
  [{ "type" => "image", "data" => image_at_limit_data, "mimeType" => "image/png" }]
)
assert_equal(Payload::CallToolResult, image_at_limit_result.class,
             "image base64 near block bound accepted")
assert(Codec.encode(image_at_limit_result.content[0].to_h).bytesize <=
       Payload::MAX_CONTENT_BLOCK_BYTES,
       "image base64 near block bound fits MAX_CONTENT_BLOCK_BYTES")
image_over_limit_result = validate_content(
  [{ "type" => "image", "data" => image_at_limit_data + "AAAA",
     "mimeType" => "image/png" }]
)
assert_failure(image_over_limit_result, InvalidResult, "$.content[0]",
               "image base64 over block bound rejected")

# Content total size: exact MAX_CONTENT_TOTAL_BYTES accepted, one byte
# over rejected while each block stays within MAX_CONTENT_BLOCK_BYTES.
# An array of four blocks adds '[' ']' and three commas (5 bytes).
array_overhead = 5
exact_first_bytes = Payload::MAX_CONTENT_BLOCK_BYTES - array_overhead
exact_first_text = exact_first_bytes - empty_text_block_bytes
full_block_text = Payload::MAX_CONTENT_BLOCK_BYTES - empty_text_block_bytes
exact_total_blocks = [
  { "type" => "text", "text" => "x" * exact_first_text },
  { "type" => "text", "text" => "x" * full_block_text },
  { "type" => "text", "text" => "x" * full_block_text },
  { "type" => "text", "text" => "x" * full_block_text }
]
exact_total = validate_content(exact_total_blocks)
assert_equal(Payload::CallToolResult, exact_total.class,
             "content exactly at MAX_CONTENT_TOTAL_BYTES accepted")
assert_equal(Payload::MAX_CONTENT_TOTAL_BYTES,
             Codec.encode(exact_total.to_h["content"]).bytesize,
             "exact content serializes to MAX_CONTENT_TOTAL_BYTES")

over_total_first_text = exact_first_text + 1
over_total_blocks = [
  { "type" => "text", "text" => "x" * over_total_first_text },
  { "type" => "text", "text" => "x" * full_block_text },
  { "type" => "text", "text" => "x" * full_block_text },
  { "type" => "text", "text" => "x" * full_block_text }
]
assert_failure(validate_content(over_total_blocks),
               InvalidResult, "$.content",
               "content one byte over MAX_CONTENT_TOTAL_BYTES rejected")

# Many blocks (within MAX_CONTENT_BLOCKS and per-block bound) whose
# accumulated array exceeds the total bound reject without generating
# a combined 256-block array string.
many_over_total = []
i = 0
while i < 256
  many_over_total << { "type" => "text", "text" => "w" * 20_000 }
  i += 1
end
assert_failure(validate_content(many_over_total),
               InvalidResult, "$.content",
               "256 blocks over MAX_CONTENT_TOTAL_BYTES rejected")

# --- frozen module-owned copies and domain admission -------------------

raw_data = String.new("Zg==")
raw_uri = String.new("file:///docs/note.txt")
raw_text = String.new("embedded text")
raw_blob = String.new("AAAA")
raw_name = String.new("guide")
raw_value = {
  "content" => [
    { "type" => "image", "data" => raw_data, "mimeType" => "image/png",
      "annotations" => { "audience" => ["user"] }, "_meta" => { "k" => 1 } },
    { "type" => "audio", "data" => String.new("Zm9v"), "mimeType" => "audio/wav" },
    { "type" => "resource_link", "name" => raw_name, "uri" => String.new("u"),
      "icons" => [{ "src" => String.new("s") }] },
    { "type" => "resource",
      "resource" => { "uri" => raw_uri, "mimeType" => "text/plain", "text" => raw_text } },
    { "type" => "resource",
      "resource" => { "uri" => String.new("file:///blob"), "blob" => raw_blob } }
  ],
  "structuredContent" => { "copy" => true }
}
frozen_result = Payload.validate_call_tool_result(raw_value)
assert_frozen_value(frozen_result, "CallToolResult")
assert_frozen_value(frozen_result.content, "content array")
assert_frozen_value(frozen_result.content[0], "ImageContent")
assert_frozen_value(frozen_result.content[0].data, "ImageContent data")
assert_frozen_value(frozen_result.content[0].mime_type, "ImageContent mime_type")
assert_frozen_value(frozen_result.content[0].annotations, "ImageContent annotations")
assert_frozen_value(frozen_result.content[0].annotations.audience, "annotations audience")
assert_frozen_value(frozen_result.content[0].annotations.audience[0], "annotations entry")
assert_frozen_value(frozen_result.content[0].meta, "ImageContent meta")
assert_frozen_value(frozen_result.content[1], "AudioContent")
assert_frozen_value(frozen_result.content[2], "ResourceLink")
assert_frozen_value(frozen_result.content[2].name, "ResourceLink name")
assert_frozen_value(frozen_result.content[2].icons, "ResourceLink icons")
assert_frozen_value(frozen_result.content[2].icons[0], "ResourceLink Icon")
assert_frozen_value(frozen_result.content[2].icons[0].src, "ResourceLink icon src")
assert_frozen_value(frozen_result.content[3].resource, "EmbeddedResource resource")
assert_frozen_value(frozen_result.content[3].resource.uri, "TextResourceContents uri")
assert_frozen_value(frozen_result.content[3].resource.text, "TextResourceContents text")
assert_frozen_value(frozen_result.content[4].resource.blob, "BlobResourceContents blob")
assert_frozen_value(frozen_result.structured_content, "structuredContent copy")

# Caller mutation of the original mutable String values after validation
# cannot change the validated module-owned copies.
raw_data.replace("AA==")
raw_uri.replace("file:///changed")
raw_text.replace("changed")
raw_blob.replace("BBBB")
raw_name.replace("changed")
raw_value["content"] = []
assert_equal("Zg==", frozen_result.content[0].data,
             "caller data string mutation cannot change validated image")
assert_equal("guide", frozen_result.content[2].name,
             "caller resource_link name mutation cannot change validated link")
assert_equal("file:///docs/note.txt", frozen_result.content[3].resource.uri,
             "caller resource uri mutation cannot change validated resource")
assert_equal("embedded text", frozen_result.content[3].resource.text,
             "caller resource text mutation cannot change validated resource")
assert_equal("AAAA", frozen_result.content[4].resource.blob,
             "caller resource blob mutation cannot change validated resource")

# Domain admission: subclasses/spoofs/non-string keys/cycles fail closed.
class ContentHashSubclass < Hash; end
class ContentArraySubclass < Array; end
class ContentStringSubclass < String; end
class ContentSpoof
  def is_a?(_klass)
    true
  end
end

assert_failure(Payload.validate_call_tool_result(ContentHashSubclass.new),
               InvalidResult, "$", "Hash subclass result rejected")
assert_failure(Payload.validate_call_tool_result(
                 { "content" => ContentArraySubclass.new }
               ),
               InvalidResult, "$.content", "Array subclass content rejected")
assert_failure(validate_content(
                 [{ "type" => "image",
                    "data" => ContentStringSubclass.new("Zg=="),
                    "mimeType" => "image/png" }]
               ),
               InvalidResult, "$.content[0].data", "String subclass base64 rejected")
assert_failure(validate_content(
                 [{ "type" => "resource_link",
                    "name" => ContentStringSubclass.new("n"), "uri" => "u" }]
               ),
               InvalidResult, "$.content[0].name", "String subclass resource_link name rejected")
assert_failure(validate_content(
                 [{ "type" => "resource",
                    "resource" => { "uri" => ContentStringSubclass.new("u"),
                                    "text" => "t" } }]
               ),
               InvalidResult, "$.content[0].resource.uri",
               "String subclass embedded resource uri rejected")
assert_failure(validate_content([ContentHashSubclass.new]),
               InvalidResult, "$.content[0]", "Hash subclass content block rejected")
assert_failure(validate_content([ContentSpoof.new]),
               InvalidResult, "$.content[0]", "is_a? spoof is not a content block")
assert_failure(validate_content([{ "type" => "image", "data" => "Zg==",
                                   "mimeType" => "x/y",
                                   "annotations" => ContentHashSubclass.new }]),
               InvalidResult, "$.content[0].annotations",
               "Hash subclass annotations rejected")
assert_failure(validate_content([{ "type" => "image", "data" => "Zg==",
                                   "mimeType" => "x/y",
                                   "_meta" => ContentHashSubclass.new }]),
               InvalidResult, "$.content[0]._meta", "Hash subclass _meta rejected")
assert_failure(validate_content([{ "type" => "resource",
                                   "resource" => ContentHashSubclass.new }]),
               InvalidResult, "$.content[0].resource",
               "Hash subclass embedded resource rejected")

# Nested Hash/Array/String subclasses inside _meta must be rejected by the
# public payload validator itself (not only later by Boundary isolation):
# JSONCodec's case-based checks match subclasses, so the bounded exact-class
# content walker must enforce exact classes at every depth.
nested_sub_hash = ContentHashSubclass.new
nested_sub_hash["x"] = 1
nested_sub_array = ContentArraySubclass.new
nested_sub_array << 1
nested_sub_string = ContentStringSubclass.new("s")
[nested_sub_hash, nested_sub_array, nested_sub_string].each_with_index do |nested, index|
  assert_failure(validate_content([{ "type" => "text", "text" => "x",
                                     "_meta" => { "nested" => nested } }]),
                 InvalidResult, "$.content[0]",
                 "nested _meta subclass #{index} rejected by payload validator")
end

cyclic_meta = {}
cyclic_meta["self"] = cyclic_meta
assert_failure(validate_content(
                 [{ "type" => "text", "text" => "x", "_meta" => cyclic_meta }]
               ),
               InvalidResult, "$.content[0]",
               "cyclic _meta rejected fail-closed as InvalidResult")
puts "content_blocks: PASS"
