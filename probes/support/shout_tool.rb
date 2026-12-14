# frozen_string_literal: true

# Consumer-defined tool for probes/registration.rb (M0-D, issue #5).
#
# This file is the entire cost of adding a third tool: one class with the
# fixed `call(arguments)` signature and a `register` call at the consumer
# site. No registry, dispatch, or library code is edited.

class ShoutTool
  def call(arguments)
    raise ArgumentError, "shout expects an object" unless arguments.is_a?(Hash)
    raise ArgumentError, "shout expects string text" unless arguments["text"].is_a?(String)
    raise RangeError, "shout text too long" if arguments["text"].length > 16

    {"content" => [{"type" => "text", "text" => "shout:#{arguments["text"].upcase}!"}]}
  end
end
