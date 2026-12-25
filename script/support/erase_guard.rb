# frozen_string_literal: true

# Source-level release gate for ERASE-001. Runtime tests prove the coordinator's
# behavior; this verifier keeps every archive-derived output wired into that one
# barrier and ignores declarations hidden inside Swift comments.
module ChronicleEraseGuard
  class GateError < StandardError; end

  REQUIRED_PATHS = %w[
    Chronicle/Services/Database/PortableArchiveService.swift
    Chronicle/Services/Database/DatabaseService.swift
    Chronicle/App/AppDelegate.swift
    Chronicle/Services/Reports/ReportService.swift
    Chronicle/Services/Reports/ReviewMarkdownExportService.swift
    Chronicle/Services/DiagnosticsPackageService.swift
    Chronicle/Views/Preferences/PrivacyPreferencesView.swift
    Chronicle/en.lproj/Localizable.strings
    Chronicle/zh-Hans.lproj/Localizable.strings
    script/support/clt_runtime_smoke_cases.txt
    script/support/clt_runtime_smoke_main.swift
  ].freeze

  module_function

  def verify!(root:, source_overrides: {})
    root = File.expand_path(root)
    sources = REQUIRED_PATHS.to_h do |relative|
      source = source_overrides.fetch(relative) do
        path = File.join(root, relative)
        begin
          stat = File.lstat(path)
        rescue Errno::ENOENT
          raise GateError, "ERASE-001 required source is missing: #{relative}"
        end
        unless stat.file? && !stat.symlink?
          raise GateError, "ERASE-001 required source is unsafe: #{relative}"
        end
        File.binread(path)
      end
      [relative, source]
    end

    portable = swift_code_without_comments(
      sources.fetch("Chronicle/Services/Database/PortableArchiveService.swift")
    )
    database = swift_code_without_comments(
      sources.fetch("Chronicle/Services/Database/DatabaseService.swift")
    )
    app_delegate = swift_code_without_comments(
      sources.fetch("Chronicle/App/AppDelegate.swift")
    )
    reports = swift_code_without_comments(
      sources.fetch("Chronicle/Services/Reports/ReportService.swift")
    )
    reviewed = swift_code_without_comments(
      sources.fetch("Chronicle/Services/Reports/ReviewMarkdownExportService.swift")
    )
    diagnostics = swift_code_without_comments(
      sources.fetch("Chronicle/Services/DiagnosticsPackageService.swift")
    )
    privacy = swift_code_without_comments(
      sources.fetch("Chronicle/Views/Preferences/PrivacyPreferencesView.swift")
    )
    harness = swift_code_without_comments(
      sources.fetch("script/support/clt_runtime_smoke_main.swift")
    )

    %w[
      reportExport
      reviewMarkdownExport
      diagnosticsExport
      telemetryExport
      feedbackBundleCreation
      archiveWipe
    ].each do |operation|
      require_fragment!(portable, "case #{operation}", "critical operation #{operation}")
    end

    wipe_barrier = extract_swift_function(portable, "requestArchiveWipeWhenIdle")
    %w[
      archiveWipeAdmissionClosed
      archiveWipeRequestPending
      promotePendingArchiveWipeLocked()
      dispatchArchiveWipe
    ].each do |fragment|
      require_fragment!(wipe_barrier, fragment, "atomic wipe barrier")
    end
    require_fragment!(
      portable,
      "makeLeaseLocked(for: .archiveWipe)",
      "same-lock output-to-wipe handoff"
    )
    require_fragment!(
      portable,
      "return unconditionalTerminationRequired\n            && operations.isEmpty\n            && !archiveWipeRequestPending",
      "terminal Quit deferral while wipe owns the barrier"
    )

    terminate = extract_swift_function(app_delegate, "applicationShouldTerminate")
    protected_termination = extract_swift_function(app_delegate, "requestProtectedTermination")
    terminal_quit_gate_count = app_delegate.scan(
      ".permitsImmediateUnconditionalTermination"
    ).length
    unless terminal_quit_gate_count == 4
      raise GateError,
            "ERASE-001 AppDelegate must gate all four terminal Quit branches on drained leases"
    end
    unless terminate.scan("return .terminateLater").length == 2
      raise GateError,
            "ERASE-001 AppDelegate must not create a second deferred reply after approving terminal Quit"
    end
    [terminate, protected_termination].each do |body|
      require_fragment!(
        body,
        ".permitsImmediateUnconditionalTermination",
        "AppDelegate terminal Quit drain"
      )
      if body.include?(".requiresUnconditionalTermination")
        raise GateError, "ERASE-001 AppDelegate bypasses active wipe leases for terminal Quit"
      end
    end

    wipe_database = extract_swift_function(database, "wipeDatabase")
    require_fragment!(
      wipe_database,
      ".requestArchiveWipeWhenIdle",
      "DatabaseService wipe drain"
    )
    require_fragment!(wipe_database, "criticalOperation.finish()", "wipe lease lifetime")
    require_order!(
      wipe_database,
      "requiresUnconditionalTermination: terminateOnSuccess",
      "completion(.success(()))",
      "successful wipe lease release before completion"
    )
    require_order!(
      wipe_database,
      "criticalOperation.finish()",
      "completion(.failure(error))",
      "failed wipe lease release before retryable completion"
    )
    if wipe_database.match?(/\.begin\s*\(\s*\.archiveWipe/m)
      raise GateError, "ERASE-001 DatabaseService bypasses the output drain with direct wipe admission"
    end

    %w[generateDailyReport generateWeeklyReport exportCSV exportTimesheet].each do |name|
      body = extract_swift_function(reports, name)
      require_fragment!(body, "beginExportOperation", "#{name} output admission")
      require_fragment!(body, "ticket", "#{name} output ticket")
    end
    report_admission = extract_swift_function(reports, "beginExportOperation")
    require_fragment!(report_admission, ".reportExport", "report output lease")
    report_finish = extract_swift_function(reports, "finishExportOperation")
    require_order!(
      report_finish,
      "completion(result)",
      "ticket.lease.finish()",
      "report completion before lease release"
    )
    require_fragment!(reports, "exportTicket: ReportExportTicket", "report commit ticket")
    require_fragment!(reports, "withExtendedLifetime(exportTicket)", "report commit lease lifetime")

    review_export = extract_swift_function(reviewed, "exportSnapshot")
    require_order!(
      review_export,
      ".reviewMarkdownExport",
      "database.fetchReviewSnapshot",
      "reviewed Markdown admission before archive read"
    )
    review_finish = extract_swift_function(reviewed, "finishAttempt")
    require_fragment!(review_finish, "exportRecordWriter", "review export history boundary")
    require_fragment!(
      review_finish,
      "defer { criticalOperation.finish() }",
      "review history completion lease"
    )

    feedback_create = extract_swift_function(diagnostics, "createBundle")
    require_order!(
      feedback_create,
      ".feedbackBundleCreation",
      "diagnosticsService.buildDiagnosticsJSON",
      "feedback admission before archive read"
    )
    feedback_cancel = extract_swift_function(diagnostics, "cancelBundleCreation")
    require_fragment!(feedback_cancel, "queue.async", "feedback cancellation drain")
    feedback_delivery = extract_swift_function(diagnostics, "deliver")
    require_order!(
      feedback_delivery,
      "defer { criticalOperation.finish() }",
      "completion(result)",
      "feedback completion lease"
    )

    diagnostics_export = extract_swift_function(privacy, "exportDiagnostics")
    require_order!(
      diagnostics_export,
      ".diagnosticsExport",
      "DiagnosticsPackageService.shared.buildDiagnosticsJSON",
      "diagnostics admission before archive read"
    )
    require_fragment!(diagnostics_export, "outputLease.finish()", "diagnostics lease release")

    telemetry_export = extract_swift_function(privacy, "exportTelemetry")
    require_order!(
      telemetry_export,
      ".telemetryExport",
      "TelemetryService.shared.exportJSON",
      "telemetry admission before local-state read"
    )
    require_fragment!(telemetry_export, "outputLease.finish()", "telemetry lease release")

    begin_wipe = extract_swift_function(privacy, "beginDatabaseWipe")
    require_fragment!(
      begin_wipe,
      "privacy.wipe_draining_outputs",
      "truthful output-drain progress"
    )
    require_fragment!(begin_wipe, "DatabaseService.shared.wipeDatabase", "barrier-backed wipe call")

    %w[
      privacy.wipe_draining_outputs
      privacy.export_blocked_by_archive_transition
    ].each do |key|
      %w[
        Chronicle/en.lproj/Localizable.strings
        Chronicle/zh-Hans.lproj/Localizable.strings
      ].each do |path|
        require_fragment!(sources.fetch(path), %Q{"#{key}"}, "localized #{key}")
      end
    end

    expected_cases = %w[
      erase_barrier.outputs_drain_before_wipe
      erase_barrier.atomic_wipe_handoff
    ]
    manifest_cases = sources.fetch("script/support/clt_runtime_smoke_cases.txt")
      .lines.map(&:strip).reject(&:empty?)
    expected_cases.each do |name|
      unless manifest_cases.count(name) == 1
        raise GateError, "ERASE-001 runtime manifest must contain #{name} exactly once"
      end
      require_fragment!(harness, "(\"#{name}\",", "active runtime registration #{name}")
    end
    extract_swift_function(harness, "archiveOutputsDrainBeforeWipe")
    wipe_handoff = extract_swift_function(harness, "archiveWipeHandoffIsAtomic")
    require_fragment!(
      wipe_handoff,
      "!coordinator.requestArchiveWipeWhenIdle",
      "duplicate and concurrent wipe runtime rejection"
    )
    require_fragment!(
      wipe_handoff,
      "feedback.finish(requiresUnconditionalTermination: true)",
      "terminal result during wipe handoff"
    )
    require_fragment!(
      wipe_handoff,
      "!coordinator.permitsImmediateUnconditionalTermination",
      "runtime terminal Quit deferral"
    )

    true
  end

  def require_fragment!(source, fragment, label)
    return if source.include?(fragment)

    raise GateError, "ERASE-001 #{label} is missing or commented out: #{fragment}"
  end

  def require_order!(source, first, second, label)
    first_index = source.index(first)
    second_index = source.index(second)
    return if first_index && second_index && first_index < second_index

    raise GateError, "ERASE-001 #{label} is missing or out of order"
  end

  def extract_swift_function(source, name)
    match = source.match(/\bfunc\s+#{Regexp.escape(name)}\s*\(/)
    raise GateError, "ERASE-001 Swift function is missing: #{name}" unless match

    opening = source.index("{", match.begin(0))
    raise GateError, "ERASE-001 Swift function body is missing: #{name}" unless opening

    depth = 0
    source.each_char.with_index do |character, index|
      next if index < opening

      depth += 1 if character == "{"
      next unless character == "}"

      depth -= 1
      return source.byteslice(match.begin(0), index - match.begin(0) + 1) if depth.zero?
    end
    raise GateError, "ERASE-001 Swift function body is unbalanced: #{name}"
  end

  def swift_code_without_comments(source)
    code = source.dup
    loop do
      stripped = code.gsub(%r{/\*(?:(?!/\*|\*/).)*\*/}m) do |comment|
        comment.gsub(/[^\r\n]/, " ")
      end
      break if stripped == code

      code = stripped
    end
    if code.match?(%r{/\*|\*/})
      raise GateError, "ERASE-001 Swift comment structure is unterminated or unsupported"
    end
    code.lines.map do |line|
      line.sub(%r{//.*$}) { |comment| " " * comment.length }
    end.join
  end
end

if $PROGRAM_NAME == __FILE__
  root = ARGV.fetch(0, File.expand_path("../..", __dir__))
  begin
    ChronicleEraseGuard.verify!(root: root)
    puts "ok: ERASE-001 atomically drains every archive-derived output before wipe"
  rescue ChronicleEraseGuard::GateError => error
    warn error.message
    exit 1
  end
end
