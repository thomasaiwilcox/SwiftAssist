#!/usr/bin/env ruby
# frozen_string_literal: true

require "json"

RULES_BY_FAMILY = {
  "concurrency" => %w[
    actor-reentrancy-issue fire-and-forget-task task-detached unowned-async
    unowned-capture unstructured-task weak-self-capture
  ],
  "architecture" => %w[
    combine-retain-cycle coupling-metrics dead-code escaping-reference god-class weak-delegate
  ],
  "performance" => %w[
    arc-churn container-in-loop copy-on-write hot-path-validation large-value-type
    protocol-existential regex-compilation-in-loop repeated-allocation string-concatenation-loop
  ],
  "security" => %w[
    concealed-error dynamic-cast hardcoded-secrets resource-leak sensitive-logging
    sql-injection-pattern swallowed-error try-optional-usage
  ],
  "testing" => %w[
    assertion-coverage deterministic-code flaky-test-pattern swiftui-view-body-complexity test-isolation
  ]
}.transform_values { |rules| rules.sort.freeze }.freeze

def fail_verification(message)
  warn "Northstar advisory verification failed: #{message}"
  exit 1
end

unless (3..4).cover?(ARGV.length)
  warn "usage: #{$PROGRAM_NAME} /path/to/report.json /path/to/snapshot family [rule]"
  exit 64
end

report_path = File.realpath(ARGV.fetch(0))
snapshot_root = File.realpath(ARGV.fetch(1))
family = ARGV.fetch(2)
expected_rules = RULES_BY_FAMILY[family] || fail_verification("unknown family #{family}")
if ARGV[3]
  selected_rule = ARGV.fetch(3)
  unless expected_rules.include?(selected_rule)
    fail_verification("rule #{selected_rule} does not belong to #{family}")
  end
  expected_rules = [selected_rule]
end
report = JSON.parse(File.read(report_path))

fail_verification("unexpected schema") unless report["schemaVersion"] == 3
fail_verification("unexpected format") unless report["format"] == "strictswift-json"
findings = report.fetch("violations")
advisories = findings.select { |finding| finding["evidence"] == "advisory" }

unless advisories.length == findings.length
  fail_verification("advisory family report contains non-advisory findings")
end

unless advisories.all? { |finding| finding["gateable"] == false && finding["severity"] != "error" }
  fail_verification("advisory findings must be non-gateable and non-error")
end
unless advisories.map { |finding| finding["id"] }.uniq.length == advisories.length
  fail_verification("duplicate advisory stable IDs")
end

unexpected_rules = advisories.map { |finding| finding.fetch("ruleId") }.uniq - expected_rules
fail_verification("unexpected advisory rules: #{unexpected_rules.sort.inspect}") unless unexpected_rules.empty?

root_prefix = snapshot_root + File::SEPARATOR
advisories.each do |finding|
  location = finding.fetch("location")
  path = File.realpath(location.fetch("file"))
  fail_verification("finding escaped snapshot: #{path}") unless path.start_with?(root_prefix)
  lines = File.readlines(path)
  line = location.fetch("line")
  fail_verification("out-of-range location: #{path}:#{line}") unless line.between?(1, lines.length)
end

counts = expected_rules.to_h { |rule| [rule, 0] }
advisories.each { |finding| counts[finding.fetch("ruleId")] += 1 }
puts JSON.generate({ family: family, findings: advisories.length, counts: counts })
