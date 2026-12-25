#!/usr/bin/env ruby
# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "open3"
require "pathname"
require "tmpdir"
require "time"

def fail_verification(message)
  warn "CLT runtime smoke receipt: #{message}"
  exit 1
end

def exact_keys(value, expected, label)
  fail_verification("#{label} must be an object") unless value.is_a?(Hash)
  actual = value.keys.sort
  expected = expected.sort
  fail_verification("#{label} keys mismatch: expected #{expected.inspect}, got #{actual.inspect}") unless actual == expected
  value
end

def positive_integer(value, label)
  integer = Integer(value)
  fail_verification("#{label} must be positive") unless integer.positive?
  integer
rescue ArgumentError, TypeError
  fail_verification("#{label} must be an integer")
end

def digest(value, label)
  fail_verification("#{label} must be a SHA-256 digest") unless value.is_a?(String) && value.match?(/\A[0-9a-f]{64}\z/)
  value
end

def read_regular_file(path, label)
  stat = File.lstat(path)
  fail_verification("#{label} must be a non-symlink, single-link regular file") unless stat.file? && !stat.symlink? && stat.nlink == 1
  File.open(path, File::RDONLY | File::NOFOLLOW) do |file|
    before = file.stat
    bytes = file.read
    after = file.stat
    identity = ->(entry) { [entry.dev, entry.ino, entry.size, entry.mtime.to_r, entry.ctime.to_r, entry.nlink] }
    fail_verification("#{label} changed while it was read") unless identity.call(before) == identity.call(after)
    bytes
  end
rescue Errno::ENOENT
  fail_verification("#{label} is missing: #{path}")
rescue SystemCallError => error
  fail_verification("#{label} could not be read: #{error.message}")
end

def capture(*argv)
  output, error, status = Open3.capture3(*argv)
  fail_verification("#{argv.join(' ')} failed: #{error.strip}") unless status.success?
  output.strip
end

usage = "usage: verify_clt_runtime_smoke_receipt.rb <source-root> <receipt.json> <log> [expected-source-fingerprint]"
fail_verification(usage) unless (3..4).cover?(ARGV.length)

root = Pathname(ARGV.fetch(0)).expand_path
receipt_path = Pathname(ARGV.fetch(1)).expand_path
log_path = Pathname(ARGV.fetch(2)).expand_path
expected_fingerprint = ARGV[3]
fail_verification("source root is not a directory") unless root.directory?

receipt_bytes = read_regular_file(receipt_path, "receipt")
log_bytes = read_regular_file(log_path, "log")
begin
  receipt = JSON.parse(receipt_bytes)
rescue JSON::ParserError => error
  fail_verification("receipt JSON is invalid: #{error.message}")
end

exact_keys(
  receipt,
  %w[cases command compiler dependency inventory log receipt_type result schema_version source toolchain],
  "receipt"
)
fail_verification("schema_version must be 1") unless receipt["schema_version"] == 1
unless receipt["receipt_type"] == "chronicle_clt_runtime_smoke_execution"
  fail_verification("receipt_type mismatch")
end

command = exact_keys(
  receipt["command"],
  %w[isolated_runtime_environment runner runtime_harness semantic_mode],
  "command"
)
fail_verification("command.runner mismatch") unless command["runner"] == "script/run_clt_runtime_smoke.sh"
unless command["runtime_harness"] == "script/support/clt_runtime_smoke_main.swift"
  fail_verification("command.runtime_harness mismatch")
end
unless command["semantic_mode"] == "fresh_full_production_module"
  fail_verification("command.semantic_mode mismatch")
end
unless command["isolated_runtime_environment"] == true
  fail_verification("command.isolated_runtime_environment must be true")
end

compiler = exact_keys(
  receipt["compiler"],
  %w[configuration fresh_module_cache swift_language_version swift_semantic_flags target],
  "compiler"
)
unless compiler["configuration"] == "release_conditions_clt_supplement"
  fail_verification("compiler.configuration mismatch")
end
unless compiler["swift_language_version"] == "5" && compiler["fresh_module_cache"] == true
  fail_verification("compiler language or module-cache semantics mismatch")
end
expected_swift_flags = [
  "-default-isolation=MainActor",
  "-enable-bare-slash-regex",
  "-enable-upcoming-feature=MemberImportVisibility",
  "-enable-upcoming-feature=DisableOutwardActorInference",
  "-enable-upcoming-feature=InferSendableFromCaptures",
  "-enable-upcoming-feature=GlobalActorIsolatedTypesUsability",
  "-enable-upcoming-feature=InferIsolatedConformances",
  "-enable-upcoming-feature=NonisolatedNonsendingByDefault",
  "-warnings-as-errors"
]
unless compiler["swift_semantic_flags"] == expected_swift_flags
  fail_verification("compiler.swift_semantic_flags mismatch")
end

result = exact_keys(receipt["result"], %w[exit_code finished_at started_at], "result")
fail_verification("result.exit_code must be 0") unless result["exit_code"] == 0
begin
  started_at = Time.iso8601(result.fetch("started_at"))
  finished_at = Time.iso8601(result.fetch("finished_at"))
rescue ArgumentError, TypeError, KeyError => error
  fail_verification("result timestamps are invalid: #{error.message}")
end
fail_verification("result.finished_at precedes result.started_at") if finished_at < started_at

source = exact_keys(
  receipt["source"],
  %w[after before commit dirty fingerprint_schema prepared_manifest_sha256],
  "source"
)
unless source["fingerprint_schema"] == "chronicle-release-source-fingerprint-v1"
  fail_verification("source fingerprint schema mismatch")
end
before = digest(source["before"], "source.before")
after = digest(source["after"], "source.after")
fail_verification("source changed during the smoke run") unless before == after
if expected_fingerprint
  digest(expected_fingerprint, "expected source fingerprint")
  fail_verification("source fingerprint does not match the caller") unless before == expected_fingerprint
end
fingerprint_tool = root.join("script/support/release_source_fingerprint.rb")
current_fingerprint = capture("/usr/bin/ruby", fingerprint_tool.to_s, root.to_s)
fail_verification("receipt does not bind the current source") unless before == current_fingerprint
current_commit = capture("git", "-C", root.to_s, "rev-parse", "HEAD")
fail_verification("source.commit mismatch") unless source["commit"] == current_commit
current_dirty = capture("/usr/bin/ruby", fingerprint_tool.to_s, root.to_s, "--dirty") == "true"
fail_verification("source.dirty mismatch") unless source["dirty"] == current_dirty
prepared_manifest_digest = digest(source["prepared_manifest_sha256"], "source.prepared_manifest_sha256")
Dir.mktmpdir("chronicle-clt-receipt-verify.") do |temporary|
  stage = File.join(temporary, "source")
  FileUtils.mkdir_p(stage)
  preparer = root.join("script/support/prepare_clt_runtime_sources.rb")
  output, error, status = Open3.capture3("/usr/bin/ruby", preparer.to_s, root.to_s, stage)
  fail_verification("source preparation replay failed: #{error.strip}") unless status.success?
  unless Digest::SHA256.hexdigest(output) == prepared_manifest_digest
    fail_verification("prepared source manifest does not match the current source")
  end
end

cases_path = root.join("script/support/clt_runtime_smoke_cases.txt")
expected_cases = File.readlines(cases_path, chomp: true).reject(&:empty?)
fail_verification("runtime case manifest is empty") if expected_cases.empty?
unless expected_cases.all? { |name| name.match?(/\A[a-z0-9][a-z0-9._-]*\z/) }
  fail_verification("runtime case manifest contains an unsafe name")
end
fail_verification("runtime case manifest contains duplicates") unless expected_cases.uniq.length == expected_cases.length
cases = receipt["cases"]
fail_verification("cases must be an array") unless cases.is_a?(Array)
fail_verification("receipt cases do not match the fixed manifest") unless cases == expected_cases

observed_cases = log_bytes.scan(/^CHRONICLE_CLT_RUNTIME_CASE ([a-z0-9][a-z0-9._-]*) PASS$/).flatten
fail_verification("log runtime cases do not match the fixed manifest") unless observed_cases == expected_cases

inventory = exact_keys(
  receipt["inventory"],
  %w[declared_unit_test_methods executed_unit_test_methods objective_c_implementations_compiled production_original_sources_parsed production_swift_sources runtime_case_count sqlite_bridging_header_bound typechecked_unit_test_methods],
  "inventory"
)
production_count = Dir[root.join("Chronicle/**/*.swift").to_s].length
unit_count = Dir[root.join("ChronicleTests/**/*.swift").to_s].sum do |path|
  File.read(path).scan(/^\s*func\s+test[A-Za-z0-9_]*\s*\(/).length
end
fail_verification("inventory.production_swift_sources mismatch") unless positive_integer(inventory["production_swift_sources"], "inventory.production_swift_sources") == production_count
unless positive_integer(inventory["production_original_sources_parsed"], "inventory.production_original_sources_parsed") == production_count
  fail_verification("inventory.production_original_sources_parsed mismatch")
end
unless positive_integer(inventory["declared_unit_test_methods"], "inventory.declared_unit_test_methods") == unit_count
  fail_verification("inventory.declared_unit_test_methods mismatch")
end
unless inventory["executed_unit_test_methods"] == 0
  fail_verification("inventory.executed_unit_test_methods must be 0 for this supplementary runner")
end
unless inventory["typechecked_unit_test_methods"] == 0
  fail_verification("inventory.typechecked_unit_test_methods must be 0 for this supplementary runner")
end
unless inventory["objective_c_implementations_compiled"] == 1 && inventory["sqlite_bridging_header_bound"] == true
  fail_verification("inventory must bind the compiled SQLite Objective-C implementation and bridging header")
end
%w[Chronicle/Support/SQLiteBinding.m Chronicle/Support/SQLiteBinding.h].each do |relative|
  path = root.join(relative)
  fail_verification("required SQLite bridge source is missing: #{relative}") unless path.file? && !path.symlink?
end
fail_verification("inventory.runtime_case_count mismatch") unless positive_integer(inventory["runtime_case_count"], "inventory.runtime_case_count") == expected_cases.length

resolved_path = root.join("Chronicle.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved")
resolved = JSON.parse(File.binread(resolved_path))
sqlcipher_pins = resolved.fetch("pins", []).select { |pin| pin["identity"] == "sqlcipher.swift" }
fail_verification("expected exactly one SQLCipher.swift pin") unless sqlcipher_pins.length == 1
sqlcipher_version = sqlcipher_pins.fetch(0).dig("state", "version")
sqlcipher_revision = sqlcipher_pins.fetch(0).dig("state", "revision")
dependency = exact_keys(
  receipt["dependency"],
  %w[framework_architectures framework_binary_sha256 framework_header_sha256 framework_modulemap_sha256 package_identity package_revision package_version runtime_cipher_version runtime_cipher_version_verified],
  "dependency"
)
fail_verification("dependency.package_identity mismatch") unless dependency["package_identity"] == "sqlcipher.swift"
fail_verification("dependency.package_version mismatch") unless dependency["package_version"] == sqlcipher_version
fail_verification("dependency.package_revision mismatch") unless dependency["package_revision"] == sqlcipher_revision
digest(dependency["framework_binary_sha256"], "dependency.framework_binary_sha256")
digest(dependency["framework_header_sha256"], "dependency.framework_header_sha256")
digest(dependency["framework_modulemap_sha256"], "dependency.framework_modulemap_sha256")
runtime_cipher_version = dependency["runtime_cipher_version"]
unless [sqlcipher_version, "#{sqlcipher_version} community"].include?(runtime_cipher_version)
  fail_verification("dependency.runtime_cipher_version does not match the package pin")
end
unless dependency["runtime_cipher_version_verified"] == true
  fail_verification("dependency.runtime_cipher_version_verified must be true")
end
observed_cipher_versions = log_bytes.scan(/^CHRONICLE_CLT_SQLCIPHER_VERSION ([0-9]+[.][0-9]+[.][0-9]+(?: community)?)$/).flatten
unless observed_cipher_versions == [runtime_cipher_version]
  fail_verification("log SQLCipher runtime version marker mismatch")
end
architectures = dependency["framework_architectures"]
unless architectures.is_a?(Array) && !architectures.empty? && architectures.all? { |arch| arch.is_a?(String) && arch.match?(/\A[A-Za-z0-9_]+\z/) }
  fail_verification("dependency.framework_architectures is invalid")
end
fail_verification("dependency.framework_architectures contains duplicates") unless architectures.uniq.length == architectures.length

toolchain = exact_keys(
  receipt["toolchain"],
  %w[clang_path clang_sha256 clang_version host_arch sdk_path swiftc_path swiftc_sha256 swiftc_version],
  "toolchain"
)
%w[clang_path clang_sha256 clang_version host_arch sdk_path swiftc_path swiftc_sha256 swiftc_version].each do |key|
  value = toolchain[key]
  fail_verification("toolchain.#{key} must be non-empty") unless value.is_a?(String) && !value.strip.empty?
end
fail_verification("dependency does not contain the host architecture") unless architectures.include?(toolchain["host_arch"])
fail_verification("toolchain.host_arch mismatch") unless toolchain["host_arch"] == capture("uname", "-m")
fail_verification("compiler.target mismatch") unless compiler["target"] == "#{toolchain["host_arch"]}-apple-macos14.0"
current_swiftc = capture("xcrun", "--find", "swiftc")
current_clang = capture("xcrun", "--find", "clang")
fail_verification("toolchain.swiftc_path mismatch") unless toolchain["swiftc_path"] == current_swiftc
fail_verification("toolchain.clang_path mismatch") unless toolchain["clang_path"] == current_clang
fail_verification("toolchain.swiftc_sha256 mismatch") unless digest(toolchain["swiftc_sha256"], "toolchain.swiftc_sha256") == Digest::SHA256.file(current_swiftc).hexdigest
fail_verification("toolchain.clang_sha256 mismatch") unless digest(toolchain["clang_sha256"], "toolchain.clang_sha256") == Digest::SHA256.file(current_clang).hexdigest
current_swiftc_version = capture(current_swiftc, "--version").lines.first.to_s.strip
current_clang_version = capture(current_clang, "--version").lines.first.to_s.strip
fail_verification("toolchain.swiftc_version mismatch") unless toolchain["swiftc_version"] == current_swiftc_version
fail_verification("toolchain.clang_version mismatch") unless toolchain["clang_version"] == current_clang_version
current_sdk_path = capture("xcrun", "--sdk", "macosx", "--show-sdk-path")
fail_verification("toolchain.sdk_path mismatch") unless toolchain["sdk_path"] == current_sdk_path

log = exact_keys(receipt["log"], %w[name sha256 size], "log")
fail_verification("log.name mismatch") unless log["name"] == log_path.basename.to_s
fail_verification("log.size mismatch") unless Integer(log["size"]) == log_bytes.bytesize
fail_verification("log.sha256 mismatch") unless digest(log["sha256"], "log.sha256") == Digest::SHA256.hexdigest(log_bytes)
unless log_bytes.scan(/^CHRONICLE_CLT_RUNTIME_SMOKE_RESULT passed$/).length == 1
  fail_verification("log must contain exactly one success marker")
end

puts "CLT runtime smoke receipt verified: #{expected_cases.length}/#{expected_cases.length} cases, #{production_count} production sources, #{unit_count} declared unit tests."
