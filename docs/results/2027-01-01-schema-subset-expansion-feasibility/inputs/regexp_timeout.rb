# frozen_string_literal: true
# Isolated probe: Regexp.timeout availability, timeout enforcement on a
# long match, and bounded catastrophic-pattern behavior. The run is
# wrapped in an external deadline by the evidence harness; the
# pathological match runs only when the timeout API is present and
# verified enforced on the long-match control, otherwise it is skipped
# rather than run unbounded.

api = false
begin
  Regexp.timeout = 0.05
  api = true
rescue StandardError
  api = false
end
puts "timeout_api=#{api}"

if api
  getter = "error"
  begin
    value = Regexp.timeout
    if value.nil?
      getter = "nil"
    elsif value.is_a?(Numeric)
      getter = "numeric"
    else
      getter = "other"
    end
  rescue StandardError
    getter = "error"
  end
  puts "timeout_getter=#{getter}"

  enforced = false
  begin
    Regexp.timeout = 0.000001
    long = "a" * 200_000
    Regexp.new("^[a-z]+$").match?(long)
  rescue StandardError
    enforced = true
  end
  puts "timeout_enforced=#{enforced}"

  if getter == "numeric" && enforced
    bounded = false
    begin
      Regexp.timeout = 0.05
      re = Regexp.new("(a|aa)+$")
      re.match?("a" * 5_000 + "b")
    rescue StandardError
      bounded = true
    end
    puts "pathological_bounded=#{bounded}"
  else
    puts "pathological_bounded=skipped"
  end
else
  puts "timeout_getter=skipped"
  puts "timeout_enforced=skipped"
  puts "pathological_bounded=skipped"
end
