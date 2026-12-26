#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

cd "$ROOT_DIR"

section() {
  printf '\n==> %s\n' "$1"
}

section "Release metadata"
ruby <<'RUBY'
project_path = "Chronicle.xcodeproj/project.pbxproj"
project = File.read(project_path)

single_instance_plist_settings = project.scan(
  /INFOPLIST_KEY_LSMultipleInstancesProhibited = YES;/
).length
unless single_instance_plist_settings == 2
  abort "Chronicle Debug and Release must both generate LSMultipleInstancesProhibited=YES; found #{single_instance_plist_settings} settings"
end

app_delegate = File.read("Chronicle/App/AppDelegate.swift")
app_runtime = File.read("Chronicle/App/AppRuntime.swift")
single_instance_markers = {
  "pre-launch enforcement" => [app_delegate, "func applicationWillFinishLaunching"],
  "test-host bypass" => [app_delegate, "AppRuntime.enforcesSingleApplicationInstance"],
  "deterministic election" => [app_delegate, "AppRuntime.canonicalRunningApplication(from: candidates)"],
  "canonical activation" => [app_delegate, "canonicalApplication.activate(options:"],
  "duplicate termination" => [app_delegate, "NSApp.terminate(nil)"],
  "pure candidate model" => [app_runtime, "struct RunningApplicationCandidate: Equatable"],
  "unit-test exclusion" => [app_runtime, "!isRunningUnitTests && !isUITestMode"],
}
missing_single_instance_markers = single_instance_markers.map do |label, (source, marker)|
  label unless source.include?(marker)
end.compact
unless missing_single_instance_markers.empty?
  abort "Chronicle must elect one production capture process before runtime startup: missing #{missing_single_instance_markers.join(", ")}"
end
unless app_delegate.scan("guard !rejectedDuplicateLaunch else { return }").length >= 2
  abort "A rejected duplicate launch must skip both startup and runtime shutdown/drain"
end

versions = project.scan(/MARKETING_VERSION = ([^;]+);/).flatten.map(&:strip).uniq
builds = project.scan(/CURRENT_PROJECT_VERSION = ([^;]+);/).flatten.map(&:strip).uniq
abort "Expected one MARKETING_VERSION, found: #{versions.inspect}" unless versions.length == 1
abort "Expected one CURRENT_PROJECT_VERSION, found: #{builds.inspect}" unless builds.length == 1

version = versions.fetch(0)
build = builds.fetch(0)
release_tag = ENV.fetch("RELEASE_TAG", "").strip
expected_tag = "v#{version}"

unless release_tag.empty?
  valid_tag = /\A#{Regexp.escape(expected_tag)}(?:-[0-9A-Za-z][0-9A-Za-z.-]*)?\z/
  abort "release tag #{release_tag} does not match app version #{version}" unless release_tag.match?(valid_tag)
end

documented_tag = release_tag.empty? ? expected_tag : release_tag
release_note_path = "docs/releases/#{documented_tag}.md"
abort "Missing release notes for #{documented_tag}: #{release_note_path}" unless File.file?(release_note_path)

release_note = File.read(release_note_path)
expected_note_fields = [
  "App version: `#{version}`",
  "Build: `#{build}`",
  "Artifact tag/version: `#{documented_tag}`"
]
missing_note_fields = expected_note_fields.reject { |field| release_note.include?(field) }
unless missing_note_fields.empty?
  abort "#{release_note_path} is inconsistent with the Xcode project: missing #{missing_note_fields.join(", ")}"
end

release_statuses = release_note.scan(/^Status:[ \t]*(.*?)[ \t]*$/).flatten
if ENV["REQUIRE_FINAL_RELEASE_NOTES"] == "1"
  unless release_statuses == ["Final"]
    abort "#{release_note_path} must contain exactly one `Status: Final` line; found #{release_statuses.inspect}"
  end
elsif release_statuses != ["Final"]
  warn "warning: #{release_note_path} is not final; expected exactly one `Status: Final` line, found #{release_statuses.inspect}"
end

readme = File.read("README.md")
source_version_line = "Current source version: `#{version}` (build `#{build}`)."
abort "README.md must contain: #{source_version_line}" unless readme.include?(source_version_line)

major = version.split(".").first
security = File.read("SECURITY.md")
supported_line = "Latest stable `#{major}.x` release"
abort "SECURITY.md must describe the supported #{major}.x release line" unless security.include?(supported_line)

puts "ok: source version #{version} (build #{build})"
puts "ok: release metadata matches #{release_note_path}"
puts "ok: README and SECURITY version statements match the Xcode project"
puts "ok: generated Info.plist and pre-launch runtime election enforce one capture process"
RUBY

section "Unit test inventory"
bash script/run_unit_tests.sh --validate-count-only

section "Previous-release upgrade attestation"
UPGRADE_ATTESTATION_POINTER="${ROOT_DIR}/build/release-evidence/previous-release-upgrade-drill-latest-passed.path"
UPGRADE_ATTESTATION_PATH="${UPGRADE_DRILL_ATTESTATION_PATH:-}"
UPGRADE_ATTESTATION_ERROR=""
UPGRADE_ATTESTATION_VALID=0
# Standard CI validates source without launching a second app. The hosted
# release dry run and the signed staging workflow both require live evidence.
REQUIRE_UPGRADE_DRILL="${REQUIRE_UPGRADE_DRILL:-0}"

if [[ -z "$UPGRADE_ATTESTATION_PATH" ]]; then
  if [[ -L "$UPGRADE_ATTESTATION_POINTER" || ( -e "$UPGRADE_ATTESTATION_POINTER" && ! -f "$UPGRADE_ATTESTATION_POINTER" ) ]]; then
    UPGRADE_ATTESTATION_ERROR="latest passed-attestation pointer is unsafe: ${UPGRADE_ATTESTATION_POINTER}"
  elif [[ -f "$UPGRADE_ATTESTATION_POINTER" ]]; then
    if ! UPGRADE_ATTESTATION_PATH="$(/usr/bin/ruby -e '
      require "pathname"
      pointer = Pathname(ARGV.fetch(0)).expand_path
      lines = pointer.readlines(chomp: true)
      abort "pointer must contain exactly one non-empty path" unless lines.length == 1 && !lines.fetch(0).strip.empty?
      value = lines.fetch(0)
      abort "pointer must contain only an attestation basename" unless File.basename(value) == value && !Pathname(value).absolute?
      puts pointer.dirname.join(value).expand_path
    ' "$UPGRADE_ATTESTATION_POINTER" 2>&1)"; then
      UPGRADE_ATTESTATION_ERROR="invalid passed-attestation pointer: ${UPGRADE_ATTESTATION_PATH}"
      UPGRADE_ATTESTATION_PATH=""
    fi
  else
    UPGRADE_ATTESTATION_ERROR="no passed upgrade-drill attestation pointer exists at ${UPGRADE_ATTESTATION_POINTER}"
  fi
fi

if [[ -n "$UPGRADE_ATTESTATION_PATH" ]]; then
  if UPGRADE_ATTESTATION_OUTPUT="$(
    /usr/bin/ruby script/support/verify_upgrade_drill_attestation.rb \
      "$ROOT_DIR" \
      "$UPGRADE_ATTESTATION_PATH" 2>&1
  )"; then
    UPGRADE_ATTESTATION_VALID=1
    printf '%s\n' "$UPGRADE_ATTESTATION_OUTPUT"
  else
    UPGRADE_ATTESTATION_ERROR="$UPGRADE_ATTESTATION_OUTPUT"
  fi
fi

if [[ "$UPGRADE_ATTESTATION_VALID" != "1" ]]; then
  if [[ "$REQUIRE_UPGRADE_DRILL" == "1" || "${REQUIRE_FINAL_RELEASE_NOTES:-0}" == "1" ]]; then
    echo "Release staging requires a current, passed previous-release upgrade drill." >&2
    echo "$UPGRADE_ATTESTATION_ERROR" >&2
    exit 1
  fi
  echo "notice: source preflight has no local upgrade receipt. The hosted release rehearsal checks migration separately." >&2
  echo "warning: ${UPGRADE_ATTESTATION_ERROR}" >&2
else
  echo "ok: bounded source/Debug upgrade-drill evidence is bound to the current release inputs"
fi
echo "notice: the source upgrade drill covers test data. It does not use a production archive."

section "Community and privacy files"
ruby <<'RUBY'
required_files = %w[
  README.md
  SECURITY.md
  CONTRIBUTING.md
  CODE_OF_CONDUCT.md
  docs/privacy-and-permissions.md
  docs/data-safety.md
  docs/migrations-and-upgrades.md
  docs/release-keys/README.md
  docs/stable-release-checklist.md
  docs/update-strategy.md
  Chronicle/Resources/ThirdPartyNotices.md
  Chronicle.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
  script/inspect_release_artifact.sh
  script/run_previous_release_upgrade_drill.sh
  script/run_release_analyze.sh
  script/run_clt_runtime_smoke.sh
  script/run_release_dry_run.sh
  script/run_unit_tests.sh
  script/support/release_candidate_manifest.rb
  script/support/release_binding_manifest.rb
  script/support/release_source_fingerprint.rb
  script/support/clt_preview_sources.txt
  script/support/clt_runtime_smoke_cases.txt
  script/support/clt_runtime_smoke_main.swift
  script/support/erase_guard.rb
  script/support/journey_guard.rb
  script/support/prepare_clt_runtime_sources.rb
  script/support/run_with_timeout.rb
  script/support/test_preferences_guard.rb
  script/support/ui_smoke_manifest.rb
  script/support/sqlcipher_upgrade_drill_inspector.c
  script/support/verify_clean_account_release_attestation.rb
  script/support/verify_release_dry_run_manifest.rb
  script/support/verify_clt_runtime_smoke_receipt.rb
  script/support/verify_ui_target_log.rb
  script/support/verify_upgrade_drill_attestation.rb
  script/test_release_guards.sh
]

missing_files = required_files.reject { |path| File.file?(path) }
abort "Missing required community/release files: #{missing_files.join(", ")}" unless missing_files.empty?

license_candidates = %w[LICENSE COPYING]
present_license_paths = license_candidates.select { |path| File.exist?(path) || File.symlink?(path) }
license_files = present_license_paths.select do |path|
  stat = File.lstat(path)
  stat.file? && !stat.symlink? && !File.read(path).strip.empty?
rescue SystemCallError
  false
end
invalid_license_paths = present_license_paths - license_files

unless invalid_license_paths.empty?
  message = "License path must be an exact, non-symlink, non-empty regular file: #{invalid_license_paths.join(", ")}"
  if ENV["REQUIRE_OPEN_SOURCE_LICENSE"] == "1"
    abort message
  end
  warn "warning: #{message}"
end

if license_files.empty?
  if ENV["REQUIRE_OPEN_SOURCE_LICENSE"] == "1"
    abort "A public open-source release requires an exact LICENSE or COPYING path that is a reviewed, non-symlink, non-empty regular file"
  end
  warn "warning: no valid exact LICENSE/COPYING file yet; dry-runs may continue, but public release is blocked"
else
  puts "ok: license file present (#{license_files.join(", ")})"
end

require "json"
notice_path = "Chronicle/Resources/ThirdPartyNotices.md"
notice_stat = File.lstat(notice_path)
unless notice_stat.file? && !notice_stat.symlink? && !File.read(notice_path).strip.empty?
  abort "Third-party notices must be a non-symlink, non-empty regular file: #{notice_path}"
end

resolved_path = "Chronicle.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
resolved = JSON.parse(File.read(resolved_path))
sqlcipher_pins = resolved.fetch("pins", []).select { |pin| pin["identity"] == "sqlcipher.swift" }
abort "Expected exactly one SQLCipher.swift package pin, found #{sqlcipher_pins.length}" unless sqlcipher_pins.length == 1
sqlcipher_version = sqlcipher_pins.fetch(0).dig("state", "version").to_s
abort "SQLCipher.swift package pin must use an exact semantic version" unless sqlcipher_version.match?(/\A\d+\.\d+\.\d+\z/)

notice = File.read(notice_path)
required_notice_patterns = [
  /`SQLCipher\.swift`\s+#{Regexp.escape(sqlcipher_version)}\./,
  /Copyright \(c\) 2025, ZETETIC LLC/,
  /Redistribution and use in source and binary forms/,
  /Redistributions in binary form must reproduce the above copyright notice/,
  /THIS SOFTWARE IS PROVIDED BY ZETETIC LLC "AS IS"/,
  /SQLite is in the public domain/
]
missing_notice_patterns = required_notice_patterns.reject { |pattern| notice.match?(pattern) }
unless missing_notice_patterns.empty?
  abort "#{notice_path} is incomplete for SQLCipher.swift #{sqlcipher_version}: missing #{missing_notice_patterns.map(&:inspect).join(", ")}"
end
puts "ok: reviewed SQLCipher.swift #{sqlcipher_version} third-party notices are present"

privacy_checks = {
  "README.md" => [/does not .*upload/i, /Activity data is stored locally/i],
  "SECURITY.md" => [/local-only privacy boundary/i],
  "docs/privacy-and-permissions.md" => [/does not sync or upload/i, /No remote telemetry/i],
  "docs/data-safety.md" => [/does not sync .* cloud services/i, /ordinary files outside Chronicle/i]
}

privacy_checks.each do |path, patterns|
  text = File.read(path)
  missing = patterns.reject { |pattern| text.match?(pattern) }
  abort "#{path} is missing required privacy declarations: #{missing.map(&:inspect).join(", ")}" unless missing.empty?
end

puts "ok: required community and release documents are present"
puts "ok: local-only, no-upload, telemetry, and export-boundary declarations are present"
RUBY

section "Source-bound CLT runtime smoke wiring"
ruby <<'RUBY'
require "yaml"

runner_path = "script/run_clt_runtime_smoke.sh"
preparer_path = "script/support/prepare_clt_runtime_sources.rb"
verifier_path = "script/support/verify_clt_runtime_smoke_receipt.rb"
harness_path = "script/support/clt_runtime_smoke_main.swift"
case_manifest_path = "script/support/clt_runtime_smoke_cases.txt"
preview_manifest_path = "script/support/clt_preview_sources.txt"

abort "#{runner_path} must be executable" unless File.executable?(runner_path)
runner = File.read(runner_path)
runner_markers = [
  "fresh_full_production_module",
  'TARGET_TRIPLE="${HOST_ARCH}-apple-macos14.0"',
  '-module-cache-path "$SWIFT_MODULE_CACHE"',
  '-fmodules-cache-path="$CLANG_MODULE_CACHE"',
  "-enable-upcoming-feature MemberImportVisibility",
  "-enable-upcoming-feature DisableOutwardActorInference",
  "-enable-upcoming-feature InferSendableFromCaptures",
  "-enable-upcoming-feature GlobalActorIsolatedTypesUsability",
  "-enable-upcoming-feature InferIsolatedConformances",
  "-enable-upcoming-feature NonisolatedNonsendingByDefault",
  'CHRONICLE_EXPECTED_SQLCIPHER_VERSION="$SQLCIPHER_VERSION"',
  'run_timed 60 "$SMOKE_BINARY"',
  'SOURCE_FINGERPRINT_BEFORE="$(run_timed 900',
  'SOURCE_FINGERPRINT_AFTER="$(run_timed 900',
  '"executed_unit_test_methods" => 0',
  '"typechecked_unit_test_methods" => 0'
]
missing_runner_markers = runner_markers.reject { |marker| runner.include?(marker) }
unless missing_runner_markers.empty?
  abort "#{runner_path} lost source-bound compile/runtime semantics: #{missing_runner_markers.join(", ")}"
end
if runner.include?("Chronicle.swiftmodule") || runner.include?("SwiftFileList")
  abort "#{runner_path} must not reuse a stale Chronicle module or Xcode response file"
end

preparer = File.read(preparer_path)
unless preparer.include?("File::RDONLY | File::NOFOLLOW") &&
       preparer.include?("source_records") &&
       preparer.include?("clt_preview_sources.txt") &&
       preparer.include?("preview inventory changed")
  abort "#{preparer_path} must reject unsafe sources and bind the reviewed Preview transform"
end

verifier = File.read(verifier_path)
unless verifier.include?("prepared source manifest does not match the current source") &&
       verifier.include?("inventory.executed_unit_test_methods must be 0") &&
       verifier.include?("dependency.runtime_cipher_version does not match the package pin") &&
       verifier.include?("toolchain.swiftc_sha256 mismatch") &&
       verifier.include?("log must contain exactly one success marker")
  abort "#{verifier_path} lost source, inventory, dependency, toolchain, or log binding"
end

runtime_cases = File.readlines(case_manifest_path, chomp: true).reject(&:empty?)
abort "CLT runtime case manifest must contain 46 unique safe cases" unless
  runtime_cases.length == 46 && runtime_cases.uniq.length == 46 &&
  runtime_cases.all? { |name| name.match?(/\A[a-z0-9][a-z0-9._-]*\z/) }
%w[
  sqlcipher.version_matches_pin
  sqlcipher.encrypted_round_trip
  sqlcipher.wrong_key_rejected
  departure.quick_cancel_preserves_hidden_draft
  departure.dashboard_cancel_restores_quick_draft
  departure.committed_retry
  departure.quick_approve_dashboard_immediate_block
  departure.quick_immediate_dashboard_deferred_cancel
  departure.panel_close_cancels_once
  departure.committed_retry_dashboard_cancel_keeps_lock
  capture_entry.unready_or_terminal_denied
  archive_startup.marker_probe_precedes_prepare
  startup_recovery.diagnostics_secure_export
  defaults_gate.post_freeze_writeback_denied
  wipe_control.exact_marker_lifecycle
  wipe_receipt.mismatch_rejected_readonly
  wipe_binding.retained_parent_replacement_rejected
  wipe_resume.replaced_parent_rejected_without_lock
  erase_barrier.outputs_drain_before_wipe
  erase_barrier.atomic_wipe_handoff
  pending_review.live_projection_truth
  notes.whitespace_draft_clean
  notes.text_draft_confirmation
  notes.saving_waits
  reports.whitespace_notes_clean
  reports.text_notes_confirmation
  reports.operation_waits
  csv_ownership.committed_proof_matches
  csv_ownership.external_change_rejected
  csv_ownership.corrupt_ledger_rejected
  csv_ownership.stale_token_preserves_newer_receipt
].each do |name|
  abort "CLT runtime case manifest is missing #{name}" unless runtime_cases.include?(name)
end
harness = File.read(harness_path)
abort "CLT runtime harness must emit exact PASS markers" unless harness.include?("CHRONICLE_CLT_RUNTIME_CASE \\(name) PASS")
runtime_fixture_policy_markers = [
  "AppRuntime.isolatedStartupBypassPolicy(",
  "didRequestRuntimeFixture: true",
  "AppRuntime.runtimeServicesDisabledPolicy(",
  "hasValidatedRuntimeFixture: true",
]
unless runtime_fixture_policy_markers.all? { |marker| harness.include?(marker) }
  abort "CLT capture-entry coverage must execute production-like startup and runtime enablement policies."
end

preview_sources = File.readlines(preview_manifest_path, chomp: true).reject(&:empty?)
actual_preview_sources = Dir["Chronicle/**/*.swift"].sort.select do |path|
  File.read(path).match?(/^\s*#Preview\b/)
end
abort "Reviewed CLT Preview inventory changed" unless preview_sources == actual_preview_sources

ci = YAML.load_file(".github/workflows/ci.yml")
steps = ci.fetch("jobs").fetch("build-and-unit-tests").fetch("steps")
names = steps.map { |step| step["name"] }
build_index = names.index("Build Debug")
runtime_index = names.index("Run source-bound CLT runtime smoke")
unit_index = names.index("Run Unit Tests")
unless build_index && runtime_index && unit_index && build_index < runtime_index && runtime_index < unit_index
  abort "CI must run source-bound CLT runtime smoke after a fresh Debug build and before XCTest"
end
runtime_step = steps.fetch(runtime_index)
unless runtime_step["id"] == "clt_runtime_smoke" &&
       runtime_step["run"] == "script/run_clt_runtime_smoke.sh" &&
       runtime_step.fetch("env").fetch("CLT_RUNTIME_SMOKE_SQLCIPHER_FRAMEWORK").end_with?("/build/Build/Products/Debug/SQLCipher.framework")
  abort "CI CLT runtime smoke invocation or SQLCipher framework binding changed"
end

puts "ok: 114-source CLT runner uses reviewed transforms, fresh caches, macOS 14 Release conditions, bounded execution, and source-bound receipts"
puts "ok: fixed 46-case runtime manifest exercises navigation, protected departure, capture gating, startup ordering, secure startup-diagnostics export, defaults write freezing, atomic archive-output drain and wipe handoff, wipe authority, SQLCipher, live Pending Review and immutable reviewed Notes truth, Reports, CSV ownership fail-safety, and window-close semantics"
puts "notice: CLT receipt explicitly records 0 typechecked/executed XCTest methods; authoritative XCTest remains a separate gate"
RUBY

section "Immutable reviewed Notes journey"
ruby script/support/journey_guard.rb "$ROOT_DIR"

section "Archive erase output barrier"
ruby script/support/erase_guard.rb "$ROOT_DIR"

CLT_RUNTIME_LOG="${ROOT_DIR}/build/clt-runtime-smoke/chronicle-clt-runtime-smoke.log"
CLT_RUNTIME_RECEIPT="${ROOT_DIR}/build/clt-runtime-smoke/chronicle-clt-runtime-smoke.receipt.json"
if [[ -f "$CLT_RUNTIME_LOG" && -f "$CLT_RUNTIME_RECEIPT" && ! -L "$CLT_RUNTIME_LOG" && ! -L "$CLT_RUNTIME_RECEIPT" ]]; then
  if CLT_RUNTIME_VERIFY_OUTPUT="$(
    /usr/bin/ruby script/support/run_with_timeout.rb 900 \
      /usr/bin/ruby script/support/verify_clt_runtime_smoke_receipt.rb \
      "$ROOT_DIR" "$CLT_RUNTIME_RECEIPT" "$CLT_RUNTIME_LOG" 2>&1
  )"; then
    printf '%s\n' "$CLT_RUNTIME_VERIFY_OUTPUT"
  elif [[ "${REQUIRE_CLT_RUNTIME_SMOKE:-0}" == "1" ]]; then
    printf '%s\n' "$CLT_RUNTIME_VERIFY_OUTPUT" >&2
    exit 1
  else
    echo "warning: NON-GATE CLT runtime receipt is absent or stale for the current source." >&2
    printf '%s\n' "$CLT_RUNTIME_VERIFY_OUTPUT" >&2
  fi
elif [[ "${REQUIRE_CLT_RUNTIME_SMOKE:-0}" == "1" ]]; then
  echo "REQUIRE_CLT_RUNTIME_SMOKE=1 requires sibling CLT runtime log and receipt evidence." >&2
  exit 1
else
  echo "warning: NON-GATE preflight has no current source-bound CLT runtime receipt; CI creates it after the fresh Debug build." >&2
fi

section "Runtime network surface"
ruby <<'RUBY'
network_api = /\b(URLSession|URLRequest|NWConnection|NWPathMonitor|CFHTTPMessage|SFSafariViewController)\b/
findings = Dir["Chronicle/**/*.swift"].sort.map do |path|
  matches = File.readlines(path).each_with_index.map do |line, index|
    "#{path}:#{index + 1}:#{line.strip}" if line.match?(network_api)
  end.compact
  matches unless matches.empty?
end.compact.flatten

unless findings.empty?
  warn findings.join("\n")
  abort "Runtime networking API found. Review it against Chronicle's activity-data offline boundary."
end

puts "ok: no in-process networking API found in Chronicle Swift sources"
RUBY

section "Runtime crash boundary"
ruby <<'RUBY'
crash_primitive = /\bfatalError\s*\(|\bpreconditionFailure\s*\(|\btry!|\bas!/
violations = Dir.glob("Chronicle/**/*.swift").sort.flat_map do |path|
  File.readlines(path).each_with_index.map do |line, index|
    next unless line.match?(crash_primitive)
    next if path == "Chronicle/App/AppRuntime.swift" && line.match?(/UI-test|CHRONICLE_UI_TEST/)
    "#{path}:#{index + 1}:#{line.strip}"
  end.compact
end

unless violations.empty?
  warn violations.join("\n")
  abort "Production Swift paths must return or log recoverable failures instead of invoking crash primitives."
end

puts "ok: production Swift paths contain no fatalError, preconditionFailure, try!, or forced casts"
RUBY

section "Workspace open outcomes"
ruby <<'RUBY'
ignored_opens = Dir.glob("Chronicle/**/*.swift").sort.flat_map do |path|
  File.readlines(path).each_with_index.map do |line, index|
    next unless line.match?(/^\s*(?:_\s*=\s*)?NSWorkspace\.shared\.open\s*\(/)
    "#{path}:#{index + 1}:#{line.strip}"
  end.compact
end

unless ignored_opens.empty?
  warn ignored_opens.join("\n")
  abort "Every direct NSWorkspace open request must inspect or return the Bool outcome."
end

puts "ok: direct NSWorkspace open requests inspect or return their outcome"
RUBY

section "Clipboard write outcomes"
ruby <<'RUBY'
clipboard_boundary = "Chronicle/Utilities/ClipboardService.swift"
unexpected_clipboard_access = Dir.glob("Chronicle/**/*.swift").sort.reject { |path| path == clipboard_boundary }.select do |path|
  File.read(path).match?(/\bNSPasteboard\b/)
end
unless unexpected_clipboard_access.empty?
  abort "Production clipboard writes must go through ClipboardService so the Bool outcome is handled: #{unexpected_clipboard_access.join(", ")}"
end

clipboard_source = File.read(clipboard_boundary)
unless clipboard_source.include?("return pasteboard.setString(value, forType: .string)")
  abort "ClipboardService must return the real NSPasteboard write outcome."
end

required_clipboard_feedback = {
  "Chronicle/Views/ExportIntegrationsView.swift" => ["ClipboardService.copy", "integrations.managed.copyStatus"],
  "Chronicle/Views/HealthCheckDetailsView.swift" => ["ClipboardService.copy", "status.clipboard_copy_failed"],
  "Chronicle/Views/Preferences/SupportPreferencesView.swift" => ["ClipboardService.copy", "status.clipboard_copy_failed"],
  "Chronicle/Views/DashboardReportsView.swift" => ["ClipboardService.copy", "status.clipboard_copy_failed"]
}
missing_clipboard_feedback = required_clipboard_feedback.flat_map do |path, markers|
  source = File.read(path)
  markers.reject { |marker| source.include?(marker) }.map { |marker| "#{path}: #{marker}" }
end
unless missing_clipboard_feedback.empty?
  abort "Clipboard actions must surface verified success or failure: #{missing_clipboard_feedback.join(", ")}"
end

puts "ok: clipboard writes use one testable boundary and surface verified outcomes"
RUBY

section "User-facing error boundary"
ruby <<'RUBY'
require File.expand_path("script/support/ui_smoke_manifest", Dir.pwd)

retired_surface_paths = %w[
  Chronicle/Components/ActivityRowView.swift
  Chronicle/Components/MarkerRowView.swift
  Chronicle/Components/MarkerSpanRowView.swift
  Chronicle/Components/TimelineRowView.swift
  Chronicle/Views/DebugInfoView.swift
  Chronicle/Views/DashboardMarkersView.swift
  Chronicle/Views/DashboardOverviewView.swift
  Chronicle/Views/DashboardStatsView.swift
  Chronicle/Views/DashboardTimelineView.swift
  Chronicle/Views/GanttChartView.swift
  Chronicle/Views/MarkerTimelineView.swift
  Chronicle/Views/StatsView.swift
  Chronicle/Views/TimeGridView.swift
  Chronicle/Views/TimelineView.swift
  Chronicle/Views/WeeklyOverviewView.swift
]

unexpected_retired_surfaces = retired_surface_paths.select { |path| File.exist?(path) || File.symlink?(path) }
unless unexpected_retired_surfaces.empty?
  abort "Retired duplicate user surfaces must stay removed: #{unexpected_retired_surfaces.join(", ")}"
end

design_system = File.read("Chronicle/DesignSystem/DesignSystem.swift")
retired_design_components = %w[ErrorBanner RatioBar]
returned_design_components = retired_design_components.select do |component|
  design_system.match?(/\bstruct\s+#{Regexp.escape(component)}\b/)
end
unless returned_design_components.empty?
  abort "Retired unused design components must stay removed: #{returned_design_components.join(", ")}"
end

report_workspace_source = File.read("Chronicle/Views/DashboardReportsView.swift")
report_presentations_source = File.read("Chronicle/Views/Reports/ReportPresentationViews.swift")
aggregation_source = File.read("Chronicle/Services/AggregationService.swift")
retired_report_markers = [
  "case dashboard",
  "case closeout",
  "case dashboardWeekly",
  "refreshCloseoutSnapshot",
  "ReportCloseout",
  "reports.weekly.closeout"
]
returned_report_markers = retired_report_markers.select { |marker| report_workspace_source.include?(marker) }
returned_report_markers << "DashboardReportsView wrapper" if report_presentations_source.include?("struct DashboardReportsView")
unless returned_report_markers.empty?
  abort "The retired report-dashboard/closeout mode must stay removed: #{returned_report_markers.join(", ")}"
end

retired_gantt_markers = %w[computeGanttRows GanttRowData GanttSegmentData GanttSelection]
returned_gantt_markers = retired_gantt_markers.select { |marker| aggregation_source.include?(marker) }
unless returned_gantt_markers.empty?
  abort "The unreachable Gantt aggregation branch must stay removed: #{returned_gantt_markers.join(", ")}"
end

support_source = File.read("Chronicle/Views/Preferences/SupportPreferencesView.swift")
retired_support_markers = %w[releaseSafetySection updateChannelSection copyUpdateChecklist]
returned_support_markers = retired_support_markers.select { |marker| support_source.include?(marker) }
unless returned_support_markers.empty?
  abort "The retired maintainer-facing support/update surfaces must stay removed: #{returned_support_markers.join(", ")}"
end

general_preferences_source = File.read("Chronicle/Views/Preferences/GeneralPreferencesView.swift")
retired_general_markers = %w[
  overviewSection
  dailyUseSection
  entrySummaryText
  privacyDepthSummaryText
  preferenceRecommendationRow
  windowTitleCaptureBinding
  windowTitleAllowlistPanel
  addWindowTitleAllowedApp
]
returned_general_markers = retired_general_markers.select { |marker| general_preferences_source.include?(marker) }
unless returned_general_markers.empty?
  abort "The retired duplicate General summary and window-title controls must stay removed: #{returned_general_markers.join(", ")}"
end

privacy_preferences_source = File.read("Chronicle/Views/Preferences/PrivacyPreferencesView.swift")
status_views_source = File.read("Chronicle/Views/Shared/StatusMessageViews.swift")
recoverable_view_source = status_views_source[
  /struct RecoverableContentUnavailableView: View \{.*?(?=\nstruct StatusBannerView: View)/m
]
window_title_editor_source = status_views_source[
  /struct WindowTitleAllowlistEditorView: View \{.*\z/m
]
empty_state_source = design_system[
  /struct EmptyStateView: View \{.*?(?=\nstruct ErrorStateView: View)/m
]

unless recoverable_view_source&.match?(
  /ContentUnavailableView \{.*?\n        \.accessibilityElement\(children: \.contain\)\n        \.accessibilityIdentifier\(accessibilityIdentifier\)/m
)
  abort "RecoverableContentUnavailableView must contain its child retry target before assigning the parent accessibility identifier."
end
unless window_title_editor_source&.match?(
  /RowSurface\(tone:.*?\) \{.*?\n        \.accessibilityElement\(children: \.contain\)\n        \.accessibilityIdentifier\(accessibilityIdentifier\)/m
)
  abort "WindowTitleAllowlistEditorView must contain its child controls before assigning the parent accessibility identifier."
end

empty_state_icon_arguments = empty_state_source&.match(/IconWell\((.*?)\)/m)&.captures&.first
empty_state_icon_is_decorative = empty_state_icon_arguments &&
  (!empty_state_icon_arguments.include?("accessibilityLabel:") ||
    empty_state_icon_arguments.match?(/accessibilityLabel:\s*nil\b/))
unless empty_state_icon_is_decorative
  abort "EmptyStateView's IconWell must remain decorative so the combined title is announced once."
end
puts "ok: shared recovery, privacy-editor, and empty-state accessibility boundaries are preserved"

privacy_ownership_markers = %w[WindowTitleAllowlistEditorView privacy.windowTitles.editor]
missing_privacy_ownership = privacy_ownership_markers.reject do |marker|
  privacy_preferences_source.include?(marker) || status_views_source.include?(marker)
end
unless missing_privacy_ownership.empty?
  abort "Privacy must remain the single owner of window-title controls: #{missing_privacy_ownership.join(", ")}"
end
if privacy_preferences_source.include?(".settings(.general)") || status_views_source.include?("WindowTitleSafetyReviewView")
  abort "Window-title privacy must not route users back to General or restore the retired safety proxy"
end

retired_privacy_support_markers = %w[
  feedbackStatus
  isCreatingFeedbackBundle
  feedbackBundleActionRow
  createFeedbackBundle
  migrationGuideURL
]
returned_privacy_support_markers = retired_privacy_support_markers.select do |marker|
  privacy_preferences_source.include?(marker)
end
unless returned_privacy_support_markers.empty?
  abort "Privacy must not duplicate Support's package or upgrade-guide ownership: #{returned_privacy_support_markers.join(", ")}"
end
support_ownership_markers = [
  'AppWindowRouter.shared.open(.settings(.support))',
  'accessibilityIdentifier("privacy.openSupport")',
  'accessibilityIdentifier("support.feedback.createBundle")',
  'createFeedbackBundle(target: .feedback)',
]
support_preferences_source = File.read("Chronicle/Views/Preferences/SupportPreferencesView.swift")
missing_support_ownership = support_ownership_markers.reject do |marker|
  privacy_preferences_source.include?(marker) || support_preferences_source.include?(marker)
end
unless missing_support_ownership.empty?
  abort "Support must remain the single owner of guided support packages: #{missing_support_ownership.join(", ")}"
end

pending_review_source = File.read("Chronicle/Views/PendingReviewView.swift")
notes_library_source = File.read("Chronicle/Views/NotesLibraryView.swift")
review_domain_source = File.read("Chronicle/Services/Database/DatabaseService+ReviewDomain.swift")
batch_correction_markers = [
  'batchCategoryControls',
  'accessibilityIdentifier("pendingReview.batchApply")',
  'setWorkBlockTagOverrides(',
  'BEGIN IMMEDIATE TRANSACTION;',
]
missing_batch_correction = batch_correction_markers.reject do |marker|
  pending_review_source.include?(marker) || review_domain_source.include?(marker)
end
unless missing_batch_correction.empty?
  abort "Pending Review must retain atomic multi-block category correction: #{missing_batch_correction.join(", ")}"
end

runtime_performance_source = File.read("Chronicle/App/AppState.swift")
database_service_source = File.read("Chronicle/Services/Database/DatabaseService.swift")
database_health_source = File.read("Chronicle/Services/Database/DatabaseService+Health.swift")
health_service_source = File.read("Chronicle/Services/HealthCheckService.swift")
health_view_source = File.read("Chronicle/Views/HealthCheckDetailsView.swift")
capture_delivery_markers = {
  "capture write timing" => [runtime_performance_source, "beginCaptureWrite()"],
  "capture failure count" => [runtime_performance_source, "captureWriteFailureCount"],
  "raw-event instrumentation" => [database_service_source, "endCaptureWrite(captureToken, succeeded:"],
  "capture health status" => [health_service_source, "runtime_capture_write_status"],
  "capture delay threshold" => [health_service_source, "captureWriteAverageLatencyMs >= 750"],
  "capture-delivery evidence" => [health_view_source, 'accessibilitySuffix: "captureDelivery"'],
  "today source-event receipt" => [database_health_source, 'metrics["today_raw_event_count"]'],
  "today activity receipt" => [database_health_source, 'metrics["today_activity_session_count"]'],
  "persistent normalization receipt" => [runtime_performance_source, "recordNormalizationAdjustment("],
  "capture receipt evidence" => [health_view_source, 'accessibilitySuffix: "captureReceipt"'],
  "normalization evidence" => [health_view_source, 'accessibilitySuffix: "normalization"'],
  "battery-title privacy handoff" => [general_preferences_source, 'accessibilityIdentifier("preferences.captureProfiles.openPrivacy")'],
}
missing_capture_delivery = capture_delivery_markers.map do |label, (source, marker)|
  label unless source.include?(marker)
end.compact
unless missing_capture_delivery.empty?
  abort "Capture delivery observability must remain connected to App Health: #{missing_capture_delivery.join(", ")}"
end
puts "ok: capture delivery pressure and today's normalization receipt remain connected to App Health"

idle_settings_button = File.read("Chronicle/ContentView.swift")[
  /Button\("popover\.idle_suppression\.review"\).*?\.accessibilityIdentifier\("popover\.idleSuppression\.review"\)/m
].to_s
idle_trust_markers = {
  "ordered runtime causes" => [runtime_performance_source, "activeSuppressionReasons"],
  "privacy-minimal daily receipt" => [runtime_performance_source, "idleSuppressionReasonsSeenToday"],
  "daily receipt rollover" => [runtime_performance_source, "resetIdleSuppressionReceiptDayIfNeeded"],
  "tracking receipt writer" => [File.read("Chronicle/Services/Tracking/ActivityTracker.swift"), "recordIdleSuppressionReasons(runtimeStatus.activeSuppressionReasons)"],
  "live popover subscription" => [File.read("Chronicle/ContentView.swift"), "@ObservedObject private var idleRuntime"],
  "same-day popover explanation" => [File.read("Chronicle/ContentView.swift"), "todayIdleSuppressionReasons"],
  "compact explanation action" => [idle_settings_button, ".fixedSize()"],
  "first-screen daily-log regression" => [File.read("ChronicleUITests/ChronicleUITests.swift"), "menu.frame.contains(logAction.frame)"],
  "first-screen Quick Note regression" => [File.read("ChronicleUITests/ChronicleUITests.swift"), 'quickNote.isHittable'],
  "first-screen Manual Work regression" => [File.read("ChronicleUITests/ChronicleUITests.swift"), 'manualWork.isHittable'],
  "empty review action suppression" => [File.read("ChronicleUITests/ChronicleUITests.swift"), 'XCTAssertFalse(openPendingReview.exists'],
  "non-empty review action smoke" => [File.read("ChronicleUITests/ChronicleUITests.swift"), 'populatedOpenPendingReview.isHittable'],
  "truthful zero-duration smoke" => [File.read("ChronicleUITests/ChronicleUITests.swift"), 'expectedZeroDuration'],
  "duration boundary regression" => [File.read("ChronicleTests/ChronicleTests.swift"), 'PopoverDurationPresentation.resolve(0)'],
  "duration presentation wiring" => [File.read("Chronicle/ContentView.swift"), 'switch PopoverDurationPresentation.resolve(rawSeconds)'],
  "non-empty review action rule" => [File.read("ChronicleTests/ChronicleTests.swift"), 'XCTAssertFalse(Inbox(sessions: 1, notes: 0).isEmpty)'],
  "pending action presentation wiring" => [File.read("Chronicle/ContentView.swift"), 'if !pending.isEmpty && appState.archiveReady {'],
  "note-only review summary" => [File.read("ChronicleTests/ChronicleTests.swift"), 'XCTAssertEqual(notes, .notes(2))'],
  "note-only review navigation" => [File.read("ChronicleUITests/ChronicleUITests.swift"), 'menu.descendants(matching: .any)["pendingReview.notes"].waitForExistence'],
  "daily-log receipt presentation wiring" => [File.read("Chronicle/ContentView.swift"), "dailyLogDisplayedStatusPresentation"],
  "daily-log receipt semantic regression" => [File.read("ChronicleTests/ChronicleTests.swift"), "PopoverDailyLogReceiptPresentation.resolve("],
  "live explanation card" => [File.read("Chronicle/ContentView.swift"), 'accessibilityIdentifier("popover.idleSuppression")'],
  "precise idle-settings route" => [File.read("Chronicle/ContentView.swift"), "AppWindowRouter.shared.open(.settings(.idleDetection))"],
  "idle-settings scroll target" => [File.read("Chronicle/App/AppWindowRouter.swift"), "PreferencesScrollTarget.idleDetection"],
  "idle disclosure expansion" => [File.read("Chronicle/Views/Preferences/GeneralPreferencesView.swift"), "expandRequestedSectionIfNeeded()"],
  "runtime cause regression" => [File.read("ChronicleTests/ChronicleTests.swift"), "testIdleSuppressionReasonsExposeEveryActiveCauseInStableOrder"],
  "bilingual route smoke" => [File.read("ChronicleUITests/ChronicleUITests.swift"), '"popover.idleSuppression.review"'],
}
missing_idle_trust = idle_trust_markers.map do |label, (source, marker)|
  label unless source.include?(marker)
end.compact
unless missing_idle_trust.empty?
  abort "Idle suppression must remain visible, explainable across the local day, and connected to its setting: #{missing_idle_trust.join(", ")}"
end
puts "ok: idle suppression explains every live cause, retains a reason-only daily receipt, and opens the exact setting"

integration_view = File.read("Chronicle/Views/ExportIntegrationsView.swift")
integration_header = integration_view[/private var header: some View.*?(?=private var headerLead:)/m].to_s
integration_controls = integration_view[/private var headerControls: some View.*?(?=private var markdownWorkspace:)/m].to_s
integration_header_markers = {
  "responsive export header" => [integration_header, "AdaptiveRow(leadingWidth:"],
  "heading and workspace controls" => [integration_header.gsub(/\s+/, " "), "headerLead headerControls"],
  "nonvisual workspace label" => [integration_controls, ".labelsHidden()"],
  "workspace picker label" => [integration_controls, 'Picker("integrations.mode", selection: $mode)'],
}
missing_integration_header = integration_header_markers.map do |label, (source, marker)|
  label unless source.include?(marker)
end.compact
unless missing_integration_header.empty?
  abort "Export & Integrations must keep a responsive, accessible workspace switcher: #{missing_integration_header.join(", ")}"
end
puts "ok: Export & Integrations keeps a responsive, accessible workspace switcher"

dashboard_source = File.read("Chronicle/Views/DashboardView.swift")
dashboard_controller_source = File.read("Chronicle/App/DashboardWindowController.swift")
dashboard_scene_source = File.read("Chronicle/App/AppWindowScenes.swift")
dashboard_ui_test_source = File.read("ChronicleUITests/ChronicleUITests.swift")
dashboard_window_title_markers = {
  "selected destination title" => [dashboard_source, "WindowTitleBridge(section: selectedSection)"],
  "localized title format" => [dashboard_source, 'L("dashboard.window_title_format")'],
  "restored route title" => [dashboard_controller_source, "persistedSection.windowTitle"],
  "scene title ownership" => [dashboard_scene_source, "titleKey: nil"],
  "English title regression" => [dashboard_ui_test_source, 'english: "Chronicle — Export"'],
  "Chinese title regression" => [dashboard_ui_test_source, 'simplifiedChinese: "Chronicle — 导出"'],
}
missing_dashboard_window_title = dashboard_window_title_markers.map do |label, (source, marker)|
  label unless source.include?(marker)
end.compact
unless missing_dashboard_window_title.empty?
  abort "The main-window title must follow the selected destination: #{missing_dashboard_window_title.join(", ")}"
end
puts "ok: main-window title follows the selected destination in both languages"

pending_review_source = File.read("Chronicle/Views/PendingReviewView.swift")
timeline_source = File.read("Chronicle/Views/WorkBlockTimelineView.swift")
export_integrations_source = File.read("Chronicle/Views/ExportIntegrationsView.swift")
app_delegate_source = File.read("Chronicle/App/AppDelegate.swift")
window_scene_source = File.read("Chronicle/App/AppWindowScenes.swift")
ui_smoke_source = File.read("ChronicleUITests/ChronicleUITests.swift")
welcome_source = File.read("Chronicle/Views/OnboardingView.swift")
welcome_sidebar = File.read("Chronicle/Views/WelcomeSidebar.swift")
welcome_guide = File.read("Chronicle/Views/WelcomeGuide.swift")
app_runtime_source = File.read("Chronicle/App/AppRuntime.swift")
health_service_source = File.read("Chronicle/Services/HealthCheckService.swift")
quick_marker_panel_source = File.read("Chronicle/Views/QuickMarkerPanelView.swift")
quick_marker_controller_source = File.read("Chronicle/App/QuickMarkerPanelController.swift")
quick_marker_entry_source = File.read("Chronicle/Components/QuickMarkerEntryView.swift")
session_normalizer_source = File.read("Chronicle/Services/Tracking/SessionNormalizer.swift")
preferences_source = File.read("Chronicle/Views/PreferencesView.swift")
tags_preferences_source = File.read("Chronicle/Views/Preferences/TagsPreferencesView.swift")
tags_rules_source = File.read("Chronicle/Views/TagsRulesView.swift")
tagging_wizard_source = File.read("Chronicle/Views/TaggingSetupWizardView.swift")
app_mappings_source = File.read("Chronicle/Views/AppMappingsView.swift")
app_window_router_source = File.read("Chronicle/App/AppWindowRouter.swift")
first_day_trust_markers = {
  "manual save gate" => [pending_review_source, "ManualWorkBlockSubmissionGate.canSubmit("],
  "manual single-flight owner" => [pending_review_source, "manualBlockSubmissionID == submissionID"],
  "manual modal busy lock" => [pending_review_source, ".interactiveDismissDisabled(isCreatingManualBlock)"],
  "manual modal error receipt" => [pending_review_source, 'accessibilityIdentifier: "manualBlock.saveStatus"'],
  "completed-review handoff" => [pending_review_source, 'accessibilityIdentifier("pendingReview.complete.viewTimeline")'],
  "saved-review focus origin" => [pending_review_source, "source: .savedReview"],
  "saved-review focus copy" => [timeline_source, "timeline.work_blocks.focus.saved_review.title"],
  "reviewed-row assistive summary" => [timeline_source, 'accessibilityIdentifier("timeline.workBlock.\(item.id).summary")'],
  "menu-bar Welcome recovery" => [app_delegate_source, "#selector(openWelcome)"],
  "app-command Welcome recovery" => [window_scene_source, 'Button(title("menu.welcome", fallback: "Welcome"))'],
  "duplicate-submit smoke" => [ui_smoke_source, "manualBlockSave.doubleClick()"],
  "in-modal failure smoke" => [ui_smoke_source, '"manualBlock.saveStatus"'],
  "saved-review focus smoke" => [ui_smoke_source, 'english: "Saved review", simplifiedChinese: "已保存复盘"'],
  "Welcome reopen smoke" => [ui_smoke_source, "reopenWelcome.click()"],
  "explicit visited-step semantics" => [welcome_sidebar, "OnboardingStepProgressState.resolve("],
  "stale selected-trait removal" => [welcome_sidebar, ".accessibilityRemoveTraits(active ? [] : .isSelected)"],
  "truthful readiness mapping" => [welcome_source, "OnboardingReadinessPresentation.resolve(firstUseHealthState)"],
  "fresh readiness check" => [welcome_source, "runFirstUseHealthCheck(force: true)"],
  "isolated health-check action" => [welcome_source, "Button {\n                runFirstUseHealthCheck(force: true)"],
  "same-app readiness refresh" => [welcome_source, "@Environment(\\.appearsActive)"],
  "shared readiness refresh" => [welcome_source, "refreshReadinessInputs()"],
  "state-colored readiness status" => [welcome_source, "tone: firstUseHealthTone"],
  "state-specific readiness icon" => [welcome_source, "systemImage: firstUseHealthIconName"],
  "readable readiness status" => [welcome_source, "L(firstUseHealthStatusKey)"],
  "complete value-card accessibility" => [welcome_guide, 'accessibilityIdentifier("onboarding.value.cards")'],
  "recommended defaults continue to readiness" => [welcome_source, "useRecommendedDefaultsAndReviewReadiness()"],
  "blocked readiness recovery" => [welcome_source, 'accessibilityIdentifier("onboarding.ready.openRecovery")'],
  "unverified-readiness smoke" => [ui_smoke_source, 'english: "Continue Without Check", simplifiedChinese: "跳过检查并继续"'],
  "complete step-state regression" => [ui_smoke_source, "waitForOnboardingStepState("],
  "selected-step regression" => [ui_smoke_source, "element.isSelected == (step == selected)"],
  "failed readiness UI fixture" => [ui_smoke_source, "assertOnboardingHealthFixture(\n            .failed"],
  "warning readiness UI fixture" => [ui_smoke_source, "assertOnboardingHealthFixture(\n            .attention"],
  "ready readiness UI fixture" => [ui_smoke_source, "assertOnboardingHealthFixture(\n            .ready"],
  "pending Login Item UI fixture" => [ui_smoke_source, "assertGeneralLoginItemApprovalFixture()"],
  "compact Quick Capture top reset" => [quick_marker_panel_source, "scrollToComposer(using: proxy)"],
  "Quick Capture reopen signal" => [quick_marker_controller_source, ".chronicleQuickMarkerPanelDidPresent"],
  "Quick Capture reopen autofocus" => [quick_marker_entry_source, "requestAutoFocus()"],
  "production Quick Capture reopen smoke" => [ui_smoke_source, 'enterFocusedText("Reopen focus probe"'],
  "production Quick Capture focus assertion" => [ui_smoke_source, "hasKeyboardFocus(controllerQuickMarkerField)"],
  "production Quick Capture scroll reset" => [ui_smoke_source, 'controllerQuickMarkerScroll.scroll(byDeltaX: 0, deltaY: deltaY)'],
  "Quick Capture scroll semantics" => [quick_marker_panel_source, 'accessibilityIdentifier("quickMarker.scroll")'],
  "compact Quick Capture smoke" => [ui_smoke_source, "quickMarkerUsesMinimumSize: true"],
  "compact Quick Capture visible composer" => [ui_smoke_source, "quickMarkerField.exists && quickMarkerField.isHittable"],
  "compact Quick Capture visible outcome" => [ui_smoke_source, "statusMessage.isHittable"],
  "Quick Capture outcome opens the saved item" => [ui_smoke_source, 'app.buttons["quickMarker.openNotes"]'],
  "Quick Capture header close semantics" => [ui_smoke_source, 'app.buttons["quickMarker.headerClose"]'],
  "saved-review handoff survives manual cancellation" => [ui_smoke_source, "viewSavedReview.exists && viewSavedReview.isHittable"],
  "saved-review handoff independent of transient status" => [pending_review_source, "statusMessage != nil || showsCompletedReviewHandoff"],
  "saved-review handoff presentation regression" => [File.read("ChronicleTests/ChronicleTests.swift"), "PendingReviewCompletedHandoffPresentation.showsAction("],
  "manual-work cancel semantics" => [pending_review_source, 'accessibilityIdentifier("manualBlock.cancel")'],
  "manual-work heading semantics" => [pending_review_source, 'accessibilityIdentifier("manualBlock.heading")'],
  "bilingual manual-work heading smoke" => [ui_smoke_source, 'simplifiedChinese: "补记离开 Mac 时的工作"'],
  "bilingual manual-work cancel smoke" => [ui_smoke_source, 'surfaceLabel(english: "Cancel", simplifiedChinese: "取消")'],
  "unsaved review departure state" => [pending_review_source, "DashboardDepartureProtection("],
  "review-note departure protection" => [pending_review_source, "hasUnsavedChanges: !dirtyBlockIDs.isEmpty || !reviewNote.isEmpty"],
  "presented-editor navigation protection" => [pending_review_source, "hasPresentedEditor: showsManualBlockSheet"],
  "split-editor navigation protection" => [pending_review_source, "|| splitTarget != nil"],
  "boundary-editor navigation protection" => [pending_review_source, "|| boundaryTarget != nil"],
  "merge-editor navigation protection" => [pending_review_source, "|| showsMergeSheet"],
  "saving navigation lock" => [pending_review_source, "isBusy: !savingBlockIDs.isEmpty"],
  "boundary-save navigation lock" => [pending_review_source, "onSavingChange: { isSavingBoundary = $0 }"],
  "advanced checkpoint projection signal" => [session_normalizer_source, "checkpoint.didAdvance"],
  "periodic checkpoint observer signal" => [session_normalizer_source, "notifiesActivityChange: true"],
  "read-barrier duplicate suppression" => [session_normalizer_source, "notifiesActivityChange: false"],
  "queued live projection ownership" => [pending_review_source, "PendingReviewProjectionUpdateState"],
  "source-bound projection revision" => [pending_review_source, "WorkBlockProjectionService.completedProjection(from: notification)"],
  "same-cutoff projection revision" => [File.read("Chronicle/Services/WorkBlockProjectionService.swift"), "completedRevisionUserInfoKey"],
  "projection barrier returns applied revision" => [File.read("Chronicle/Services/WorkBlockProjectionBarrierService.swift"), "refreshNowWithReceipt"],
  "Pending Review acknowledges prepared revision" => [pending_review_source, "prepareReviewInboxWithProjection"],
  "coalesced projection coverage guard" => [pending_review_source, "guard update.cutoff <= loadedCutoff"],
  "clean-draft projection admission" => [pending_review_source, "departureProtection == .clean"],
  "failed projection read retry" => [pending_review_source, 'accessibilityIdentifier("pendingReview.activityWaiting.retry")'],
  "draft-safe inbox reload" => [pending_review_source, "reloadInboxWhenDraftsAreSafe("],
  "overlap fallback leaves busy state" => [pending_review_source, "afterPersistedInboxLoadFailure("],
  "capture-failure empty-state truth" => [pending_review_source, "PendingReviewEmptyCaptureMode.resolve(appState.captureRuntimePresentationState)"],
  "capture-failure health recovery" => [pending_review_source, 'accessibilityIdentifier("pendingReview.empty.openHealth")'],
  "bilingual capture-failure regression" => [ui_smoke_source, "testPendingReviewCaptureFailureEmptyStateSmoke"],
  "checkpoint projection notification regression" => [File.read("ChronicleTests/ChronicleTests.swift"), "testSessionCheckpointPersistsProgressWithoutClosingSession"],
  "queued projection cutoff regression" => [File.read("ChronicleTests/ChronicleTests.swift"), "testPendingReviewProjectionUpdateWaitsForDraftThenAdvancesCutoff"],
  "Pending Review capture truth regression" => [File.read("ChronicleTests/ChronicleTests.swift"), "testPendingReviewEmptyCaptureStateNeverPresentsFailureAsRecording"],
  "dashboard departure decision" => [dashboard_source, "DashboardDepartureGate.decision("],
  "Notes draft departure resolver" => [notes_library_source, "NotesLibraryDraftProtection.resolve("],
  "Notes draft state callback" => [notes_library_source, "onDepartureProtectionChange(protection)"],
  "Notes departure state owner" => [dashboard_source, "notesDepartureProtection = protection"],
  "router navigation request boundary" => [File.read("Chronicle/App/AppWindowRouter.swift"), "DashboardNavigationRequestCenter.shared.request(destination)"],
  "window-close delegate guard" => [File.read("Chronicle/App/AppWindowRouter.swift"), "final class DashboardWindowCloseGuardToken"],
  "programmatic dashboard-close guard" => [File.read("Chronicle/App/AppWindowRouter.swift"), "requestDismissal("],
  "dashboard close-guard bridge" => [dashboard_source, "WindowCloseGuardBridge()"],
  "dashboard protected-dismissal handler" => [dashboard_source, "requestProtectedDismissal(continuation)"],
  "exclusive protected-dismissal state" => [dashboard_source, "guard pendingDeparture == nil"],
  "explicit discard resets review session" => [dashboard_source, "pendingReviewEditSessionGeneration &+= 1"],
  "review session reset boundary" => [dashboard_source, ".id(pendingReviewEditSessionGeneration)"],
  "explicit discard resets Notes session" => [dashboard_source, "notesEditSessionGeneration &+= 1"],
  "Notes session reset boundary" => [dashboard_source, ".id(notesEditSessionGeneration)"],
  "Notes keep-editing focus restoration" => [dashboard_source, "notesFocusRequestGeneration &+= 1"],
  "report-notes departure resolver" => [export_integrations_source, "ReportNotesDraftProtection.resolve("],
  "report-notes stable mode owner" => [export_integrations_source, '@State private var dailyReportNotes = ""'],
  "report-workspace departure callback" => [report_workspace_source, "onDepartureProtectionChange(departureProtection)"],
  "report departure state owner" => [dashboard_source, "integrationsDepartureProtection = protection"],
  "explicit discard resets report session" => [dashboard_source, "integrationsEditSessionGeneration &+= 1"],
  "report session reset boundary" => [dashboard_source, ".id(integrationsEditSessionGeneration)"],
  "report-notes gate unit regression" => [File.read("ChronicleTests/ChronicleTests.swift"), "testReportNotesDraftProtectionCombinesDraftsEditorsAndOperations"],
  "report-notes mode preservation smoke" => [ui_smoke_source, 'replaceText("Unsaved report note"'],
  "report-notes discard smoke" => [ui_smoke_source, 'english: "Discard Notes and Leave", simplifiedChinese: "丢弃备注并离开"'],
  "protected-dismissal visibility" => [dashboard_source, "AppWindowRouter.shared.openDashboardPreservingSelection()"],
  "application-termination guard" => [app_delegate_source, "func applicationShouldTerminate("],
  "coalesced application-termination reply" => [app_delegate_source, "applicationTerminationReplyPending"],
  "departure-gate unit regression" => [File.read("ChronicleTests/ChronicleTests.swift"), "testDashboardDepartureGateProtectsUnsavedDraftsEditorsAndBusyOperations"],
  "Notes draft-gate unit regression" => [File.read("ChronicleTests/ChronicleTests.swift"), "testDraftProtectionTreatsWhitespaceAsCleanAndSavingAsBusy"],
  "window-close delegate regression" => [File.read("ChronicleTests/ChronicleTests.swift"), "testWindowCloseGuardForwardsAndDetachesWithoutReplacingNewerDelegate"],
  "sidebar discard-confirmation smoke" => [ui_smoke_source, 'english: "Discard Changes and Leave", simplifiedChinese: "放弃更改并离开"'],
  "review-note preservation smoke" => [ui_smoke_source, 'XCTAssertEqual(reviewNote.value as? String, "Unsaved review note")'],
  "presented-editor shortcut smoke" => [ui_smoke_source, '"A presented Pending Review editor must remain open during section shortcuts"'],
  "window-close draft smoke" => [ui_smoke_source, 'app.typeKey("w", modifierFlags: [.command])'],
  "application-quit draft smoke" => [ui_smoke_source, 'app.typeKey("q", modifierFlags: [.command])'],
  "Notes draft preservation smoke" => [ui_smoke_source, 'replaceText("Unsaved notes draft"'],
  "Notes discard smoke" => [ui_smoke_source, 'english: "Discard Note and Leave", simplifiedChinese: "放弃笔记并离开"'],
  "Preferences departure decision" => [preferences_source, "PreferencesDepartureGate.decision("],
  "Preferences application guard ordering" => [app_window_router_source, "continueAfterPreferencesApproval("],
  "Preferences window-close delegate guard" => [app_window_router_source, "final class PreferencesWindowCloseGuardToken"],
  "precise nested Preferences route" => [preferences_source, "destination.changesSelection("],
  "classification subsection protection" => [tags_preferences_source, "wizardProtection"],
  "category and rule editor snapshots" => [tags_rules_source, "RuleEditorDraftSnapshot"],
  "wizard draft departure callback" => [tagging_wizard_source, "onDepartureProtectionChange(departureProtection)"],
  "app-mapping pending-write protection" => [app_mappings_source, "isBusy: editState.hasPendingUpdates"],
  "Preferences draft preservation smoke" => [ui_smoke_source, 'app.buttons["preferences.navigation.keepEditing"]'],
}
missing_first_day_trust = first_day_trust_markers.map do |label, (source, marker)|
  label unless source.include?(marker)
end.compact
unless missing_first_day_trust.empty?
  abort "The first-day review loop must remain recoverable and single-flight: #{missing_first_day_trust.join(", ")}"
end
sheet_locale_injection = '.environment(\.locale, languageManager.currentLocale)'
unless pending_review_source.scan(sheet_locale_injection).length >= 4
  abort "Every Pending Review sheet must inherit the selected app language."
end
modal_locale_sources = {
  "Timeline revision and history sheets" => [File.read("Chronicle/Views/WorkBlockTimelineView.swift"), 2],
  "nested review split sheet" => [File.read("Chronicle/Views/ReviewRevisionSheet.swift"), 1],
  "portable archive sheet" => [File.read("Chronicle/Views/Preferences/PrivacyPreferencesView.swift"), 1],
  "health report sheet" => [File.read("Chronicle/Views/Preferences/SupportPreferencesView.swift"), 1],
  "report preview sheet" => [File.read("Chronicle/Views/DashboardReportsView.swift"), 1],
}
missing_modal_locale = modal_locale_sources.map do |label, (source, minimum_count)|
  label if source.scan(sheet_locale_injection).length < minimum_count
end.compact
unless missing_modal_locale.empty?
  abort "High-frequency modal flows must inherit the selected app language: #{missing_modal_locale.join(", ")}"
end
parent_locale_injection = '.environment(\.locale, locale)'
tag_color_source = File.read("Chronicle/Views/TagsRulesView.swift")
tag_badge_source = design_system[
  /struct TagBadge: View \{.*\z/m
]
unless tag_color_source.match?(
  /\.popover\(isPresented: popoverBinding\).*?TagColorPopoverContent\(.*?#{Regexp.escape(parent_locale_injection)}/m
) &&
       tag_badge_source&.match?(
         /\.popover\(isPresented: popoverPresented\).*?popoverContent.*?#{Regexp.escape(parent_locale_injection)}/m
       )
  abort "Tag color and reusable badge popovers must re-inject the presenting view's app locale."
end

localized_date_sources = {
  "health report dates" => File.read("Chronicle/Views/HealthCheckDetailsView.swift"),
  "revision range and split dates" => File.read("Chronicle/Views/ReviewRevisionSheet.swift"),
  "revision history dates" => File.read("Chronicle/Views/ReviewRevisionHistorySheet.swift"),
}
missing_localized_dates = localized_date_sources.map do |label, source|
  label unless source.include?("formatter.locale = locale") ||
               source.include?("AppLanguageManager.shared.makeDateFormatter()")
end.compact
unless missing_localized_dates.empty?
  abort "Presented report and revision dates must follow the selected app locale: #{missing_localized_dates.join(", ")}"
end
unless ui_smoke_source.include?('simplifiedChinese: "保护便携式档案"') &&
       ui_smoke_source.include?('surfaceLabel(english: "Check and repair", simplifiedChinese: "检查与修复")')
  abort "Portable Archive and Health Report must keep visible bilingual sheet assertions."
end
unless pending_review_source.match?(
  /private var batchCategoryControls:.*?\.accessibilityElement\(children: \.contain\).*?accessibilityIdentifier\("pendingReview\.batchControls"\)/m
)
  abort "Pending Review batch controls must preserve their child accessibility targets."
end
unexpected_dashboard_selection_owners = Dir["Chronicle/**/*.swift"].sort.reject do |path|
  path == "Chronicle/Views/DashboardView.swift"
end.select do |path|
  File.read(path).include?('@AppStorage("dashboard.selectedSection")')
end
unless unexpected_dashboard_selection_owners.empty?
  abort "Dashboard destination writes must pass through its live navigation guard: #{unexpected_dashboard_selection_owners.join(", ")}"
end

extract_swift_function = lambda do |source, name|
  signature_offset = source.index("func #{name}(")
  abort "Missing Swift function #{name}" unless signature_offset
  opening_brace = source.index("{", signature_offset)
  abort "Missing Swift body for #{name}" unless opening_brace
  depth = 0
  closing_brace = nil
  source.each_char.with_index do |character, index|
    next if index < opening_brace
    depth += 1 if character == "{"
    if character == "}"
      depth -= 1
      if depth.zero?
        closing_brace = index
        break
      end
    end
  end
  abort "Unbalanced Swift body for #{name}" unless closing_brace
  source[signature_offset..closing_brace]
end

activity_tracker_source = File.read("Chronicle/Services/Tracking/ActivityTracker.swift")
chronicle_app_source = File.read("Chronicle/ChronicleApp.swift")
runtime_unit_source = File.read("ChronicleTests/ChronicleTests.swift")
production_like_runtime_markers = {
  "closed runtime fixture enum" => [app_runtime_source, "enum UITestRuntimeFixtureKind: String, CaseIterable, Equatable"],
  "allowlisted success fixture" => [app_runtime_source, 'case automaticCaptureSuccess = "automatic-capture-success"'],
  "allowlisted failure fixture" => [app_runtime_source, 'case automaticCaptureWriteFailure = "automatic-capture-write-failure"'],
  "allowlisted no-event relaunch" => [app_runtime_source, 'case noEvents = "no-events"'],
  "DEBUG-only runtime fixture" => [app_runtime_source, "#if DEBUG\n    nonisolated enum UITestRuntimeFixtureKind"],
  "UI-mode fixture gate" => [app_runtime_source, 'environment["CHRONICLE_UI_TEST_MODE"] == "1"'],
  "exact support-root allowlist" => [app_runtime_source, "workspaceURL.deletingLastPathComponent()\n                == trustedWorkspaceContainer.standardizedFileURL"],
  "defaults-suite workspace binding" => [app_runtime_source, 'defaultsSuite == "com.Chronicle.Chronicle.ui-tests.\\(workspaceName)"'],
  "invalid fixture fails before storage" => [chronicle_app_source, "AppRuntime.hasInvalidUITestRuntimeFixtureRequest"],
  "production-like archive preparation" => [chronicle_app_source, "markerData: nil"],
  "real defaults startup policy" => [app_runtime_source, "isolatedStartupBypassPolicy("],
  "runtime enablement policy" => [app_runtime_source, "runtimeServicesDisabledPolicy("],
  "system observation isolation" => [activity_tracker_source, "startsRuntimeProducers: AppRuntime.permitsSystemActivityObservation"],
  "production runtime configuration" => [activity_tracker_source, "configuresProductionRuntime: !AppRuntime.disablesRuntimeServices"],
  "atomic deterministic observation admission" => [activity_tracker_source, "func ingestForegroundObservationsForTesting("],
  "shared foreground fixture ingress" => [app_delegate_source, "activityTracker.ingestForegroundObservationsForTesting("],
  "symlink-resistant runtime archive root" => [database_service_source, "AppRuntime.usesProductionLikeRuntimeFixture\n                ? FileManager.default.homeDirectoryForCurrentUser"],
  "system hot-key isolation" => [app_delegate_source, "guard AppRuntime.permitsSystemHotKeyRegistration"],
  "real raw-write one-shot fault" => [database_service_source, "remainingRawEventWriteFailures -= 1"],
  "fixture resolver unit regression" => [runtime_unit_source, "resolveUITestRuntimeFixture("],
  "one-shot fault unit regression" => [runtime_unit_source, 'rawEventWriteFailureCount: 1'],
}
missing_production_like_runtime = production_like_runtime_markers.map do |label, (source, marker)|
  label unless source.include?(marker)
end.compact
unless missing_production_like_runtime.empty?
  abort "The production-like automatic-capture gate is incomplete: #{missing_production_like_runtime.join(", ")}"
end

production_activation_body = extract_swift_function.call(
  activity_tracker_source,
  "handleActivation"
)
unless production_activation_body.include?("ingestForegroundObservations(")
  abort "The NSWorkspace activation path must share the deterministic foreground-observation ingest."
end
pause_guard_offset = production_activation_body.index("guard canObserveDesktop, !appState.trackingPaused else { return }")
window_title_offset = production_activation_body.index("capturedWindowTitle(bundleId: bundleId)")
unless pause_guard_offset && window_title_offset && pause_guard_offset < window_title_offset
  abort "Paused tracking must reject an activation before reading any Accessibility window title."
end

insert_raw_event_body = extract_swift_function.call(database_service_source, "insertRawEvent")
required_real_failure_path = [
  "beginCaptureWrite()",
  "remainingRawEventWriteFailures > 0",
  "insertRawEventInternal(event)",
  "endCaptureWrite(captureToken, succeeded: false)",
]
unless required_real_failure_path.all? { |marker| insert_raw_event_body.include?(marker) }
  abort "The runtime failure fixture must remain inside the real instrumented RawEvents write path."
end

runtime_journey_body = extract_swift_function.call(
  ui_smoke_source,
  "testProductionLikeRuntimeReviewJourney"
)
runtime_journey_markers = [
  "route: nil",
  "productionLikeRuntimeFixture: .automaticCaptureSuccess",
  'app.buttons["onboarding.finish"]',
  "FROM RawEvents",
  "ts = \\(runtimeAnchor + 60)",
  "FROM Activities",
  "end_time = \\(runtimeAnchor + 60)",
  "FROM WorkBlocks WHERE source = 'inferred'",
  'app.buttons["review.complete"]',
  "completeReview.isHittable",
  "FROM ReviewSnapshots",
  "FROM ReviewSnapshotBlocks",
  "reviewed_snapshot_id IS NOT NULL",
  'app.buttons["pendingReview.complete.viewTimeline"]',
  '"timeline.workBlock.reviewed:"',
  "productionLikeRuntimeFixture: .noEvents",
  "resetState: false",
  "app.state == .notRunning",
]
missing_runtime_journey = runtime_journey_markers.reject do |marker|
  runtime_journey_body.include?(marker)
end
unless missing_runtime_journey.empty?
  abort "The production-like review journey no longer proves the complete persisted chain: #{missing_runtime_journey.join(", ")}"
end

runtime_failure_body = extract_swift_function.call(
  ui_smoke_source,
  "testPendingReviewCaptureFailureEmptyStateSmoke"
)
runtime_failure_markers = [
  "productionLikeRuntimeFixture: .automaticCaptureWriteFailure",
  "FROM RawEvents",
  "FROM Activities",
  "FROM WorkBlocks",
  '"pendingReview.empty.openHealth"',
  'english: "Some activity wasn’t saved"',
  'english: "recording in the background"',
]
missing_runtime_failure = runtime_failure_markers.reject do |marker|
  runtime_failure_body.include?(marker)
end
unless missing_runtime_failure.empty?
  abort "The capture-failure UI gate no longer proves real failure and zero downstream rows: #{missing_runtime_failure.join(", ")}"
end
if runtime_failure_body.include?("captureWriteFailureCount:")
  abort "The capture-failure UI gate must not fall back to a synthetic AppState failure count."
end
runtime_release_plan = ChronicleUISmokeManifest.release_plan(
  File.read("script/run_ui_smoke.sh")
)
unless runtime_release_plan.fetch(:surfaces).include?(
  "testProductionLikeRuntimeReviewJourney"
)
  abort "The complete production-like runtime journey must block the formal UI release plan."
end
puts "ok: release UI gates prove real automatic capture, review completion, relaunch persistence, and raw-write failure truth"

puts "ok: first-day review creation is single-flight, recoverable, and connected to readable saved history"
puts "ok: Pending Review, Notes, and report drafts protect unsaved edits across navigation, window close, and app quit"

report_service_source = File.read("Chronicle/Services/Reports/ReportService.swift")
report_settings_source = File.read("Chronicle/Services/Reports/ReportSettings.swift")
report_template_source = File.read("Chronicle/Services/Reports/ReportTemplatePreset.swift")
review_markdown_source = File.read("Chronicle/Services/Reports/ReviewMarkdownExportService.swift")
health_details_source = File.read("Chronicle/Views/HealthCheckDetailsView.swift")
feedback_bundle_source = File.read("Chronicle/Services/DiagnosticsPackageService.swift")
review_revision_source = File.read("Chronicle/Views/ReviewRevisionSheet.swift")
work_block_timeline_source = File.read("Chronicle/Views/WorkBlockTimelineView.swift")
state_truth_markers = {
  "latest preview generation" => [report_workspace_source, "previewRequestGeneration"],
  "dismissed preview invalidation" => [report_workspace_source, "invalidatePreviewRequest()"],
  "accepted preview export before dismiss" => [report_workspace_source, "if onExport()"],
  "shared report export admission" => [report_service_source, "guard let ticket = beginExportOperation(.daily) else { return false }"],
  "report UI observes shared export state" => [report_workspace_source, "@ObservedObject private var reportService = ReportService.shared"],
  "report preview preserves Markdown block boundaries" => [report_workspace_source, "ForEach(Array(markdownLines.enumerated()), id: \\.offset)"],
  "report preview exposes readable assistive content" => [report_workspace_source, 'accessibilityIdentifier("reports.preview.document.content")'],
  "localized built-in report templates" => [report_template_source, "simplifiedChineseDailyTemplate"],
  "versioned report-template provenance" => [report_settings_source, "StoredTemplateConfiguration"],
  "custom report templates remain explicit" => [report_settings_source, "return configuration.customText ?? \"\""],
  "report requests capture rendering context" => [report_service_source, "let renderingContext = makeRenderingContext(for:"],
  "reviewed Markdown captures its language" => [review_markdown_source, "ReviewMarkdownRenderingContext("],
  "daily and weekly template controls have unique identities" => [report_workspace_source, 'accessibilityIdentifier("\\(accessibilityPrefix).template.text")'],
  "latest health attempt clears stale evidence" => [File.read("Chronicle/Services/HealthCheckService.swift"), "lastReport = nil"],
  "shared feedback-bundle admission" => [feedback_bundle_source, "guard activeCreation == nil else { return false }"],
  "health UI observes shared bundle state" => [health_details_source, "@ObservedObject private var feedbackBundleService = FeedbackBundleService.shared"],
  "portable archive state survives preference navigation" => [privacy_preferences_source, "@ObservedObject private var portableArchiveOperation = PortableArchiveOperationState.shared"],
  "revision editor locks during commit" => [review_revision_source, ".interactiveDismissDisabled(isCommitting)"],
  "revision success receipt survives refresh failure" => [work_block_timeline_source, "timeline.workBlocks.revisionStatus"],
}
missing_state_truth = state_truth_markers.map do |label, (source, marker)|
  label unless source.include?(marker)
end.compact
unless missing_state_truth.empty?
  abort "Long-running modal and export flows must preserve admission and truthful receipts: #{missing_state_truth.join(", ")}"
end
markdown_report_source = report_service_source[
  /private func renderReport\(.*?private func computeSwitchHotSlots\(/m
]
forbidden_english_markdown_fragments = [
  'headers: ["App", "Duration", "% Active"]',
  'headers: ["Tag", "Duration", "% Active"]',
  'return "_No data_"',
  'return "- None"',
  '" (Idle)"',
  '"1 session"',
  '" · Apps: ',
  ' switches"',
]
if markdown_report_source.nil? || forbidden_english_markdown_fragments.any? { |marker| markdown_report_source.include?(marker) }
  abort "Generated Markdown fragments must use the request's captured report language."
end
forbidden_review_markdown_literals = [
  '"## Chronicle work log"',
  '"### Review #',
  '"> Confirmed ',
  '? "manual" : "automatic"',
  '"#### Review note"',
]
if forbidden_review_markdown_literals.any? { |marker| review_markdown_source.include?(marker) }
  abort "Reviewed Markdown content must use its captured app language."
end
unless ui_smoke_source.include?('simplifiedChinese: "# 每日复盘"') &&
       ui_smoke_source.include?('simplifiedChinese: "# 每周复盘"')
  abort "The bilingual UI smoke must verify localized built-in report templates."
end
unless health_details_source.match?(
  /private func openGeneralPreferences\(\).*?onClose\(\).*?AppWindowRouter\.shared\.open\(\.settings\(\.general\)\)/m
)
  abort "Health Report must close before routing to the explicit General preferences destination."
end
unless health_details_source.match?(
  /private var header: some View.*?\.accessibilityElement\(children: \.contain\).*?\.accessibilityIdentifier\("selfCheck\.header"\)/m
)
  abort "Health Report header must preserve the close button's independent accessibility target."
end
puts "ok: modal requests and long-running operations retain truthful shared state"

unless app_runtime_source.match?(/#if DEBUG.*CHRONICLE_UI_TEST_ONBOARDING_HEALTH_STATE.*#endif/m) &&
       app_runtime_source.match?(/#if DEBUG.*CHRONICLE_UI_TEST_LAUNCH_AT_LOGIN_STATUS.*#endif/m) &&
       app_runtime_source.match?(/#if DEBUG.*CHRONICLE_UI_TEST_QUICK_MARKER_MINIMUM_SIZE.*#endif/m) &&
       app_runtime_source.include?('environment["CHRONICLE_UI_TEST_MODE"] == "1"') &&
       !health_service_source.include?("CHRONICLE_UI_TEST_ONBOARDING_HEALTH_STATE")
  abort "First-use UI fixtures must stay DEBUG-only, UI-test-gated, allowlisted, and outside the real health service."
end

date_range_source = File.read("Chronicle/Models/DateRangeMode.swift")
work_block_insights_source = File.read("Chronicle/Models/WorkBlockInsights.swift")
work_block_insights_view_source = File.read("Chronicle/Views/WorkBlockInsightsView.swift")
ui_test_source = File.read("ChronicleUITests/ChronicleUITests.swift")
annual_insights_markers = {
  "calendar-year range" => [date_range_source, "case year"],
  "monthly annual aggregation" => [work_block_insights_source, "trendBuckets("],
  "annual monthly chart" => [work_block_insights_view_source, '"insights.work_blocks.monthly.title"'],
  "annual user-flow coverage" => [ui_test_source, 'english: "Time by month"'],
}
missing_annual_insights = annual_insights_markers.map do |label, (source, marker)|
  label unless source.include?(marker)
end.compact
unless missing_annual_insights.empty?
  abort "Insights must retain its calendar-year range and monthly trend: #{missing_annual_insights.join(", ")}"
end
puts "ok: annual Insights remains connected from calendar range through monthly chart and UI coverage"

traceable_insights_markers = {
  "25-minute recorded-block threshold" => [work_block_insights_source, "focusBlockMinimumSeconds: Int64 = 25 * 60"],
  "hourly transition hotspot threshold" => [work_block_insights_source, "hotspotMinimumSwitchCount = 2"],
  "long-block evidence list" => [work_block_insights_view_source, 'accessibilityIdentifier("insights.workBlocks.focus.card")'],
  "transition evidence list" => [work_block_insights_view_source, 'accessibilityIdentifier("insights.workBlocks.switching.card")'],
  "evidence route request" => [work_block_insights_view_source, "appState.focusTimelineRange(title: title, startTime: startTime, endTime: endTime)"],
  "Timeline focus consumption" => [File.read("Chronicle/Views/WorkBlockTimelineView.swift"), "consumePendingTimelineFocus()"],
  "Timeline overlap highlight" => [File.read("Chronicle/Views/WorkBlockTimelineView.swift"), "row.endTime > activeFocusRange.startTime"],
  "aggregation regression" => [File.read("ChronicleTests/ChronicleTests.swift"), "testWorkBlockInsightsExposeLongBlocksAndHourlyTransitionEvidence"],
  "anti-overstatement regression" => [File.read("ChronicleTests/ChronicleTests.swift"), "testWorkBlockInsightsDoNotOverstateShortBlocksOrSparseTransitions"],
  "bilingual surface coverage" => [ui_test_source, '"insights.workBlocks.focus.card"'],
  "cross-midnight daily category evidence" => [work_block_insights_source, "dayCategorySeconds"],
  "bounded weekly category series" => [work_block_insights_source, "dailyCategoryChartBuckets("],
  "weekly structure chart" => [work_block_insights_view_source, 'accessibilityIdentifier("insights.workBlocks.weeklyStructure.card")'],
  "weekly total-preservation regression" => [File.read("ChronicleTests/ChronicleTests.swift"), "testWorkBlockInsightWeeklyCategoryBucketsPreserveTotalsAndUntaggedWork"],
  "weekly cross-midnight regression" => [File.read("ChronicleTests/ChronicleTests.swift"), "testWorkBlockInsightsSplitCategoryEvidenceAcrossMidnight"],
  "weekly bilingual surface coverage" => [ui_test_source, 'english: "Daily work structure"'],
}
missing_traceable_insights = traceable_insights_markers.map do |label, (source, marker)|
  label unless source.include?(marker)
end.compact
unless missing_traceable_insights.empty?
  abort "Insights evidence must remain descriptive, traceable, and connected to Timeline: #{missing_traceable_insights.join(", ")}"
end
puts "ok: Insights keeps long-block and transition evidence connected to focused Timeline review"
puts "ok: weekly Insights preserves cross-midnight tag totals in a bounded daily structure chart"

sqlcipher_database_source = File.read("Chronicle/Services/Database/SQLCipherDatabase.swift")
portable_archive_service_source = File.read("Chronicle/Services/Database/PortableArchiveService.swift")
database_key_store_source = File.read("Chronicle/Services/Database/DatabaseKeyStore.swift")
database_schema_source = File.read("Chronicle/Services/Database/DatabaseService+Schema.swift")
sqlcipher_test_source = File.read("ChronicleTests/SQLCipherDatabaseTests.swift")

def bounded_flow(source, start_marker, end_marker)
  start_index = source.index(start_marker)
  abort "Missing flow start: #{start_marker}" unless start_index
  end_index = source.index(end_marker, start_index + start_marker.length)
  abort "Missing flow end: #{end_marker}" unless end_index
  source[start_index...end_index]
end

def require_order(flow, label, markers)
  positions = markers.map { |marker| flow.index(marker) }
  unless positions.none?(&:nil?) &&
         positions.each_cons(2).all? { |left, right| left < right }
    abort "#{label}: #{markers.join(' -> ')}"
  end
end

portable_archive_markers = {
  "passphrase-keyed export" => [sqlcipher_database_source, "createPortableArchive("],
  "destination-device re-key" => [sqlcipher_database_source, "materializePortableArchive("],
  "read-only source copy" => [sqlcipher_database_source, "backupEncryptedDatabase("],
  "receipt-bound atomic install" => [sqlcipher_database_source, "installPendingPortableRestore("],
  "unified formal receipt" => [sqlcipher_database_source, "prepareUnavailablePortableRestore("],
  "restartable receipt install" => [sqlcipher_database_source, "installPendingPortableRestore("],
  "durable recovery manifest" => [sqlcipher_database_source, "finalizePendingPortableRestore("],
  "candidate encrypted-byte binding" => [sqlcipher_database_source, "let candidateSHA256: String?"],
  "durable installation authority" => [sqlcipher_database_source, "let candidateInstallationID: String?"],
  "healthy original-byte authority" => [sqlcipher_database_source, "let originalPrimarySHA256: String?"],
  "healthy original-installation authority" => [sqlcipher_database_source, "let originalPrimaryInstallationID: String?"],
  "post-swap content re-attestation" => [sqlcipher_database_source, "requirePortableRestoreCandidateContentBinding("],
  "first-open validation claim" => [sqlcipher_database_source, "beginHealthyPortableRestoreValidation("],
  "durable validation pass" => [sqlcipher_database_source, "completeHealthyPortableRestoreValidation("],
  "automatic healthy rollback" => [sqlcipher_database_source, "rollbackHealthyPortableRestoreValidation("],
  "authenticated rollback notice scan" => [sqlcipher_database_source, "healthyPortableRestoreRollbackNoticeTransactionIDs("],
  "candidate-sidecar rollback journal" => [sqlcipher_database_source, "PortableRestoreValidationRollbackReceipt"],
  "portable schema compatibility" => [sqlcipher_database_source, "requirePortableArchiveSchemaCompatibility("],
  "side-effect-free key plan" => [database_key_store_source, "planPortableRestoreKey("],
  "durable planned-key persistence" => [database_key_store_source, "persistPlannedPortableRestoreKey("],
  "exact staged-key cancellation" => [database_key_store_source, "cancelStagedPortableRestoreKey("],
  "durable pre-formal staging authority" => [sqlcipher_database_source, "beginUnavailablePortableRestoreStaging("],
  "identity-bound staging candidate claim" => [sqlcipher_database_source, "bindUnavailablePortableRestoreStagingCandidate("],
  "abandoned control-temp convergence" => [sqlcipher_database_source, "removeAbandonedPortableRestoreControlFiles("],
  "startup receipt reconciliation" => [database_schema_source, "reconcilePendingPortableRestoreIfNeeded()"],
  "startup staging rollback" => [database_schema_source, "reconcileStagedPortableRestoreIfNeeded()"],
  "post-open healthy cleanup" => [database_schema_source, "reconcileCompletedPortableRestoreCleanupAfterValidation("],
  "queue-confined rollback notice outcome" => [database_service_source, "DatabaseInitializationOutcome"],
  "current-archive rollback notice collection" => [database_schema_source, "portableRestoreRollbackNoticeTransactionIDs.formUnion("],
  "persistent rollback notice acknowledgement" => [runtime_performance_source, "dismissArchiveRecoveryNotice(id:"],
  "startup rollback notice presentation" => [app_delegate_source, "presentArchiveRecoveryNotice("],
  "destination-preserving rollback notice route" => [File.read("Chronicle/App/AppWindowRouter.swift"), "openDashboardPreservingSelection()"],
  "actionable rollback notice UI" => [status_views_source, 'accessibilityIdentifier("archive.recoveryNotice.openHealth")'],
  "visible-only rollback announcement" => [status_views_source, "guard isPresentationVisible else { return }"],
  "cleanup installation-ID selection" => [sqlcipher_database_source, "currentInstallationID: String"],
  "create service" => [portable_archive_service_source, "func createPortableArchive("],
  "restore service" => [portable_archive_service_source, "func restorePortableArchive("],
  "healthy replacement intent" => [portable_archive_service_source, "case replaceAvailableArchive"],
  "unavailable recovery intent" => [portable_archive_service_source, "case recoverUnavailableArchive"],
  "wipe-serialized recovery preparation" => [portable_archive_service_source, "retainSharedPortableRestorePreparationLock("],
  "deadlock-free two-phase handoff" => [portable_archive_service_source, "DispatchQueue.main.async { [self] in"],
  "commit queued after runtime drain" => [portable_archive_service_source, "commitReceiptBoundPortableArchive("],
  "create UI" => [privacy_preferences_source, 'accessibilityIdentifier("privacy.portableArchive.create")'],
  "restore UI" => [privacy_preferences_source, 'accessibilityIdentifier("privacy.portableArchive.restore")'],
  "create requires a healthy live archive" => [privacy_preferences_source, "|| !appState.archiveReady"],
  "restore remains available without a live archive" => [privacy_preferences_source, "|| isPortableArchivePickerPresented"],
  "one-shot disaster-recovery route" => [File.read("Chronicle/App/AppWindowRouter.swift"), "case portableArchiveRestore"],
  "round-trip coverage" => [sqlcipher_test_source, "testPortableArchiveRoundTripUsesPassphraseAndNewDeviceKey"],
  "atomic-install coverage" => [sqlcipher_test_source, "testPortableArchiveInstallAtomicallyReplacesLiveArchive"],
  "residual-cleanup coverage" => [sqlcipher_test_source, "testPortableRestoreCandidateCleanupRemovesOnlyVerifiedDeviceArchive"],
  "wrong-key disaster coverage" => [sqlcipher_test_source, "testUnavailablePortableRestoreReplacesWrongKeyArchiveAndReopensWithExistingKey"],
  "missing-key disaster coverage" => [sqlcipher_test_source, "testUnavailablePortableRestoreCreatesMissingKeyOnceAndRestartReusesIt"],
  "pre-commit immutability coverage" => [sqlcipher_test_source, "testUnavailablePortableRestoreWrongPassphraseDoesNotPrepareKeyOrMutateArchive"],
  "sidecar retention coverage" => [sqlcipher_test_source, "testUnavailablePortableRestoreRetainsCanonicalSidecarsAtRecoveryNames"],
  "finalization crash coverage" => [sqlcipher_test_source, "testInstalledPortableRestoreHotMarkerDropJournalRecoversOnRestartWithoutRebindingCanonicalInode"],
  "pre-formal staging durability coverage" => [sqlcipher_test_source, "testUnavailablePortableRestoreDurablyBindsStageAndCandidateBeforePersistingKey"],
  "staging-only restart coverage" => [sqlcipher_test_source, "testStagingOnlyRestartRollsBackCandidateAndPendingKeyWithoutActivationAndIsIdempotent"],
  "staging ownership isolation coverage" => [sqlcipher_test_source, "testStagingRollbackRejectsAnotherPreparersExpectedKeyPlanBeforeDeletingAnything"],
  "staging temp convergence coverage" => [sqlcipher_test_source, "testStagingRollbackRemovesStrictControlWriteTemporariesAndAbandonedQuarantine"],
  "temp-only crash convergence coverage" => [sqlcipher_test_source, "testStagingRollbackRemovesTempOnlyCrashStateWithoutCanonicalAuthority"],
  "formal-before-manifest ordering coverage" => [sqlcipher_test_source, "testFinalizePendingPortableRestoreKeepsFormalReceiptPendingUntilStagingCleanupSucceeds"],
  "receipt temporary wipe coverage" => [sqlcipher_test_source, "testWipeClaimsStrictPortableRestoreReceiptWriteTemporaryButPreservesMalformedLookalikes"],
  "healthy receipt commit coverage" => [sqlcipher_test_source, "testAvailablePortableRestoreUsesReceiptBoundCommitAndCleansHealthyRollbackSet"],
  "marker-preserving tamper coverage" => [sqlcipher_test_source, "testAvailablePortableRestoreRejectsSameInodeMarkedLogicalCandidateTampering"],
  "source snapshot mutation coverage" => [sqlcipher_test_source, "testPortableMaterializationRejectsSameInodeSourceMutationAfterPreview"],
  "shared rollback coverage" => [sqlcipher_test_source, "testReusablePortableRestoreStagingRollsBackUnderRetainedSharedLock"],
  "formal healthy restart coverage" => [sqlcipher_test_source, "testHealthyFormalReceiptBeforeSwapConvergesAcrossTwoLaunches"],
  "repeated healthy restore coverage" => [sqlcipher_test_source, "testRepeatedHealthyPortableRestoresUseInstallationIdentityForCompletedAuthority"],
  "cleanup contention coverage" => [sqlcipher_test_source, "testValidatedHealthyCleanupDefersWhenAnotherProcessHoldsSharedLock"],
  "healthy first-open rollback coverage" => [sqlcipher_test_source, "testHealthyPortableRestoreFirstOpenFailureRollsBackOriginalAndDoesNotRetryCandidate"],
  "persistent rollback notice coverage" => [File.read("ChronicleTests/ChronicleTests.swift"), "testArchiveRecoveryNoticePersistsUntilMatchingExplicitAcknowledgement"],
  "bilingual rollback notice relaunch coverage" => [ui_test_source, "testArchiveRecoveryNoticeOpensAppHealthAndDoesNotRepeatAfterAcknowledgement"],
}
missing_portable_archive = portable_archive_markers.map do |label, (source, marker)|
  label unless source.include?(marker)
end.compact
unless missing_portable_archive.empty?
  abort "Portable archive recovery must remain complete and fail-closed: #{missing_portable_archive.join(", ")}"
end

restore_service_index = portable_archive_service_source.index(
  "func restorePortableArchive("
)
unavailable_case_index = portable_archive_service_source.index(
  "case .recoverUnavailableArchive",
  restore_service_index || 0
)
abort "Unavailable portable recovery flow is missing." unless unavailable_case_index
unavailable_flow_end = portable_archive_service_source.index(
  "private func schedulePortableRestoreCommit(",
  unavailable_case_index
)
abort "Unavailable portable recovery flow boundary is missing." unless unavailable_flow_end
unavailable_flow = portable_archive_service_source[unavailable_case_index...unavailable_flow_end]
staging_order = [
  "beginUnavailablePortableRestoreStaging(",
  "bindUnavailablePortableRestoreStagingCandidate(",
  "persistPlannedPortableRestoreKey(",
  "expectedCandidateIdentity: stagingCandidate.candidateIdentity",
].map { |marker| unavailable_flow.index(marker) }
unless staging_order.none?(&:nil?) && staging_order == staging_order.sort
  abort "Unavailable recovery must durably stage and claim the candidate before persisting its pending key or materializing SQLite pages."
end

available_case_index = portable_archive_service_source.index("case .replaceAvailableArchive")
available_case_end = portable_archive_service_source.index(
  "case .recoverUnavailableArchive",
  available_case_index || 0
)
abort "Healthy portable replacement flow is missing." unless available_case_index && available_case_end
available_flow = portable_archive_service_source[available_case_index...available_case_end]
healthy_staging_order = [
  "beginUnavailablePortableRestoreStaging(",
  "bindUnavailablePortableRestoreStagingCandidate(",
  "persistPlannedPortableRestoreKey(",
  "materializePortableArchive(",
  "schedulePortableRestoreCommit(",
].map { |marker| available_flow.index(marker) }
unless healthy_staging_order.none?(&:nil?) && healthy_staging_order == healthy_staging_order.sort
  abort "Healthy replacement must use the same durable staging and formal receipt handoff before stopping runtime."
end
if portable_archive_service_source.include?("installRestoredArchive(")
  abort "Production portable restore must not bypass the receipt-bound install state machine."
end
if database_schema_source.include?("removeVerifiedPortableRestoreCandidates(")
  abort "A normal shared database open must not sweep a peer's receipt-owned restore candidate."
end

finalize_flow = bounded_flow(
  sqlcipher_database_source,
  "nonisolated static func finalizePendingPortableRestore(",
  "nonisolated static func removeVerifiedPortableRestoreCandidates("
)
require_order(
  finalize_flow,
  "Healthy restore must establish validation authority before manifest publication",
  [
    "finalizeUnavailablePortableRestoreStagingCommit(",
    "ensurePendingPortableRestoreValidationControl(",
    "portableRestoreManifestURL(",
    "renameExclusively(",
  ]
)

begin_validation_flow = bounded_flow(
  sqlcipher_database_source,
  "nonisolated static func beginHealthyPortableRestoreValidation(",
  "nonisolated static func completeHealthyPortableRestoreValidation("
)
require_order(
  begin_validation_flow,
  "Pending validation must become active before candidate validation starts",
  ["case .phase(.pending):", "to: .active", "return .validate("]
)
active_validation_case_index = begin_validation_flow.index("case .phase(.active):")
abort "Interrupted active validation recovery branch is missing." unless active_validation_case_index
active_validation_flow = begin_validation_flow[active_validation_case_index..]
require_order(
  active_validation_flow,
  "Interrupted active validation must roll back before reporting terminal recovery",
  [
    "case .phase(.active):",
    "rollbackHealthyPortableRestoreValidation(",
    "return .rolledBack(",
  ]
)

complete_validation_flow = bounded_flow(
  sqlcipher_database_source,
  "nonisolated static func completeHealthyPortableRestoreValidation(",
  "nonisolated static func rollbackHealthyPortableRestoreValidation("
)
abort "Successful portable-restore validation must durably become passed." unless
  complete_validation_flow.include?("to: .passed")

database_open_flow = bounded_flow(
  database_schema_source,
  "private func performDatabaseOpen(",
  "private func reconcilePendingPortableRestoreIfNeeded("
)
require_order(
  database_open_flow,
  "Full open must pass validation and cleanup before publishing recovery notices",
  [
    "beforeCompletedPortableRestoreValidationCommit()",
    "completeHealthyPortableRestoreValidation(",
    "reconcileCompletedPortableRestoreCleanupAfterValidation(",
    "healthyPortableRestoreRollbackNoticeTransactionIDs(",
    "isInitialized = true",
  ]
)

rollback_notice_flow = bounded_flow(
  sqlcipher_database_source,
  "nonisolated static func healthyPortableRestoreRollbackNoticeTransactionIDs(",
  "nonisolated static func completeHealthyPortableRestoreValidation("
)
require_order(
  rollback_notice_flow,
  "Rollback notices must authenticate terminal evidence and bind it to the current archive generation",
  [
    "isCanonicalArchiveContentIdentifier(currentInstallationID)",
    "validateArchiveLifecycleLock(",
    "inspectPathState(",
    "portableRestoreValidationEntries(",
    "validatedPortableRestoreRollbackTerminal(",
    "terminal.originalPrimaryIdentity == canonicalIdentity",
    "terminal.originalPrimaryInstallationID == currentInstallationID",
    "return matching",
  ]
)
unless rollback_notice_flow.scan("validateArchiveLifecycleLock(").length == 2
  abort "Rollback notice inspection must validate the retained lifecycle lock before and after reading terminal evidence."
end

unless runtime_performance_source.match?(
  /func dismissArchiveRecoveryNotice\(id: String\).*?notice\.id == id.*?acknowledgedArchiveRecoveryTransactionIDs\.formUnion\(notice\.transactionIDs\).*?archiveRecoveryNotice = nil/m
)
  abort "Recovery acknowledgement must match the currently presented notice before persisting or clearing it."
end
unless app_delegate_source.match?(
  /presentArchiveRecoveryNotice\(.*?transactionIDs: outcome\.recoveredPreviousArchiveTransactionIDs.*?\), self\.appState\.onboardingCompleted \{.*?openDashboardPreservingSelection\(\)/m
)
  abort "A startup recovery notice must preserve Welcome until onboarding finishes and preserve the user's Dashboard destination afterward."
end
recovery_route_flow = bounded_flow(
  File.read("Chronicle/App/AppWindowRouter.swift"),
  "func openDashboardPreservingSelection()",
  "/// Opens the capture panel with an explicit semantic mode."
)
if recovery_route_flow.include?(".apply(") ||
   recovery_route_flow.include?("openDashboardScene(destination:")
  abort "The recovery-notice route must not rewrite the user's persisted Dashboard destination."
end

cleanup_flow = bounded_flow(
  sqlcipher_database_source,
  "nonisolated static func finalizeCompletedPortableRestoreCleanup(",
  "nonisolated static func hasPortableRestoreCandidateArtifacts("
)
require_order(
  cleanup_flow,
  "Cleanup must authenticate passed state before deleting rollback files",
  [
    "requirePassedPortableRestoreValidation(",
    "removeCompletedPortableRestoreRecoveryArtifacts(",
  ]
)

database_open_orchestration = bounded_flow(
  database_schema_source,
  "private func openDatabaseIfNeeded(",
  "private func performDatabaseOpen("
)
begin_validation_index = database_open_orchestration.index(
  "SQLCipherDatabase.beginHealthyPortableRestoreValidation("
)
candidate_open_index = database_open_orchestration.index("try performDatabaseOpen(")
rollback_index = database_open_orchestration.index(
  "try SQLCipherDatabase.rollbackHealthyPortableRestoreValidation(",
  candidate_open_index || 0
)
retry_previous_index = database_open_orchestration.index(
  "openDatabaseIfNeeded(allowHealthyRestoreRollbackRetry: false)",
  rollback_index || 0
)
unless [
  begin_validation_index,
  candidate_open_index,
  rollback_index,
  retry_previous_index,
].none?(&:nil?) &&
       begin_validation_index < candidate_open_index &&
       candidate_open_index < rollback_index &&
       rollback_index < retry_previous_index
  abort "Database startup must claim validation, attempt full open, roll back failure, then reopen the previous archive once."
end

staged_reconcile_start = database_schema_source.index(
  "private func reconcileStagedPortableRestoreIfNeeded()"
)
staged_reconcile_end = database_schema_source.index(
  "func createTablesIfNeeded()",
  staged_reconcile_start || 0
)
abort "Startup staging-reconciliation flow is missing." unless staged_reconcile_start && staged_reconcile_end
staged_reconcile_source = database_schema_source[staged_reconcile_start...staged_reconcile_end]
forbidden_staging_commit_calls = [
  "resumePortableRestoreKey(",
  "activatePortableRestoreKey(",
  "installPendingPortableRestore(",
]
if forbidden_staging_commit_calls.any? { |marker| staged_reconcile_source.include?(marker) }
  abort "Staging-only startup recovery must never activate a key or install an archive."
end
puts "ok: unavailable recovery stages before Keychain persistence and keeps staging rollback separate from formal commit authority"
puts "ok: healthy replacement uses source/content binding, receipt authority, restart convergence, and post-open cleanup"
project = File.read("Chronicle.xcodeproj/project.pbxproj")
versions = project.scan(/MARKETING_VERSION = ([^;]+);/).flatten.map(&:strip).uniq
abort "Expected one MARKETING_VERSION while checking portable-archive docs" unless versions.length == 1
release_tag = ENV.fetch("RELEASE_TAG", "").strip
documented_tag = release_tag.empty? ? "v#{versions.fetch(0)}" : release_tag
obsolete_portability_claims = [
  "README.md",
  "docs/data-safety.md",
  "docs/privacy-and-permissions.md",
  "docs/migrations-and-upgrades.md",
  "docs/releases/#{documented_tag}.md",
].select do |path|
  File.read(path).match?(/does not yet provide (?:portable )?encrypted-archive export\/import/i)
end
unless obsolete_portability_claims.empty?
  abort "Portable archive documentation still contains obsolete limitations: #{obsolete_portability_claims.join(", ")}"
end
puts "ok: portable archive export, verification, device re-key, atomic restore, cleanup, UI, tests, and docs remain connected"

report_folder_access_source = File.read("Chronicle/Services/Reports/ReportFolderAccessCoordinator.swift")
report_settings_source = File.read("Chronicle/Services/Reports/ReportSettings.swift")
report_service_source = File.read("Chronicle/Services/Reports/ReportService.swift")
coordinated_writer_source = File.read("Chronicle/Services/Reports/CoordinatedFileWriter.swift")
report_view_source = File.read("Chronicle/Views/DashboardReportsView.swift")
review_export_source = File.read("Chronicle/Services/Reports/ReviewMarkdownExportService.swift")
diagnostics_service_source = File.read("Chronicle/Services/DiagnosticsPackageService.swift")
health_check_source = File.read("Chronicle/Services/HealthCheckService.swift")
export_history_test_source = File.read("ChronicleTests/ExportHistoryTests.swift")
chronicle_test_source = File.read("ChronicleTests/ChronicleTests.swift")
diagnostics_test_source = File.read("ChronicleTests/DiagnosticsPackageServiceTests.swift")
report_destination_markers = {
  "ordered bookmark access" => [report_folder_access_source, "func withAccess<Value>("],
  "read-only destination probe" => [report_folder_access_source, "struct ReportDestinationHealthProbe"],
  "explicit unchecked state" => [report_folder_access_source, 'case notChecked = "not_checked"'],
  "stale-bookmark compare-and-swap" => [report_settings_source, "func replaceBookmarkData("],
  "daily export coordinator" => [report_service_source, "folderAccessCoordinator.withAccess("],
  "review export coordinator" => [review_export_source, "folderAccessCoordinator.withAccess("],
  "review projection uses the immutable snapshot window" => [review_export_source, "let snapshotStart = detail.snapshot.rangeStart"],
  "empty review days remain eligible for stale-block cleanup" => [review_export_source, "hasReviews: !reviews.isEmpty"],
  "diagnostics background probe" => [diagnostics_service_source, "destinationQueue.async"],
  "diagnostics truthful not-run mode" => [health_check_source, 'destinationHealthWasChecked ? "read_only" : "not_run"'],
  "zero-write probe coverage" => [export_history_test_source, "testLiveDestinationHealthProbeIsReadOnlyAndLeavesDirectoryUnchanged"],
  "bookmark CAS coverage" => [export_history_test_source, "testReportSettingsStaleBookmarkCompareAndSwapPreservesNewSelection"],
  "CSV exact ownership ledger" => [report_service_source, "final class CSVExportOwnershipStore"],
  "CSV schema-v2 receipt token" => [report_service_source, "static let currentSchemaVersion = 2"],
  "CSV UUID receipt token" => [report_service_source, "let id: UUID"],
  "CSV identity-bound authorization" => [report_service_source, "receipt.fileIdentity == fileIdentity"],
  "CSV content-bound authorization" => [report_service_source, "receipt.contentSHA256 == expectedHash"],
  "CSV observed-token authorization" => [report_service_source, "receipt == observedReceipt"],
  "CSV conditional receipt invalidation" => [report_service_source, "func invalidateIfCurrent("],
  "CSV commit proof recording" => [report_service_source, "proof: CoordinatedFileWriter.CommitProof"],
  "CSV O_EXCL numbered retry" => [report_service_source, "for index in 0..<10_000"],
  "CSV final-path disposition" => [report_service_source, "disposition: index == 0 ? .createdNewFile : .savedNumberedCopy"],
  "CSV preserved-conflict outcome" => [report_service_source, "let preservedConflictingFiles: Bool"],
  "CSV safe replacement preference" => [report_settings_source, "replaceOwnedCsvExports"],
  "CSV persisted neutral disposition" => [report_settings_source, "lastCsvExportDisposition"],
  "Timesheet persisted neutral disposition" => [report_settings_source, "lastTimesheetExportDisposition"],
  "CSV persisted conflict outcome" => [report_settings_source, "lastCsvExportPreservedConflictingFiles"],
  "shared localized disposition receipt" => [report_view_source, "localizedDelimitedExportSuccessReceipt("],
  "CSV disposition storage coverage" => [chronicle_test_source, "CSVExportDisposition.createdNewFile.rawValue"],
  "CSV disposition relaunch coverage" => [ui_test_source, '"reports.lastCsvExportDisposition": "saved_numbered_copy"'],
  "English CSV conflict outcome copy" => [File.read("Chronicle/en.lproj/Localizable.strings"), '"reports.csv.created_preserving_conflicts"'],
  "Chinese CSV conflict outcome copy" => [File.read("Chronicle/zh-Hans.lproj/Localizable.strings"), '"reports.csv.created_preserving_conflicts"'],
  "CSV safe replacement explanation" => [report_view_source, "reports.csv.replace_owned_detail"],
  "CSV safe replacement accessibility" => [report_view_source, 'accessibilityIdentifier("reports.csv.replaceOwnedExports")'],
  "pre-swap hard-link rejection" => [coordinated_writer_source, "destination.linkCount == 1"],
  "unknown CSV preservation coverage" => [export_history_test_source, "testReportCSVReplaceOwnedPreservesUnknownSameNameAndCreatesNumberedCopy"],
  "edited CSV preservation coverage" => [export_history_test_source, "testReportCSVOwnershipReceiptReplacesExactFileThenPreservesExternalEdit"],
  "unknown timesheet preservation coverage" => [export_history_test_source, "testReportTimesheetReplaceOwnedPreservesUnknownSameNameAndCreatesNumberedCopy"],
  "owned numbered CSV lifecycle coverage" => [export_history_test_source, "testReportCSVReplaceOwnedUpdatesReceiptOwnedNumberedCopyBehindUnknownBase"],
  "timesheet ownership lifecycle coverage" => [export_history_test_source, "testReportTimesheetOwnershipLifecycleReplacesExactFileThenPreservesExternalEdit"],
  "stale CSV writer receipt coverage" => [export_history_test_source, "testReportCSVStaleWriterPreservesWinnerReceiptAndSavesNumberedCopy"],
  "CSV hard-link coverage" => [export_history_test_source, "testCoordinatedWriterRejectsHardLinkedDestinationBeforeSwapWithoutChangingEitherLink"],
  "CSV exact proof coverage" => [chronicle_test_source, "testCSVExportOwnershipStoreMatchesExactCommitProof"],
  "CSV byte-identical identity coverage" => [chronicle_test_source, "testCSVExportOwnershipStoreRejectsByteIdenticalDifferentFileIdentity"],
  "CSV edited-content coverage" => [chronicle_test_source, "testCSVExportOwnershipStoreRejectsEditedContent"],
  "CSV corrupt-ledger coverage" => [chronicle_test_source, "testCSVExportOwnershipStoreTreatsCorruptDefaultsReceiptAsUnowned"],
  "CSV legacy-preference coverage" => [chronicle_test_source, "testLegacyCSVOverwritePreferenceMigratesOnlyToReplaceOwnedIntent"],
  "cross-day revision cleanup coverage" => [export_history_test_source, "testReviewedMarkdownCrossDayRevisionClearsStaleManagedDayWithoutTouchingUserContent"],
  "diagnostics probe coverage" => [diagnostics_test_source, "testSuccessfulDiagnosticsProbesDestinationsOffMainAndReconcilesBookmarkOnMain"],
  "non-content recovery presence" => [diagnostics_service_source, "archiveRecoveryNoticePending"],
  "recovery support-package privacy coverage" => [diagnostics_test_source, 'XCTAssertNil(runtime["archiveRecoveryTransactionIDs"])'],
}
missing_report_destinations = report_destination_markers.map do |label, (source, marker)|
  label unless source.include?(marker)
end.compact
unless missing_report_destinations.empty?
  abort "Report destinations must remain read-only, current-selection-bound, and truthfully diagnosed: #{missing_report_destinations.join(", ")}"
end
if report_service_source.include?("settings.overwriteCsvExports") ||
   report_service_source.match?(/private func writeCSV\(.*?overwrite\s*\?\s*targetURL/m)
  abort "CSV exports must never treat the legacy overwrite preference as authority over an arbitrary same-name file."
end
if report_service_source.include?("preservedExistingFile")
  abort "CSV export results must persist final write disposition and preserved-conflict state separately."
end
if diagnostics_service_source.include?("archiveRecoveryTransactionIDs")
  abort "Support packages may record recovery presence, count, time, and acknowledgement state, never rollback transaction IDs."
end
puts "ok: report destinations share ordered bookmark access, read-only health probes, CAS refresh, truthful diagnostics, and identity-bound CSV replacement"

hot_key_manager_source = File.read("Chronicle/Services/HotKeyManager.swift")
shortcut_settings_source = File.read("Chronicle/Services/QuickCaptureShortcutSettings.swift")
shortcut_model_source = File.read("Chronicle/Models/GlobalHotKeyShortcut.swift")
shortcut_recorder_source = File.read("Chronicle/Components/GlobalShortcutRecorder.swift")
shortcut_markers = {
  "validated shortcut model" => [shortcut_model_source, "modifierCount >= 2 && hasPrimaryModifier"],
  "persisted independent settings" => [shortcut_settings_source, "settings.quickCaptureShortcut"],
  "conflict-safe previous registration" => [hot_key_manager_source, "previousRestored"],
  "General settings surface" => [general_preferences_source, "quickCaptureShortcutSection"],
  "accessible shortcut recorder" => [shortcut_recorder_source, 'accessibilityIdentifier("preferences.quickCaptureShortcut.recorder")'],
  "runtime health warning" => [health_check_source, 'message: "Global Quick Note shortcut is unavailable."'],
  "shortcut model coverage" => [File.read("ChronicleTests/ChronicleTests.swift"), "testGlobalHotKeyShortcutRequiresSafeModifiersAndBuildsReadableLabels"],
  "conflict rollback coverage" => [File.read("ChronicleTests/ChronicleTests.swift"), "testGlobalHotKeyConflictRestoresPreviousShortcutAndDoesNotPersistReplacement"],
}
missing_shortcut_markers = shortcut_markers.map do |label, (source, marker)|
  label unless source.include?(marker)
end.compact
unless missing_shortcut_markers.empty?
  abort "Quick-capture shortcut must remain configurable, conflict-safe, and diagnosable: #{missing_shortcut_markers.join(", ")}"
end
puts "ok: Quick Note shortcut remains configurable, conflict-safe, persistent, accessible, and visible to App Health"

retired_localization_key = lambda do |key|
  retired_general_status_keys = %w[
    preferences.status.dock_backup
    preferences.status.menu_bar
    preferences.status.dynamic_dock
  ]
  key.start_with?("overview.") ||
    key.start_with?("markers.") ||
    key.start_with?("dashboard.stats.") ||
    key.start_with?("dashboard.timeline.") ||
    key.start_with?("support.release_safety.") ||
    key.start_with?("support.update_channel.") ||
    key.start_with?("support.path.") ||
    key.start_with?("preferences.daily_use.") ||
    key.start_with?("preferences.summary.") ||
    key.start_with?("preferences.general.overview.") ||
    key.start_with?("privacy.capture.safety.") ||
    key.start_with?("privacy.feedback_bundle.") ||
    key.start_with?("timeline.batch.") ||
    key == "privacy.create_feedback_bundle" ||
    key == "privacy.open_migration_guide" ||
    retired_general_status_keys.include?(key) ||
    (key.start_with?("stats.") && key != "stats.untagged")
end
retired_localization_entries = %w[
  Chronicle/en.lproj/Localizable.strings
  Chronicle/zh-Hans.lproj/Localizable.strings
].flat_map do |path|
  File.readlines(path).map do |line|
    key = line[/^"([^"]+)"\s*=/, 1]
    "#{path}: #{key}" if key && retired_localization_key.call(key)
  end.compact
end
unless retired_localization_entries.empty?
  abort "Localization for retired Overview, Markers, Dashboard Stats/Timeline, Stats, maintainer-facing Support, duplicate General surfaces, and the title-safety proxy must stay removed: #{retired_localization_entries.join(", ")}"
end

surface_paths = %w[
  Chronicle/App/AppDelegate.swift
  Chronicle/ContentView.swift
  Chronicle/Components/DateNavigationHeader.swift
  Chronicle/Components/QuickMarkerEntryView.swift
  Chronicle/Services/HealthCheckService.swift
  Chronicle/Services/MaintenanceService.swift
  Chronicle/Services/Reports/ReportService.swift
  Chronicle/Services/Reports/ReportSettings.swift
  Chronicle/Views/AppMappingsView.swift
  Chronicle/Views/DashboardDebugView.swift
  Chronicle/Views/DashboardReportsView.swift
  Chronicle/Views/ExportIntegrationsView.swift
  Chronicle/Views/HealthCheckDetailsView.swift
  Chronicle/Views/NotesLibraryView.swift
  Chronicle/Views/OnboardingView.swift
  Chronicle/Views/PendingReviewView.swift
  Chronicle/Views/ReviewRevisionSheet.swift
  Chronicle/Views/TaggingSetupWizardView.swift
  Chronicle/Views/TagsRulesView.swift
  Chronicle/Views/WorkBlockInsightsView.swift
  Chronicle/Views/WorkBlockTimelineView.swift
  Chronicle/Views/Preferences/GeneralPreferencesView.swift
  Chronicle/Views/Preferences/PrivacyPreferencesView.swift
  Chronicle/Views/Preferences/SupportPreferencesView.swift
]

missing = surface_paths.reject { |path| File.file?(path) }
abort "User-facing error boundary paths are missing: #{missing.join(", ")}" unless missing.empty?

violations = surface_paths.flat_map do |path|
  File.readlines(path).each_with_index.map do |line, index|
    "#{path}:#{index + 1}:#{line.strip}" if line.include?(".localizedDescription")
  end.compact
end

unless violations.empty?
  warn violations.join("\n")
  abort "Raw LocalizedError text is forbidden on guarded user surfaces. Log technicalDescription and show UserFacingErrorMessage copy instead."
end

unsafe_runtime_error_assignments = Dir.glob("Chronicle/**/*.swift").sort.flat_map do |path|
  File.readlines(path).each_with_index.map do |line, index|
    next unless line.match?(/\.lastDbErrorMessage\s*=\s*(?!=)/)
    next if line.match?(/\.lastDbErrorMessage\s*=\s*(?:safeMessage|nil)\b/)
    "#{path}:#{index + 1}:#{line.strip}"
  end.compact
end

unless unsafe_runtime_error_assignments.empty?
  warn unsafe_runtime_error_assignments.join("\n")
  abort "Shared runtime error state accepts only a safeMessage or nil; technical error text must stay in AppLogger."
end

report_settings = File.read("Chronicle/Services/Reports/ReportSettings.swift")
report_service = File.read("Chronicle/Services/Reports/ReportService.swift")
report_view = File.read("Chronicle/Views/DashboardReportsView.swift")
required_export_receipt_boundaries = [
  "self.lastDailyExportFileName = fileName",
  "self.lastWeeklyExportFileName = fileName",
  "self.lastCsvExportFileName = fileName",
  "self.lastTimesheetExportFileName = fileName",
  "defaults.removeObject(forKey: Keys.lastDailyExportMessage)",
  "defaults.removeObject(forKey: Keys.lastWeeklyExportMessage)",
  "defaults.removeObject(forKey: Keys.lastCsvExportMessage)",
  "defaults.removeObject(forKey: Keys.lastTimesheetExportMessage)",
  "func recordExportSuccess(",
  "func recordExportFailure(",
  "let userFacingErrorMessage: String?",
  "resultText = L(\"reports.status.previous_failure\")",
  "resultText = localizedSuccessReceipt(for: kind, fileName: fileName)",
  ".onChange(of: languageManager.currentLanguage)",
  "clearTransientExportStatuses()",
]
missing_export_receipt_boundaries = required_export_receipt_boundaries.reject do |marker|
  report_settings.include?(marker) || report_view.include?(marker)
end
unless missing_export_receipt_boundaries.empty?
  abort "Persisted export receipts must keep neutral artifact state and derive fresh safe localized copy; missing boundaries: #{missing_export_receipt_boundaries.join(", ")}"
end

if report_settings.match?(/@Published var last(?:Daily|Weekly|Csv|Timesheet)ExportMessage/) ||
   report_view.match?(/settings\.last(?:Daily|Weekly|Csv|Timesheet)ExportMessage/)
  abort "Localized export receipt messages must not remain persisted or replayed by the report UI."
end

completed_period_export_markers = [
  "static func completedAutoExportDate(",
  "let dayKey = Self.dayKey(for: exportDate)",
  "generateDailyReport(date: exportDate)",
  "let weekKey = Self.weekKey(for: exportDate)",
  "generateWeeklyReport(for: exportDate)",
  "calendar.date(byAdding: .day, value: -1, to: todayStart)",
  "calendar.date(byAdding: .weekOfYear, value: -1, to: currentWeekStart)",
]
missing_completed_period_export_markers = completed_period_export_markers.reject do |marker|
  report_service.include?(marker)
end
unless missing_completed_period_export_markers.empty?
  abort "Automatic reports must target the last completed day/week: #{missing_completed_period_export_markers.join(", ")}"
end
if report_service.include?("generateDailyReport(date: currentDate)") ||
   report_service.include?("generateWeeklyReport(for: currentDate)")
  abort "Automatic reports must never mark the still-open day or week as exported."
end
puts "ok: automatic reports target only completed day and week periods"

swift_sources = Dir.glob("Chronicle/**/*.swift").sort.to_h { |path| [path, File.read(path)] }
empty_control_labels = swift_sources.map do |path, source|
  path if source.match?(/\b(?:Picker|DatePicker)\(\s*""/m)
end.compact
unless empty_control_labels.empty?
  abort "Pickers and date pickers must retain a localized accessibility label: #{empty_control_labels.join(", ")}"
end

unlabeled_sliders = swift_sources.flat_map do |path, source|
  lines = source.lines
  lines.each_with_index.map do |line, index|
    next unless line.match?(/\bSlider\s*\(/)
    next if lines[index, 24].join.include?(".accessibilityLabel")
    "#{path}:#{index + 1}"
  end.compact
end
unless unlabeled_sliders.empty?
  abort "Every slider needs a localized accessibility label near its declaration: #{unlabeled_sliders.join(", ")}"
end

tag_rules = swift_sources.fetch("Chronicle/Views/TagsRulesView.swift")
required_color_accessibility = [
  "tags.color.swatch.accessibility",
  "tags.color.swatch.hint",
  "tags.color.palette.accessibility",
  ".accessibilityAddTraits(isSelected ? .isSelected : [])",
]
missing_color_accessibility = required_color_accessibility.reject { |marker| tag_rules.include?(marker) }
unless missing_color_accessibility.empty?
  abort "Category color controls need named VoiceOver options and selected state: #{missing_color_accessibility.join(", ")}"
end

modifier_near_every_anchor = lambda do |source, anchor, modifier, lookahead|
  lines = source.lines
  occurrences = lines.each_index.select { |index| lines[index].include?(anchor) }
  !occurrences.empty? && occurrences.all? do |index|
    lines[index, lookahead].join.include?(modifier)
  end
end

heading_semantic_requirements = {
  "Chronicle/Components/DateNavigationHeader.swift" => "Text(title)",
  "Chronicle/DesignSystem/PageComponents.swift" => 'Text(title)',
}
missing_heading_semantics = heading_semantic_requirements.map do |path, anchor|
  path unless modifier_near_every_anchor.call(
    swift_sources.fetch(path),
    anchor,
    ".accessibilityAddTraits(.isHeader)",
    7
  )
end.compact
{
  "ExportIntegrationsView" => "integrations.title",
  "NotesLibraryView" => "notes.library.title",
  "WorkBlockTimelineView" => "timeline.work_blocks.title",
  "PendingReviewView" => "pending_review.title",
}.each do |name, key|
  path = "Chronicle/Views/#{name}.swift"
  missing_heading_semantics << path unless swift_sources.fetch(path).include?(%Q{PageHeading(title: "#{key}",})
end
unless missing_heading_semantics.empty?
  abort "Primary visual titles must remain VoiceOver headings: #{missing_heading_semantics.join(", ")}"
end

cancel_shortcut_requirements = {
  "Chronicle/Views/ReviewRevisionSheet.swift" => 'Button("actions.cancel") { dismiss() }',
  "Chronicle/Views/PendingReviewView.swift" => 'Button("actions.cancel", action: onCancel)',
}
missing_cancel_shortcuts = cancel_shortcut_requirements.map do |path, anchor|
  path unless modifier_near_every_anchor.call(
    swift_sources.fetch(path),
    anchor,
    ".keyboardShortcut(.cancelAction)",
    7
  )
end.compact
unless missing_cancel_shortcuts.empty?
  abort "Review-flow cancel buttons must retain the standard Escape shortcut: #{missing_cancel_shortcuts.join(", ")}"
end

named_control_requirements = {
  "Chronicle/DesignSystem/PageComponents.swift" => [
    ".accessibilityIdentifier(fieldID)",
    ".accessibilityIdentifier(clearID)",
    '.accessibilityLabel(L("actions.clear_search"))',
  ],
  "Chronicle/Views/WorkBlockTimelineView.swift" => [
    ".accessibilityLabel(L(\"timeline.work_blocks.loading\"))",
    ".accessibilityLabel(L(\"actions.refresh\"))",
    'fieldID: "timeline.workBlocks.search", clearID: "timeline.workBlocks.clearSearch"',
    ".accessibilityIdentifier(\"timeline.workBlocks.resetFilters\")",
    ".accessibilityIdentifier(\"timeline.workBlocks.focus.banner\")",
    ".accessibilityIdentifier(\"timeline.workBlocks.focus.clear\")",
    "consumePendingTimelineFocus()",
    "appState.clearTimelineFocusRange()",
    "in: ...rangeEnd",
    "in: rangeStart...Date()",
  ],
  "Chronicle/Views/WorkBlockInsightsView.swift" => [
    ".accessibilityIdentifier(\"insights.workBlocks.focus.card\")",
    ".accessibilityIdentifier(\"insights.workBlocks.switching.card\")",
    "appState.focusTimelineRange(title: title, startTime: startTime, endTime: endTime)",
    "AppWindowRouter.shared.openDashboard(destination: .timeline)",
  ],
  "Chronicle/Views/ReviewRevisionSheet.swift" => [
    ".accessibilityLabel(L(isCommitting ? \"review_revision.saving\" : \"review_revision.save\"))",
  ],
  "Chronicle/Views/NotesLibraryView.swift" => [
    ".accessibilityLabel(L(\"notes.library.capture.save\"))",
    'fieldID: "notes.search", clearID: "notes.clearSearch"',
  ],
  "Chronicle/Views/PendingReviewView.swift" => [
    ".accessibilityLabel(L(\"pending_review.complete.action\"))",
    ".accessibilityLabel(L(\"actions.save\"))",
  ],
  "Chronicle/Views/DashboardReportsView.swift" => [
    ".accessibilityIdentifier(\"reports.reviewReminder.enabled\")",
    ".accessibilityIdentifier(\"reports.reviewReminder.systemNotification\")",
    ".accessibilityIdentifier(\"reports.reviewReminder.time\")",
  ],
  "Chronicle/Views/ExportIntegrationsView.swift" => [
    ".accessibilityLabel(L(\"integrations.evidence.delete\"))",
    ".accessibilityLabel(L(\"integrations.snapshots.export\"))",
  ],
}
missing_named_controls = named_control_requirements.flat_map do |path, markers|
  source = swift_sources.fetch(path)
  markers.reject { |marker| source.include?(marker) }.map { |marker| "#{path}: #{marker}" }
end
unless missing_named_controls.empty?
  abort "Busy and icon-only controls must retain stable localized names: #{missing_named_controls.join(", ")}"
end

maturity_regression_test_source = File.read("ChronicleTests/ChronicleTests.swift")
maturity_intent_requirements = {
  "latest-request load gate" => [
    swift_sources.fetch("Chronicle/Utilities/LatestLoadState.swift"),
    "func isCurrent(token: UInt64) -> Bool",
  ],
  "Timeline projection callback ownership" => [
    swift_sources.fetch("Chronicle/Views/WorkBlockTimelineView.swift"),
    "loadState.isCurrent(token: token)",
  ],
  "Insights projection callback ownership" => [
    swift_sources.fetch("Chronicle/Views/WorkBlockInsightsView.swift"),
    "loadState.isCurrent(token: token)",
  ],
  "Notes save draft ownership" => [
    swift_sources.fetch("Chronicle/Views/NotesLibraryView.swift"),
    "struct NotesLibrarySaveState",
  ],
  "review export and evidence-deletion serialization" => [
    swift_sources.fetch("Chronicle/Views/ExportIntegrationsView.swift"),
    "struct ReviewSnapshotOperationState",
  ],
  "Welcome app-picker callback ownership" => [
    swift_sources.fetch("Chronicle/Views/OnboardingView.swift"),
    "struct OnboardingAllowedAppSelectionState",
  ],
  "wipe and portable-archive process gate" => [
    swift_sources.fetch("Chronicle/Views/Preferences/PrivacyPreferencesView.swift"),
    "enum PrivacyArchiveOperationGate",
  ],
  "structural-edit boundary expectation" => [
    swift_sources.fetch("Chronicle/Models/ReviewDomain.swift"),
    "struct WorkBlockBoundaryExpectation",
  ],
  "split boundary transaction check" => [
    swift_sources.fetch("Chronicle/Services/Database/DatabaseService+ReviewDomain.swift"),
    "expectedBoundary: WorkBlockBoundaryExpectation?",
  ],
  "merge boundary transaction check" => [
    swift_sources.fetch("Chronicle/Services/Database/DatabaseService+ReviewDomain.swift"),
    "expectedBoundaries: [WorkBlockBoundaryExpectation]?",
  ],
  "Pending Review submits visible split boundaries" => [
    swift_sources.fetch("Chronicle/Views/PendingReviewView.swift"),
    "expectedBoundary: WorkBlockBoundaryExpectation(",
  ],
  "Pending Review submits visible merge boundaries" => [
    swift_sources.fetch("Chronicle/Views/PendingReviewView.swift"),
    "expectedBoundaries: blocks.map",
  ],
  "projection generation regression coverage" => [
    maturity_regression_test_source,
    "testCurrentTokenGateRejectsSupersededAndCompletedRequests",
  ],
  "Notes draft ownership regression coverage" => [
    maturity_regression_test_source,
    "testCompletionClearsOnlyItsOwnDraftAndCannotUnlockANewerSave",
  ],
  "review export/evidence operation regression coverage" => [
    maturity_regression_test_source,
    "testExportAndEvidenceDeletionAreMutuallyExclusiveAndCompletionOwned",
  ],
  "Welcome picker ownership regression coverage" => [
    maturity_regression_test_source,
    "testOnboardingAllowedAppSelectionBlocksDuplicatePanelsAndStaleChoices",
  ],
  "wipe/archive operation regression coverage" => [
    maturity_regression_test_source,
    "testPrivacyArchiveOperationGateSerializesWipeAndPortableArchiveWork",
  ],
  "stale structural-edit regression coverage" => [
    maturity_regression_test_source,
    "testStructuralEditsRejectStaleOpenEditorBoundariesAtomically",
  ],
}
missing_maturity_intent_guards = maturity_intent_requirements.map do |label, (source, marker)|
  label unless source.include?(marker)
end.compact
unless missing_maturity_intent_guards.empty?
  abort "User-intent ownership and stale-editor guards must remain source-bound: #{missing_maturity_intent_guards.join(", ")}"
end
puts "ok: asynchronous user intent and structural-edit boundaries remain source-bound"

general_preferences = swift_sources.fetch("Chronicle/Views/Preferences/GeneralPreferencesView.swift")
report_presentations = swift_sources.fetch("Chronicle/Views/Reports/ReportPresentationViews.swift")
reminder_workspace = swift_sources.fetch("Chronicle/Views/DashboardReportsView.swift")
notification_service = swift_sources.fetch("Chronicle/Utilities/AppNotifications.swift")
unless general_preferences.include?("ReviewReminderSettingsView()") &&
       report_presentations.include?("mode: .reviewReminder") &&
       reminder_workspace.include?("case .reviewReminder:") &&
       reminder_workspace.include?("refreshReviewReminderNotificationAuthorization()") &&
       reminder_workspace.include?("showReviewReminderNotificationFailure(reason)") &&
       notification_service.include?("self.disableSystemNotifications(reason: .authorizationFailed)") &&
       notification_service.include?("self.disableSystemNotifications(reason: .deliveryFailed)") &&
       notification_service.include?("struct DailyReviewReminderDispatchState") &&
       notification_service.include?("isCurrentEvaluation(evaluationIdentifier)") &&
       notification_service.include?("claimNotification(") &&
       notification_service.include?("canSubmitNotification(notificationClaim)") &&
       notification_service.include?("beginNotificationSubmission(notificationClaim)") &&
       File.read("ChronicleTests/ChronicleTests.swift").include?("testDailyReviewReminderDispatchCoalescesAndInvalidatesNotificationCallbacks")
  abort "Daily review reminders must remain reachable, reject stale inbox callbacks, coalesce notification delivery, and reconcile authorization or delivery failures with the visible setting."
end

launch_manager = swift_sources.fetch("Chronicle/Services/LaunchAtLoginManager.swift")
onboarding = swift_sources.fetch("Chronicle/Views/OnboardingView.swift")
unless launch_manager.include?("func syncAppState(_ appState: AppState) -> LaunchAtLoginStatus") &&
       launch_manager.include?("var isEffectivelyEnabled: Bool") &&
       launch_manager.include?("var isRegisteredOrPending: Bool") &&
       launch_manager.include?("SMAppService.openSystemSettingsLoginItems()") &&
       launch_manager.include?("appState.launchAtLoginEnabled = status.isEffectivelyEnabled") &&
       general_preferences.scan("syncLaunchAtLoginStatus()").length >= 3 &&
       onboarding.scan("refreshReadinessInputs()").length >= 3 &&
       onboarding.include?("syncLaunchAtLoginStatus()") &&
       general_preferences.include?("appState.launchAtLoginEnabled = status.isEffectivelyEnabled") &&
       onboarding.include?("appState.launchAtLoginEnabled = status.isEffectivelyEnabled") &&
       general_preferences.include?("preferences.general.launchAtLogin.cancelPending") &&
       onboarding.include?("onboarding.launchAtLogin.cancelPending") &&
       launch_manager.include?("case uiTest(status: LaunchAtLoginStatus, actions: [UITestAction])") &&
       launch_manager.include?("actions.append(enabled ? .register : .unregister)") &&
       launch_manager.include?("actions.append(.openSystemSettings)") &&
       ui_test_source.include?("CHRONICLE_UI_TEST_LAUNCH_AT_LOGIN_STATUS") &&
       ui_test_source.include?("preferences.general.launchAtLogin.cancelPending") &&
       !general_preferences.include?("catch {\n            appState.launchAtLoginEnabled = false") &&
       !onboarding.include?("catch {\n                    appState.launchAtLoginEnabled = false")
  abort "Launch-at-login UI must resync the real SMAppService state after failures and app activation."
end

integrations_view = swift_sources.fetch("Chronicle/Views/ExportIntegrationsView.swift")
report_service = swift_sources.fetch("Chronicle/Services/Reports/ReportService.swift")
unless integrations_view.scan('.accessibilityLabel(L("integrations.history.open"))').length >= 2 &&
       integrations_view.include?('accessibilityIdentifier: "integrations.folder.status"') &&
       integrations_view.include?('accessibilityIdentifier: "integrations.history.actionStatus"') &&
       report_service.include?("guard opened else { throw ReportError.openFailed }") &&
       !integrations_view.include?("_ = ReportService.shared.openDailyFolder()")
  abort "Folder-open actions must expose a name and report Finder success or failure near the action."
end

popover_source = swift_sources.fetch("Chronicle/ContentView.swift")
required_popover_answers = %w[
  computeSummary
  computeTopTags
  computeTopApps
  dailyExportFailed
  DailyLogExportAction.perform
  openDailyFolder
]
missing_popover_answers = required_popover_answers.reject { |token| popover_source.include?(token) }
unless missing_popover_answers.empty? && !popover_source.include?("lastDailyExportMessage")
  abort "The menu-bar summary must retain current/previous activity, top context, and safe daily-log recovery without replaying persisted export errors: #{missing_popover_answers.join(", ")}"
end

window_commands = swift_sources.fetch("Chronicle/App/AppWindowScenes.swift")
app_scene_source = swift_sources.fetch("Chronicle/ChronicleApp.swift")
unless app_scene_source.scan('Window("Preferences", id: AppWindowSceneID.settings)').length == 1 &&
       !app_scene_source.include?("Settings {") &&
       window_commands.include?('keyboardShortcut(",", modifiers: [.command])')
  abort "Preferences must have one draft-guarded window owner while retaining Command-comma navigation."
end
unless window_commands.include?("AppWindowRouter.shared.openDashboard()") &&
       window_commands.include?('keyboardShortcut("1", modifiers: [.command])')
  abort "Pending Review must retain direct Command-1 navigation."
end
about_presenter = swift_sources.fetch("Chronicle/App/AppAboutPanelPresenter.swift")
unless window_commands.include?('Button(title("menu.check_updates", fallback: "Check for Updates"))') &&
       about_presenter.include?("static func checkForUpdates()") &&
       about_presenter.include?("NSWorkspace.shared.open(url)") &&
       about_presenter.include?("AppWindowRouter.shared.open(.settings(.support))")
  abort "Manual update discovery must remain in the app menu and fall back to Support when the releases page cannot open."
end
workspace_shortcuts = {
  ".timeline" => 'keyboardShortcut("2", modifiers: [.command])',
  ".notes" => 'keyboardShortcut("3", modifiers: [.command])',
  ".insights" => 'keyboardShortcut("4", modifiers: [.command])',
  ".integrations" => 'keyboardShortcut("5", modifiers: [.command])',
}
missing_workspace_shortcuts = workspace_shortcuts.flat_map do |destination, shortcut|
  missing = []
  missing << "destination #{destination}" unless window_commands.include?("openDashboard(destination: #{destination})")
  missing << shortcut unless window_commands.include?(shortcut)
  missing
end
unless missing_workspace_shortcuts.empty?
  abort "The five primary workspaces must retain direct Command-1 through Command-5 navigation: #{missing_workspace_shortcuts.join(", ")}"
end

puts "ok: #{retired_surface_paths.length} obsolete pre-work-block files and #{retired_design_components.length} unused design components stay retired"
puts "ok: retired report-dashboard/closeout and Gantt aggregation branches stay removed"
puts "ok: retired maintainer-facing support/update surfaces stay removed"
puts "ok: General retains a discoverable Privacy link without duplicating window-title controls"
puts "ok: Privacy remains the single owner of window-title capture, modes, permission, and allowed apps"
puts "ok: Support remains the single owner of guided support packages and upgrade guidance"
puts "ok: Pending Review retains atomic multi-block category correction"
puts "ok: retired surface localization namespaces stay removed"
puts "ok: #{surface_paths.length} primary user surfaces keep raw LocalizedError text behind the logging boundary"
puts "ok: shared runtime error state accepts only safe localized messages"
puts "ok: persisted export receipts keep neutral artifact state and derive fresh localized copy"
puts "ok: pickers, date pickers, sliders, and category colors expose named accessibility semantics"
puts "ok: primary titles remain VoiceOver headings and review-flow cancel actions retain Escape"
puts "ok: busy/icon controls retain names and folder-open actions report verified outcomes"
puts "ok: primary workspaces retain Command-1 through Command-5 navigation and recoverable filters"
puts "ok: reminder and Login Item settings remain reachable, synchronized, and truthful about pending approval"
RUBY

section "Shell script syntax"
while IFS= read -r script_path; do
  bash -n "$script_path"
  echo "ok: $script_path"
done < <(find script scripts -type f -name '*.sh' | sort)

section "GitHub workflow YAML"
ruby <<'RUBY'
require "yaml"

commit_pinned_action = /\A[A-Za-z0-9_.-]+\/[A-Za-z0-9_.\/-]+@[0-9a-f]{40}\z/
required_node24_actions = {
  "actions/checkout" => "3d3c42e5aac5ba805825da76410c181273ba90b1", # v7.0.1
  "actions/upload-artifact" => "043fb46d1a93c77aae656e7c1c64a875d1fc6a0a", # v7.0.1
  "actions/download-artifact" => "3e5f45b2cfb9172054b4087a40e8e0b5a5461e7c", # v8.0.1
  "maxim-lobanov/setup-xcode" => "ed7a3b1fda3918c0306d1b724322adc0b8cc0a90" # v1.7.0
}

Dir[".github/workflows/*.{yml,yaml}"].sort.each do |path|
  workflow = YAML.load_file(path)
  workflow.fetch("jobs").each_value do |job|
    Array(job["steps"]).each do |step|
      uses = step["uses"]
      next if uses.nil?

      abort "#{path}: external action is not commit-pinned: #{uses}" unless uses.match?(commit_pinned_action)
      action, commit = uses.split("@", 2)
      expected = required_node24_actions[action]
      next if expected.nil?

      abort "#{path}: #{action} must use the reviewed Node 24 commit #{expected}" unless commit == expected
    end
  end
  puts "ok: #{path}"
end
RUBY

section "Localized strings"
plutil -lint Chronicle/en.lproj/Localizable.strings
plutil -lint Chronicle/zh-Hans.lproj/Localizable.strings

ruby <<'RUBY'
def localized_keys(path)
  File.read(path).scan(/^\s*"((?:\\.|[^"])*)"\s*=/).flatten
end

def duplicate_keys(keys)
  counts = Hash.new(0)
  keys.each { |key| counts[key] += 1 }
  counts.select { |_, count| count > 1 }.keys.sort
end

localizations = {
  "en" => "Chronicle/en.lproj/Localizable.strings",
  "zh-Hans" => "Chronicle/zh-Hans.lproj/Localizable.strings"
}

raw_key_sets = localizations.transform_values { |path| localized_keys(path) }
raw_key_sets.each do |locale, keys|
  duplicates = duplicate_keys(keys)
  next if duplicates.empty?

  puts "Duplicate localization keys found for #{locale}:"
  puts "  #{duplicates.join(", ")}"
  abort "Localized string keys must be unique within each supported language."
end
puts "ok: localized string keys are unique"

key_sets = raw_key_sets.transform_values { |keys| keys.uniq.sort }
reference_locale, reference_keys = key_sets.first
failed = false

key_sets.each do |locale, keys|
  missing = reference_keys - keys
  extra = keys - reference_keys
  next if missing.empty? && extra.empty?

  failed = true
  puts "Localization keys differ for #{locale} compared with #{reference_locale}:"
  puts "  missing: #{missing.join(", ")}" unless missing.empty?
  puts "  extra: #{extra.join(", ")}" unless extra.empty?
end

abort "Localized string keys must match across supported languages." if failed
puts "ok: localized string keys match"

literal_l_keys = Dir["Chronicle/**/*.swift"].sort.flat_map do |path|
  File.read(path).scan(/\bL\("([^"]+)"\)/).flatten
end.uniq.sort.reject { |key| key.include?("\\(") }
missing_literal_l_keys = literal_l_keys - reference_keys
unless missing_literal_l_keys.empty?
  puts "Static L() calls reference missing localization keys:"
  puts "  #{missing_literal_l_keys.join(", ")}"
  abort "Every static L() key must exist in every supported language."
end
puts "ok: #{literal_l_keys.length} static L() keys exist in every supported language"
RUBY

section "Shared Xcode schemes"
ruby <<'RUBY'
require "rexml/document"
require "rexml/xpath"

Dir["Chronicle.xcodeproj/xcshareddata/xcschemes/*.xcscheme"].sort.each do |path|
  document = REXML::Document.new(File.read(path))
  if File.basename(path) == "Chronicle.xcscheme"
    analyze_actions = REXML::XPath.match(document, "/Scheme/AnalyzeAction")
    unless analyze_actions.length == 1 && analyze_actions.fetch(0).attributes["buildConfiguration"] == "Release"
      abort "#{path} must contain exactly one Release AnalyzeAction"
    end
    chronicle_analyze_entries = REXML::XPath.match(
      document,
      "/Scheme/BuildAction/BuildActionEntries/BuildActionEntry"
    ).select do |entry|
      reference = entry.elements["BuildableReference"]
      reference && reference.attributes["BlueprintName"] == "Chronicle" &&
        reference.attributes["BuildableName"] == "Chronicle.app"
    end
    unless chronicle_analyze_entries.length == 1 &&
           chronicle_analyze_entries.fetch(0).attributes["buildForAnalyzing"] == "YES"
      abort "#{path} must analyze exactly the Chronicle app build entry"
    end
  end
  puts "ok: #{path}"
end
RUBY

section "Release validation wiring"
ruby <<'RUBY'
require "yaml"

analyze_path = "script/run_release_analyze.sh"
dry_run_path = "script/run_release_dry_run.sh"
verifier_path = "script/support/verify_release_dry_run_manifest.rb"
release_workflow_path = ".github/workflows/release.yml"
dry_run_workflow_path = ".github/workflows/release-dry-run.yml"

def unique_step(steps, label, &predicate)
  matches = steps.select(&predicate)
  abort "#{label} must exist exactly once" unless matches.length == 1
  matches.fetch(0)
end

def path_lines(step)
  step.fetch("with").fetch("path").lines.map(&:strip).reject(&:empty?)
end

analyze = File.read(analyze_path)
invocations = analyze.lines.select do |line|
  line.strip == '"$XCODEBUILD_BIN" "${XCODEBUILD_ARGS[@]}"'
end
abort "#{analyze_path} must execute its argv array exactly once" unless invocations.length == 1
unless analyze.scan(/^XCODEBUILD_ARGS=\($/).length == 1 &&
       analyze.scan(/^\s*XCODEBUILD_ARGS\+=\($/).length == 2 &&
       analyze.include?("CHRONICLE_RELEASE_ANALYZE_COMMAND") &&
       analyze.include?("chronicle_release_analyze_execution")
  abort "#{analyze_path} must build one canonical command and emit structured log/receipt evidence"
end

release = YAML.load_file(release_workflow_path)
abort "#{release_workflow_path} must default to contents: read" unless release.fetch("permissions") == { "contents" => "read" }
release_steps = release.fetch("jobs").fetch("build-dmg").fetch("steps")
analyze_step = unique_step(release_steps, "formal Release Analyze step") { |step| step["id"] == "release_analyze" }
expected_analyze_run = "RELEASE_ANALYZE_SOURCE_FINGERPRINT=\"$EXPECTED_SOURCE_FINGERPRINT\" \\\n  bash script/run_release_analyze.sh\n"
abort "formal Release Analyze must call the wrapper with the captured source fingerprint" unless analyze_step["run"] == expected_analyze_run
expected_analyze_env = {
  "RELEASE_ANALYZE_DERIVED_DATA_PATH" => "${{ github.workspace }}/build/release-analyze",
  "RELEASE_ANALYZE_LOG_PATH" => "${{ github.workspace }}/build/release-evidence/release-analyze.log",
  "RELEASE_ANALYZE_RECEIPT_PATH" => "${{ github.workspace }}/build/release-evidence/release-analyze.receipt.json"
}
abort "formal Release Analyze evidence paths changed" unless analyze_step["env"] == expected_analyze_env

expected_formal_evidence = %w[
  build/release-evidence/release-analyze.log
  build/release-evidence/release-analyze.receipt.json
]
passed_analyze = unique_step(release_steps, "passed Analyze artifact step") { |step| step["name"] == "Upload passed Release Analyze evidence" }
failed_analyze = unique_step(release_steps, "failed Analyze artifact step") { |step| step["name"] == "Upload failed Release Analyze diagnostics" }
abort "passed Analyze artifact condition changed" unless passed_analyze["if"] == "${{ !cancelled() && steps.release_analyze.outcome == 'success' }}"
abort "failed Analyze artifact condition changed" unless failed_analyze["if"] == "${{ !cancelled() && steps.release_analyze.outcome == 'failure' }}"
abort "passed Analyze artifact must contain exact log and receipt" unless path_lines(passed_analyze) == expected_formal_evidence
abort "failed Analyze artifact must contain exact log and receipt" unless path_lines(failed_analyze) == expected_formal_evidence

release_names = release_steps.map { |step| step["name"] }
stage_index = release_names.index("Stage exact release payload")
final_source_index = release_names.index("Verify source unchanged after release payload staging")
upload_index = release_names.index("Upload private workflow artifact")
unless stage_index && final_source_index && upload_index && stage_index < final_source_index && final_source_index < upload_index
  abort "formal release must re-check source after staging and before upload"
end

dry_run = File.read(dry_run_path)
unless dry_run.scan(/^\s+bash "\$RELEASE_ANALYZE_SCRIPT"$/).length == 1 &&
       dry_run.scan(/^\s+"schema_version" => 3,$/).length == 1 &&
       dry_run.include?('EVIDENCE_PATHS+=("$ANALYZE_LOG_PATH" "$ANALYZE_RECEIPT_PATH")')
  abort "#{dry_run_path} must invoke Analyze once and bind schema-3 log/receipt evidence"
end
if dry_run.include?("DRY_RUN_UNIT_RESULT_PATH") || dry_run.include?('"result_bundle" =>')
  abort "#{dry_run_path} must not put a runner-absolute XCTest result path in the portable manifest"
end

verifier = File.read(verifier_path)
unless verifier.include?("File::RDONLY | File::NOFOLLOW") &&
       verifier.include?("Release Analyze log command record does not match the receipt") &&
       verifier.include?("exact artifact directory changed during verification") &&
       verifier.include?("source.commit mismatch") &&
       verifier.include?("source.dirty mismatch") &&
       verifier.include?("release.app_version mismatch")
  abort "#{verifier_path} is missing FD identity, receipt, or before/after exact-directory verification"
end

dry_workflow = YAML.load_file(dry_run_workflow_path)
abort "#{dry_run_workflow_path} must default to contents: read" unless dry_workflow.fetch("permissions") == { "contents" => "read" }
dry_jobs = dry_workflow.fetch("jobs")
producer = dry_jobs.fetch("unsigned-release-dry-run")
expected_producer_outputs = {
  "artifact_id" => "${{ steps.upload_candidate.outputs.artifact-id }}"
}
unless producer.fetch("outputs") == expected_producer_outputs
  abort "dry-run producer outputs must expose only the exact uploaded artifact ID"
end
producer_steps = producer.fetch("steps")
dry_step = unique_step(producer_steps, "authoritative dry-run step") { |step| step["id"] == "dry_run" }
drill_step = unique_step(producer_steps, "upgrade rehearsal") { |step| step["run"] == "env -u CHRONICLE_UNIT_TEST_MODE bash script/run_previous_release_upgrade_drill.sh" }
unless producer_steps.index(drill_step) < producer_steps.index(dry_step) &&
       dry_step.fetch("env")["REQUIRE_UPGRADE_DRILL"] == "1" &&
       dry_step["run"] == "bash script/run_release_dry_run.sh" &&
       dry_step.fetch("env").slice("DRY_RUN_MODE", "DRY_RUN_SKIP_TESTS") == {
         "DRY_RUN_MODE" => "authoritative", "DRY_RUN_SKIP_TESTS" => "0"
       }
  abort "dry-run workflow must execute the authoritative driver"
end
upload = unique_step(producer_steps, "candidate dry-run upload") { |step| step["id"] == "upload_candidate" }
expected_upload_paths = %w[
  build/dry-run-upload/*.dmg
  build/dry-run-upload/*.dmg.sha256
  build/dry-run-upload/*.dry-run-manifest.json
  build/dry-run-upload/*.unit-test-summary.json
  build/dry-run-upload/*.release-analyze.log
  build/dry-run-upload/*.release-analyze.receipt.json
]
abort "candidate dry-run upload paths changed" unless path_lines(upload) == expected_upload_paths
abort "candidate dry-run upload must require producer success" unless upload["if"] == "${{ steps.dry_run.outcome == 'success' }}"

immutable = dry_jobs.fetch("verify-immutable-dry-run-artifact")
abort "immutable verification must depend on the producer" unless immutable["needs"] == "unsigned-release-dry-run"
immutable_steps = immutable.fetch("steps")
download = unique_step(immutable_steps, "immutable dry-run download") { |step| step["name"] == "Download immutable dry-run artifact by ID" }
expected_download_inputs = {
  "artifact-ids" => "${{ needs.unsigned-release-dry-run.outputs.artifact_id }}",
  "path" => "build/immutable-dry-run-evidence"
}
unless download.fetch("with") == expected_download_inputs
  abort "immutable dry-run verification must download the exact uploaded artifact ID"
end
remote_verify = unique_step(immutable_steps, "downloaded dry-run verification") { |step| step["name"] == "Re-verify downloaded exact payload" }
remote_run = remote_verify.fetch("run")
unless remote_run.scan("verify_release_dry_run_manifest.rb").length == 1 && remote_run.scan("--exact-files").length == 1
  abort "downloaded immutable dry-run payload must receive one exact manifest verification"
end
expected_remote_invocation = <<~'SHELL'
  ruby script/support/verify_release_dry_run_manifest.rb \
    "${manifests[0]}" \
    build/immutable-dry-run-evidence \
    "$fingerprint" \
    "$GITHUB_SHA" \
    "$expected_tag" \
    "$app_version" \
    "$app_build" \
    false \
    --exact-files
SHELL
unless remote_run.include?(expected_remote_invocation)
  abort "downloaded immutable dry-run verification must bind exact checkout and release metadata"
end

puts "ok: formal release and authoritative dry-run share universal Release Analyze"
puts "ok: dry-run schema-3 payload binds receipt/log evidence and is re-verified after immutable download"
RUBY

section "UI smoke test manifest"
ruby <<'RUBY'
require File.expand_path("script/support/ui_smoke_manifest", Dir.pwd)

script_path = "script/run_ui_smoke.sh"
test_path = "ChronicleUITests/ChronicleUITests.swift"

script = File.read(script_path)
release_plan = ChronicleUISmokeManifest.release_plan(script)
public_en = release_plan.fetch(:public_en)
public_zh = release_plan.fetch(:public_zh_hans)
surfaces = release_plan.fetch(:surfaces)
manifest_test_occurrences = public_en + public_zh + surfaces
manifest_tests = manifest_test_occurrences.uniq.sort
abort "No UI smoke tests found in #{script_path}" if manifest_tests.empty?
unless manifest_test_occurrences.length == manifest_tests.length
  abort "UI smoke manifest must not contain duplicate test references."
end

test_source = File.read(test_path)
defined_tests = test_source.scan(/func\s+(test[A-Za-z0-9_]+)\s*\(/).flatten.uniq.sort
missing = manifest_tests - defined_tests

unless missing.empty?
  puts "UI smoke manifest names tests that are not defined in #{test_path}:"
  puts "  #{missing.join(", ")}"
  abort "UI smoke test manifest must only reference existing tests."
end

reviewed_non_release_tests = %w[
  testDashboardDebugFlowSmoke
  testDebugPreferencesDiagnosticsSurfaceSmoke
].sort
unmanifested_tests = defined_tests - manifest_tests
unless unmanifested_tests == reviewed_non_release_tests
  unexpected = unmanifested_tests - reviewed_non_release_tests
  missing_reviewed_exclusions = reviewed_non_release_tests - unmanifested_tests
  details = []
  details << "unreviewed tests outside the release manifest: #{unexpected.join(", ")}" unless unexpected.empty?
  unless missing_reviewed_exclusions.empty?
    details << "reviewed Debug-only exclusions no longer defined outside the manifest: #{missing_reviewed_exclusions.join(", ")}"
  end
  abort "UI smoke manifest coverage changed; review every defined UI test (#{details.join("; ")})."
end

unless public_en.length == 1 && public_en.uniq.length == 1 &&
       public_zh.length == 1 && public_zh.uniq.length == 1 &&
       surfaces.length == 24 && surfaces.uniq.length == 24 &&
       manifest_tests.length == 26
  abort "UI release plan must remain 1 English public + 1 Chinese public + 24 unique shared surfaces = 26 unique references."
end

project = File.read("Chronicle.xcodeproj/project.pbxproj")
versions = project.scan(/MARKETING_VERSION = ([^;]+);/).flatten.map(&:strip).uniq
abort "Expected one MARKETING_VERSION while checking UI release notes" unless versions.length == 1
release_tag = ENV.fetch("RELEASE_TAG", "").strip
documented_tag = release_tag.empty? ? "v#{versions.fetch(0)}" : release_tag
release_notes = File.read("docs/releases/#{documented_tag}.md")
required_inventory_claims = [
  "The UI manifest contains 26 unique test references.",
  "Each full-language plan contains 25 tests, for 50 intended executions",
  "24 shared bilingual surface tests",
  "`25 + 25` UI smoke suite"
]
missing_inventory_claims = required_inventory_claims.reject { |claim| release_notes.include?(claim) }
unless missing_inventory_claims.empty?
  abort "Release-note UI inventory is stale: missing #{missing_inventory_claims.inspect}"
end

puts "ok: #{manifest_tests.length} UI smoke test references are defined"
puts "ok: only #{reviewed_non_release_tests.length} reviewed Debug-only UI tests remain outside the release manifest"
puts "ok: release notes bind the 26-reference, 25+25 bilingual UI plan"
RUBY

section "REC-001 pre-Defaults startup recovery"
ruby <<'RUBY'
require File.expand_path("script/support/ui_smoke_manifest", Dir.pwd)

begin
  ChronicleUISmokeManifest.verify_predefaults_startup_recovery!(root: Dir.pwd)
rescue ChronicleUISmokeManifest::PreDefaultsRecoveryGateError => error
  abort error.message
end

puts "ok: sanitized pre-Defaults failure and diagnostics boundaries are closed"
puts "ok: workspace-bound real-failure fixtures drive all four bilingual recovery actions"
puts "ok: the active 24+24 UI plan exports safe JSON, rejects an invalid archive, retries, and quits"
RUBY

section "UI smoke surface coverage"
ruby <<'RUBY'
require File.expand_path("script/support/ui_smoke_manifest", Dir.pwd)

test_path = "ChronicleUITests/ChronicleUITests.swift"
test_source = File.read(test_path)
smoke_script = File.read("script/run_ui_smoke.sh")

required_present_identifiers = {
  "time overview navigation" => "dashboard.section.time",
  "time evidence and correction" => "time.correction.save",
  "time report preview" => "time.report.body",
  "menu bar time link" => "popover.time",
  "pending review navigation" => "dashboard.section.pendingReview",
  "timeline navigation" => "dashboard.section.timeline",
  "notes navigation" => "dashboard.section.notes",
  "insights navigation" => "dashboard.section.insights",
  "integrations navigation" => "dashboard.section.integrations",
  "pending review page" => "pendingReview.page",
  "pending-review batch controls" => "pendingReview.batchControls",
  "pending-review batch category" => "pendingReview.batchTag",
  "pending-review batch action" => "pendingReview.batchApply",
  "work-block timeline page" => "timeline.workBlocks.page",
  "notes page" => "notes.page",
  "work-block insights page" => "insights.workBlocks.page",
  "long uninterrupted blocks evidence" => "insights.workBlocks.focus.card",
  "context-transition evidence" => "insights.workBlocks.switching.card",
  "weekly work structure" => "insights.workBlocks.weeklyStructure.card",
  "integrations page" => "integrations.page",
  "integrations mode" => "integrations.mode",
  "integrations folder picker" => "integrations.chooseFolder",
  "integrations plaintext confirmation" => "integrations.plaintext.confirm",
  "integrations export-history search" => "integrations.history.search",
  "popover controller" => "popover.controller",
  "popover tracking state" => "popover.tracking",
  "popover current app" => "popover.currentApp",
  "popover idle-suppression explanation" => "popover.idleSuppression",
  "popover idle-suppression settings action" => "popover.idleSuppression.review",
  "idle live decision" => "preferences.advancedTracking.idleLiveStatus",
  "popover today summary" => "popover.todaySummary",
  "popover timeline jump" => "popover.todaySummary.openTimeline",
  "popover daily log status" => "popover.dailyLog",
  "popover daily log action" => "popover.dailyLog.action",
  "popover pending review" => "popover.pendingReview",
  "popover pending review count" => "popover.pendingReview.count",
  "popover pending review action" => "popover.openPendingReview",
  "popover quick note action" => "popover.quickNote",
  "popover manual work action" => "popover.manualWork",
  "popover tracking action" => "popover.toggleTracking",
  "popover settings action" => "popover.openSettings",
  "support app and updates" => "support.identity.header",
  "support update action" => "support.identity.checkUpdates",
  "support upgrade guide" => "support.identity.openUpgradeGuide",
  "support app summary" => "support.identity.copySummary",
  "support local data action" => "support.identity.openDataFolder",
  "general readiness" => "preferences.readiness",
  "general startup settings" => "preferences.general.startupHeader",
  "general capture settings" => "preferences.general.captureHeader",
  "general privacy status link" => "preferences.general.privacySummary",
  "general open-privacy action" => "preferences.general.openPrivacy",
  "general quick-capture shortcut" => "preferences.quickCaptureShortcut.header",
  "general quick-capture shortcut toggle" => "preferences.quickCaptureShortcut.enabled.toggle",
  "general quick-capture shortcut recorder" => "preferences.quickCaptureShortcut.recorder",
  "general quick-capture shortcut reset" => "preferences.quickCaptureShortcut.restoreDefault",
  "general language settings" => "preferences.general.languageHeader",
  "general advanced settings" => "preferences.advancedTracking",
  "privacy support destination" => "privacy.sharing.supportDestination",
  "privacy open-support action" => "privacy.openSupport",
  "support docs hub" => "support.docs.header",
  "support package owner" => "support.feedback.header",
  "support package action" => "support.feedback.createBundle",
  "archive recovery explanation" => "archive.recoveryNotice",
  "archive recovery health action" => "archive.recoveryNotice.openHealth",
  "archive recovery timeline action" => "archive.recoveryNotice.reviewHistory",
  "archive recovery acknowledgement" => "archive.recoveryNotice.dismiss",
  "dashboard navigation" => "dashboard.destinations",
  "dashboard settings shortcut" => "dashboard.openPreferences",
  "dashboard quick note shortcut" => "dashboard.toolbar.quickCapture",
  "dashboard manual work shortcut" => "dashboard.toolbar.manualWork",
  "dashboard portable-archive recovery" => "dashboard.restorePortableArchive",
  "popover portable-archive recovery" => "popover.restorePortableArchive",
  "onboarding value page" => "onboarding.page.value",
  "onboarding value truth" => "onboarding.value.truth",
  "onboarding value flow" => "onboarding.value.flow",
  "onboarding privacy page" => "onboarding.page.privacy",
  "onboarding app-level privacy" => "onboarding.privacy.appLevel",
  "onboarding allowlist privacy" => "onboarding.privacy.allowlist",
  "onboarding title-storage mode" => "onboarding.privacy.storageMode",
  "onboarding safety privacy" => "onboarding.privacy.safety",
  "onboarding ready page" => "onboarding.page.ready",
  "onboarding menu bar readiness" => "onboarding.ready.menuBar",
  "onboarding time overview readiness" => "onboarding.ready.time",
  "onboarding capture readiness" => "onboarding.ready.capture",
  "onboarding reminder readiness" => "onboarding.ready.reminders",
  "onboarding deferred exports" => "onboarding.ready.exportsLater",
  "onboarding value step" => "onboarding.step.value",
  "onboarding privacy step" => "onboarding.step.privacy",
  "onboarding ready step" => "onboarding.step.ready",
  "onboarding value next action" => "onboarding.next.value",
  "onboarding privacy next action" => "onboarding.next.privacy",
  "onboarding portable-archive recovery" => "onboarding.ready.openRecovery",
  "onboarding finish action" => "onboarding.finish",
  "privacy window-title editor" => "privacy.windowTitles.editor",
  "privacy window-title search" => "privacy.windowTitles.search",
  "privacy allow-app action" => "privacy.windowTitles.add",
  "privacy portable-archive create" => "privacy.portableArchive.create",
  "privacy portable-archive restore" => "privacy.portableArchive.restore"
}

required_absent_identifiers = {
  "redundant review link" => "dashboard.sidebar.pendingReview",
  "redundant note link" => "dashboard.sidebar.quickNote",
  "redundant manual work link" => "dashboard.sidebar.manualWork",
  "retired popover command center" => "popover.commandCenter",
  "retired support release-safety card" => "support.releaseSafety",
  "retired support update-channel card" => "support.updateChannel",
  "retired overview navigation" => "dashboard.section.overview",
  "retired markers navigation" => "dashboard.section.markers",
  "retired stats navigation" => "dashboard.section.stats",
  "retired reports navigation" => "dashboard.section.reports",
  "retired preferences export section" => "preferences.section.export",
  "retired onboarding export step" => "onboarding.step.exports",
  "retired privacy safety proxy" => "privacy.capture.safety",
  "retired General title controls" => "preferences.general.windowTitleHeader",
  "retired Privacy package action" => "privacy.createFeedbackBundle"
}

missing = required_present_identifiers.reject do |_, identifier|
  test_source.include?(%("#{identifier}"))
end

unless missing.empty?
  puts "UI smoke tests must assert the key release surfaces:"
  missing.each do |label, identifier|
    puts "  #{label}: #{identifier}"
  end
  abort "Key release surfaces need UI smoke coverage before release."
end

missing_absence_checks = required_absent_identifiers.reject do |_, identifier|
  test_source.match?(/XCTAssertFalse\([^\n]*"#{Regexp.escape(identifier)}"[^\n]*\.exists/)
end

unless missing_absence_checks.empty?
  puts "UI smoke tests must assert removed toy surfaces stay removed:"
  missing_absence_checks.each do |label, identifier|
    puts "  #{label}: #{identifier}"
  end
  abort "Retired navigation surfaces need UI smoke absence checks before release."
end

missing_bilingual_commands = ChronicleUISmokeManifest::REQUIRED_BILINGUAL_COMMANDS.reject do |command|
  ChronicleUISmokeManifest.active_line_count(smoke_script, command) == 1
end
unless missing_bilingual_commands.empty?
  abort "UI smoke must execute the release surfaces in both languages; missing #{missing_bilingual_commands.inspect}"
end
missing_language_wiring = ChronicleUISmokeManifest::REQUIRED_LANGUAGE_WIRING.reject do |line|
  ChronicleUISmokeManifest.active_line_count(smoke_script, line) == 1
end
unless missing_language_wiring.empty?
  abort "UI smoke must actively pass its selected language to XCTest: #{missing_language_wiring.inspect}"
end

surface_test_names = ChronicleUISmokeManifest
  .release_plan(smoke_script)
  .fetch(:surfaces)
  .uniq
abort "No release surface tests found in SURFACE_TESTS." if surface_test_names.empty?

test_starts = test_source.enum_for(:scan, /^    func (test[A-Za-z0-9_]+)\(\) throws \{/).map do
  match = Regexp.last_match
  [match[1], match.begin(0)]
end
test_bodies = test_starts.each_with_index.to_h do |(name, offset), index|
  next_offset = test_starts[index + 1]&.fetch(1) || test_source.length
  [name, test_source[offset...next_offset]]
end
unparameterized_surfaces = surface_test_names.reject do |name|
  body = test_bodies[name].to_s
  body.include?("makeWorkspace(language: surfaceLanguage)") && body.include?("language: surfaceLanguage")
end
unless unparameterized_surfaces.empty?
  abort "Release surface tests must launch through the bilingual surfaceLanguage path: #{unparameterized_surfaces.join(", ")}"
end
unless test_source.include?('ProcessInfo.processInfo.environment["CHRONICLE_UI_SMOKE_LANGUAGE"]')
  abort "UI surface tests do not consume CHRONICLE_UI_SMOKE_LANGUAGE."
end
unless test_source.include?('Locale.preferredLanguages.first?.hasPrefix("zh-Hans")')
  abort "UI surface tests need an XCTest-language fallback for isolated runners."
end
unless test_source.include?('dashboardApp.textFields["timeline.workBlocks.search"]')
  abort "The bilingual public path must assert the current work-block Timeline surface."
end

puts "ok: #{required_present_identifiers.length} key release surfaces are covered by UI smoke assertions"
puts "ok: #{required_absent_identifiers.length} retired navigation surfaces have absence checks"
puts "ok: #{surface_test_names.length} release surface tests are configured for both English and Simplified Chinese"
RUBY

section "Release note freshness"
ruby <<'RUBY'
require "open3"

draft_notes = Dir["docs/releases/v*-rc*.md"].sort.select do |path|
  File.read(path).match?(/^Status:\s*Draft\b/)
end

if draft_notes.empty?
  puts "ok: no draft RC release notes found"
  exit
end

draft_notes.each do |release_note|
  text = File.read(release_note)
  tag = text[/^Artifact tag\/version:\s*`([^`]+)`/, 1]
  abort "#{release_note} must declare an artifact tag/version." if tag.nil? || tag.empty?

  distance_match = text.match(/Local development has moved\s+(\d+)\s+commits past `([^`]+)`/)
  abort "#{release_note} must include the current commit distance from its previous public tag." unless distance_match

  documented_count = distance_match[1].to_i
  base_tag = distance_match[2]
  unless base_tag.match?(/\Av\d+\.\d+\.\d+(?:-[0-9A-Za-z][0-9A-Za-z.-]*)?\z/)
    abort "#{release_note} previous public tag is not a safe semantic-version tag: #{base_tag.inspect}"
  end

  if system("git", "rev-parse", "--is-shallow-repository", out: File::NULL, err: File::NULL)
    shallow = `git rev-parse --is-shallow-repository`.strip == "true"
    if shallow
      system("git", "fetch", "--force", "--quiet", "--tags", "--unshallow", "origin", out: File::NULL, err: File::NULL)
    end
  end

  unless system("git", "rev-parse", "--verify", "#{base_tag}^{commit}", out: File::NULL, err: File::NULL)
    system("git", "fetch", "--force", "--quiet", "origin", "tag", base_tag, out: File::NULL, err: File::NULL)
  end

  unless system("git", "rev-parse", "--verify", "#{base_tag}^{commit}", out: File::NULL, err: File::NULL)
    abort "Cannot verify #{release_note} freshness because #{base_tag} does not exist."
  end

  count_output, count_error, count_status = Open3.capture3(
    "git", "rev-list", "#{base_tag}..HEAD", "--count"
  )
  unless count_status.success? && count_output.strip.match?(/\A\d+\z/)
    abort "Could not count #{release_note} distance from #{base_tag}: #{count_error.strip}"
  end
  actual_count = Integer(count_output.strip, 10)
  lag = actual_count - documented_count

  if documented_count > actual_count
    abort "#{release_note} documents #{documented_count} commits past #{base_tag}, but the current branch has #{actual_count}."
  end

  if lag > 1
    abort "#{release_note} is stale: it documents #{documented_count} commits past #{base_tag}, current branch has #{actual_count}."
  end

  puts "ok: #{release_note} commit distance is current for #{tag}"
end
RUBY

section "Whitespace"
git --no-pager diff --no-ext-diff --check

echo
echo "Release preflight checks passed."
