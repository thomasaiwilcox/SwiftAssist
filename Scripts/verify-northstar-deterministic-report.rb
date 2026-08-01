#!/usr/bin/env ruby
# frozen_string_literal: true

require "digest"
require "json"

EXPECTED_COUNTS = {
  "cyclomatic-complexity" => 162,
  "force-unwrap" => 13,
  "function-length" => 327,
  "unsafe-documentation" => 13
}.freeze
EXPECTED_MANIFEST_SHA256 = "8a3c5271d2a3f21297f3644e852709c8a9090934f573d48d6f02e83150729ef8"
EXPECTED_COMPILER_ABSTENTIONS = %w[
  actor-isolation
  critical-section-await
  data-race
  deprecated-api
  exclusive-access
  global-state
  main-actor-blocking
  main-thread-ui
  mutable-static
  non-sendable-capture
].freeze

def fail_verification(message)
  warn "Northstar deterministic adjudication failed: #{message}"
  exit 1
end

def valid_safety_comment?(line)
  comment = line.strip
  return false unless comment.start_with?("//")

  comment = comment.delete_prefix("//").strip
  return false unless comment.start_with?("SAFETY:")

  !comment.delete_prefix("SAFETY:").strip.empty?
end

unless ARGV.length == 2
  warn "usage: #{$PROGRAM_NAME} /path/to/strictswift-northstar.json /path/to/snapshot"
  exit 64
end

report_path = File.realpath(ARGV.fetch(0))
snapshot_root = File.realpath(ARGV.fetch(1))
sources_root = File.join(snapshot_root, "Sources") + File::SEPARATOR
report = JSON.parse(File.read(report_path))
findings = report.fetch("violations")

fail_verification("unexpected schema") unless report["schemaVersion"] == 3
fail_verification("unexpected format") unless report["format"] == "strictswift-json"
fail_verification("duplicate stable IDs") unless findings.map { |finding| finding["id"] }.uniq.length == findings.length
fail_verification("unexpected evidence tier") unless findings.all? do |finding|
  finding["evidence"] == "deterministic" && finding["gateable"] == true && finding["severity"] == "warning"
end

counts = findings.group_by { |finding| finding["ruleId"] }.transform_values(&:length)
fail_verification("finding counts changed: #{counts.inspect}") unless counts == EXPECTED_COUNTS

findings.each do |finding|
  location = finding.fetch("location")
  file = File.realpath(location.fetch("file"))
  fail_verification("finding escaped archived Sources: #{file}") unless file.start_with?(sources_root)

  lines = File.readlines(file)
  line = location.fetch("line")
  fail_verification("out-of-range location: #{file}:#{line}") unless line.between?(1, lines.length)
  fail_verification("missing matched construct: #{finding["id"]}") if finding["matchedConstruct"].to_s.empty?

  case finding.fetch("ruleId")
  when "function-length"
    line_count = finding.dig("supportingContext", "lineCount").to_i
    maximum = finding.dig("supportingContext", "maximum").to_i
    fail_verification("invalid function-length evidence: #{finding["id"]}") unless line_count > maximum
  when "cyclomatic-complexity"
    complexity = finding.dig("supportingContext", "complexity").to_i
    maximum = finding.dig("supportingContext", "maximum").to_i
    fail_verification("invalid complexity evidence: #{finding["id"]}") unless complexity > maximum
  when "force-unwrap"
    expression = finding.dig("context", "expression").to_s
    source = File.read(file)
    fail_verification("force-unwrap construct not present: #{finding["id"]}") if expression.empty? || !source.include?("#{expression}!")
    unless finding["matchedConstruct"] == "#{expression.strip}!"
      fail_verification("force-unwrap construct is not exact: #{finding["id"]}")
    end
  when "unsafe-documentation"
    expression = finding.dig("context", "expression").to_s
    fail_verification("unsafe construct not present: #{finding["id"]}") if expression.empty? || !File.read(file).include?(expression)
    fail_verification("unsafe construct is not exact: #{finding["id"]}") unless finding["matchedConstruct"] == expression
    previous_line = line > 1 ? lines.fetch(line - 2) : ""
    fail_verification("documented unsafe construct was reported: #{finding["id"]}") if valid_safety_comment?(previous_line)
  end
end

portable_manifest = findings.sort_by { |finding| finding["id"] }.map do |finding|
  location = finding.fetch("location")
  relative_file = File.realpath(location.fetch("file")).delete_prefix(snapshot_root + File::SEPARATOR)
  [
    finding["id"], finding["ruleId"], relative_file,
    location["line"], location["column"], finding["message"]
  ].join("|")
end.join("\n")
manifest_hash = Digest::SHA256.hexdigest(portable_manifest)
fail_verification("manifest changed: #{manifest_hash}") unless manifest_hash == EXPECTED_MANIFEST_SHA256

compiler_abstentions = report.fetch("skippedRules", []).select do |skipped|
  skipped.fetch("missingCapabilities", []).include?("compiler")
end.map { |skipped| skipped.fetch("ruleId") }.sort
unless compiler_abstentions == EXPECTED_COMPILER_ABSTENTIONS
  fail_verification("compiler abstentions changed: #{compiler_abstentions.inspect}")
end

puts "Northstar deterministic report verified: #{findings.length} findings, manifest #{manifest_hash}"
