# frozen_string_literal: true

# Parses only active, quoted test references inside the three Bash arrays that define Chronicle's
# release UI plan. Comments and arbitrary source text are deliberately not evidence that a test
# will be passed to xcodebuild.
module ChronicleUISmokeManifest
  ARRAY_NAMES = %w[PUBLIC_TESTS_EN PUBLIC_TESTS_ZH_HANS SURFACE_TESTS].freeze
  REQUIRED_BILINGUAL_COMMANDS = [
    'run_case en full "${PUBLIC_TESTS_EN[@]}" "${SURFACE_TESTS[@]}"',
    'run_case zh-Hans full "${PUBLIC_TESTS_ZH_HANS[@]}" "${SURFACE_TESTS[@]}"',
    'run_case en surface "${SURFACE_TESTS[@]}"',
    'run_case zh-Hans surface "${SURFACE_TESTS[@]}"'
  ].freeze
  REQUIRED_LANGUAGE_WIRING = [
    "-testLanguage \"$language\"",
    "env CHRONICLE_UI_SMOKE_LANGUAGE=\"$language\" \\"
  ].freeze
  TEST_REFERENCE = %r{\A[ \t]*"ChronicleUITests/ChronicleUITests/(test[A-Za-z0-9_]+)"[ \t]*\z}
  PREDEFAULTS_RECOVERY_TEST = "testArchiveStartupFailureRecoverySurfaceSmoke"
  PREDEFAULTS_RECOVERY_SOURCE_PATHS = {
    app_runtime: "Chronicle/App/AppRuntime.swift",
    app_delegate: "Chronicle/App/AppDelegate.swift",
    startup_coordinator: "Chronicle/ChronicleApp.swift",
    database_schema: "Chronicle/Services/Database/DatabaseService+Schema.swift",
    critical_operations: "Chronicle/Services/Database/PortableArchiveService.swift",
    diagnostics: "Chronicle/App/ArchiveStartupDiagnostics.swift",
    controller: "Chronicle/App/ArchiveStartupRecoveryController.swift",
    ui_tests: "ChronicleUITests/ChronicleUITests.swift",
    smoke_script: "script/run_ui_smoke.sh"
  }.freeze

  class PreDefaultsRecoveryGateError < StandardError; end

  module_function

  def tests_in_array(script, name)
    raise ArgumentError, "unknown UI smoke array #{name}" unless ARRAY_NAMES.include?(name)

    lines = script.lines.map { |line| line.delete_suffix("\n").delete_suffix("\r") }
    opening = /\A[ \t]*#{Regexp.escape(name)}=\([ \t]*\z/
    opening_indexes = lines.each_index.select { |index| lines.fetch(index).match?(opening) }
    raise "expected exactly one active #{name} array" unless opening_indexes.length == 1

    start_index = opening_indexes.fetch(0)
    finish_index = ((start_index + 1)...lines.length).find do |index|
      lines.fetch(index).match?(/\A[ \t]*\)[ \t]*\z/)
    end
    raise "unterminated active #{name} array" unless finish_index

    lines[(start_index + 1)...finish_index].each_with_object([]) do |line, tests|
      stripped = line.strip
      next if stripped.empty? || stripped.start_with?("#")

      match = line.match(TEST_REFERENCE)
      raise "invalid active entry in #{name}: #{line.inspect}" unless match

      tests << match[1]
    end
  end

  def release_plan(script)
    {
      public_en: tests_in_array(script, "PUBLIC_TESTS_EN"),
      public_zh_hans: tests_in_array(script, "PUBLIC_TESTS_ZH_HANS"),
      surfaces: tests_in_array(script, "SURFACE_TESTS")
    }
  end

  def active_line_count(script, expected_line)
    script.lines.count do |line|
      line.delete_suffix("\n").delete_suffix("\r").strip == expected_line
    end
  end

  # A source-level release gate for REC-001. The runtime behavior is covered by the bilingual XCUI
  # journey; this verifier makes it impossible to silently comment out the journey, its real fault
  # fixture, the direct actions, or the pre-Defaults privacy boundary while retaining stale strings.
  def verify_predefaults_startup_recovery!(root:, source_overrides: {})
    sources = PREDEFAULTS_RECOVERY_SOURCE_PATHS.transform_values do |path|
      source_overrides.fetch(path) { File.read(File.join(root, path)) }
    end

    verify_predefaults_sanitized_context!(sources)
    verify_predefaults_diagnostics_boundary!(sources)
    verify_predefaults_controller_boundary!(sources)
    verify_predefaults_runtime_fixture!(sources)
    verify_predefaults_ui_journey!(sources)
    true
  end

  def verify_predefaults_sanitized_context!(sources)
    failure = swift_declaration_block(
      sources.fetch(:app_runtime),
      "nonisolated struct ArchiveStartupFailure: Equatable, Sendable"
    )
    assert_exact_swift_fields!(
      failure,
      [
        ["stage", "ArchiveStartupFailureStage"],
        ["attemptNumber", "Int"],
        ["occurredAt", "Date"],
        ["portableArchiveRecoveryOffered", "Bool"]
      ],
      "sanitized ArchiveStartupFailure"
    )

    preparation_failure = swift_declaration_block(
      sources.fetch(:database_schema),
      "nonisolated struct ArchiveStartupPreparationFailure: Error, Equatable, Sendable"
    )
    assert_exact_swift_fields!(
      preparation_failure,
      [["portableArchiveRecoveryOffered", "Bool"]],
      "sanitized archive-preparation result"
    )

    coordinator = sources.fetch(:startup_coordinator)
    require_active_fragment!(
      coordinator,
      "case .failure(let preparationFailure):",
      "coordinator sanitized failure mapping"
    )
    require_active_fragment!(
      coordinator,
      "preparationFailure.portableArchiveRecoveryOffered",
      "coordinator recovery eligibility mapping"
    )
    forbidden_failure_tokens = ["Error", "String", "URL", "Data", "NSError"]
    leaked = forbidden_failure_tokens.select { |token| failure.match?(/:\s*#{Regexp.escape(token)}\b/) }
    unless leaked.empty?
      raise PreDefaultsRecoveryGateError,
            "REC-001 sanitized failure context exposes forbidden fields: #{leaked.join(', ')}"
    end
  end

  def verify_predefaults_diagnostics_boundary!(sources)
    diagnostics = sources.fetch(:diagnostics)
    assert_exact_swift_fields!(
      swift_declaration_block(diagnostics, "private struct Payload: Codable"),
      [["schemaVersion", "Int"], ["metadata", "MetadataPayload"], ["context", "ContextPayload"]],
      "startup diagnostics root schema"
    )
    assert_exact_swift_fields!(
      swift_declaration_block(diagnostics, "private struct MetadataPayload: Codable"),
      [
        ["generatedAt", "String"],
        ["appVersion", "String"],
        ["appBuild", "String"],
        ["bundleIdentifier", "String"],
        ["operatingSystem", "OperatingSystemPayload"],
        ["sandboxed", "Bool"]
      ],
      "startup diagnostics metadata schema"
    )
    assert_exact_swift_fields!(
      swift_declaration_block(diagnostics, "private struct OperatingSystemPayload: Codable"),
      [["majorVersion", "Int"], ["minorVersion", "Int"], ["patchVersion", "Int"]],
      "startup diagnostics operating-system schema"
    )
    assert_exact_swift_fields!(
      swift_declaration_block(diagnostics, "private struct ContextPayload: Codable"),
      [["stageCode", "String"], ["attempt", "Int"], ["portableRecoveryOffered", "Bool"]],
      "startup diagnostics safe context schema"
    )

    diagnostics_code = swift_code_without_comments(diagnostics)
    forbidden_dependencies = %w[
      AppState
      AppLanguageManager
      UserDefaults
      AppLogger
      TelemetryService
      DiagnosticsPackageService
      ReportSettings
      DatabaseService
    ]
    leaked = forbidden_dependencies.select do |dependency|
      diagnostics_code.match?(/\b#{Regexp.escape(dependency)}\b/)
    end
    unless leaked.empty?
      raise PreDefaultsRecoveryGateError,
            "REC-001 diagnostics boundary gained forbidden dependencies: #{leaked.join(', ')}"
    end

    app_delegate = sources.fetch(:app_delegate)
    %w[
      ArchiveStartupDiagnosticsMetadata
      ArchiveStartupDiagnosticsContext
      ArchiveStartupDiagnosticsEncoder.encode
      ArchiveStartupDiagnosticsSafeWriter().write
    ].each do |marker|
      require_active_fragment!(app_delegate, marker, "production startup diagnostics export")
    end
  end

  def verify_predefaults_controller_boundary!(sources)
    controller = sources.fetch(:controller)
    controller_code = swift_code_without_comments(controller)
    forbidden_dependencies = %w[
      AppState
      AppLanguageManager
      UserDefaults
      AppLogger
      TelemetryService
      DiagnosticsPackageService
      ReportSettings
    ]
    leaked = forbidden_dependencies.select do |dependency|
      controller_code.match?(/\b#{Regexp.escape(dependency)}\b/)
    end
    unless leaked.empty?
      raise PreDefaultsRecoveryGateError,
            "REC-001 controller gained forbidden pre-Defaults dependencies: #{leaked.join(', ')}"
    end

    %w[
      startupRecovery.root
      startupRecovery.retry
      startupRecovery.exportDiagnostics
      startupRecovery.restorePortableArchive
      startupRecovery.quit
    ].each do |identifier|
      require_active_fragment!(controller, %Q{"#{identifier}"}, "recovery accessibility ID")
    end
    require_active_fragment!(
      controller,
      "let directURL = AppRuntime.uiTestPreDefaultsDiagnosticsURL",
      "direct diagnostics URL action"
    )
    require_active_fragment!(
      controller,
      "exportDiagnostics(to: directURL)",
      "direct diagnostics action"
    )
    require_active_fragment!(
      controller,
      "let directURL = AppRuntime.uiTestPreDefaultsPortableArchiveURL",
      "direct portable source action"
    )
    require_active_fragment!(
      controller,
      "beginPortableArchiveFlow(url: directURL)",
      "direct portable action"
    )

    critical_operations = sources.fetch(:critical_operations)
    require_active_fragment!(
      critical_operations,
      "case startupDiagnosticsExport",
      "diagnostics critical-operation kind"
    )
    require_active_fragment!(
      controller,
      ".startupDiagnosticsExport",
      "diagnostics critical-operation admission"
    )
    require_active_fragment!(
      controller,
      "criticalOperation.finish()",
      "diagnostics critical-operation completion"
    )

    privacy_markers = [
      "generation time",
      "app version/build/identifier",
      "sandbox status",
      "attempt count",
      "filesystem paths",
      "observed app names",
      "生成时间",
      "应用版本/构建/标识",
      "沙盒状态",
      "尝试次数",
      "文件路径",
      "采集到的应用名称"
    ]
    missing_privacy = privacy_markers.reject { |marker| controller.include?(marker) }
    unless missing_privacy.empty?
      raise PreDefaultsRecoveryGateError,
            "REC-001 diagnostics disclosure is incomplete: #{missing_privacy.join(', ')}"
    end
    %w[zh-hans zh-cn zh-sg].each do |language|
      require_active_fragment!(controller, %Q{"#{language}"}, "Simplified Chinese locale allowlist")
    end
    if controller_code.include?('languageIdentifier.hasPrefix("zh")')
      raise PreDefaultsRecoveryGateError,
            "REC-001 bootstrap copy must not classify Traditional Chinese locales as Simplified Chinese"
    end
  end

  def verify_predefaults_runtime_fixture!(sources)
    app_runtime = sources.fetch(:app_runtime)
    %w[
      CHRONICLE_UI_TEST_PREDEFAULTS_STARTUP_FAILURE
      CHRONICLE_UI_TEST_PREDEFAULTS_DIAGNOSTICS_PATH
      CHRONICLE_UI_TEST_PREDEFAULTS_PORTABLE_ARCHIVE_PATH
      resolveUITestPreDefaultsRecoveryURL
      validatedRuntimeFixture != nil
      rawURL.path == resolvedURL.path
      resolvedURL.path.hasPrefix(workspacePrefix)
      uiTestRecoveryPathIsDirectory(workspaceURL)
      resolvedURL.deletingLastPathComponent() == exportsURL
      resolvedURL.deletingLastPathComponent() == workspaceURL
      uiTestRecoveryPathIsSingleLinkRegularFile(resolvedURL)
      Darwin.lstat
    ].each do |marker|
      require_active_fragment!(app_runtime, marker, "workspace-bound DEBUG recovery fixture")
    end
    unless app_runtime.match?(
      /#if DEBUG.*CHRONICLE_UI_TEST_PREDEFAULTS_DIAGNOSTICS_PATH.*CHRONICLE_UI_TEST_PREDEFAULTS_PORTABLE_ARCHIVE_PATH.*#endif/m
    )
      raise PreDefaultsRecoveryGateError,
            "REC-001 direct URL fixtures must remain DEBUG-only"
    end

    database_schema = sources.fetch(:database_schema)
    require_active_fragment!(
      database_schema,
      "if AppRuntime.uiTestForcesPreDefaultsStartupFailure {",
      "real archive-preparation failure fixture"
    )
    require_active_fragment!(
      database_schema,
      "Deterministic pre-defaults archive-startup failure.",
      "real archive-preparation failure throw"
    )
  end

  def verify_predefaults_ui_journey!(sources)
    ui_tests = swift_code_without_comments(sources.fetch(:ui_tests))
    definition_pattern = /^\s*func\s+#{Regexp.escape(PREDEFAULTS_RECOVERY_TEST)}\s*\(\)\s+throws\s*\{/
    unless ui_tests.lines.count { |line| line.match?(definition_pattern) } == 1
      raise PreDefaultsRecoveryGateError,
            "REC-001 bilingual UI test is missing or commented out"
    end
    body = swift_declaration_block(
      ui_tests,
      "func #{PREDEFAULTS_RECOVERY_TEST}() throws"
    )

    active_markers = [
      "productionLikeRuntimeFixture: .noEvents,",
      "preDefaultsStartupFailure: true,",
      "preDefaultsDiagnosticsURL: diagnosticsURL,",
      "preDefaultsPortableArchiveURL: invalidPortableArchiveURL,",
      "Data(String(repeating: privateSentinel, count: 4).utf8).write(",
      "JSONSerialization.jsonObject(with: diagnosticsData)",
      "Set(diagnostics.keys)",
      "context[\"stageCode\"] as? String",
      "context[\"attempt\"] as? Int",
      "context[\"portableRecoveryOffered\"] as? Bool",
      "diagnosticsText.contains(forbiddenValue)",
      "enterFocusedText(\"correct horse battery staple\", app: recoveryApp)",
      "startupRecovery.inspectPortableArchive",
      "retryRemainedBlocked",
      "recoveryApp.state == .notRunning"
    ]
    active_markers.each do |marker|
      require_active_fragment!(body, marker, "active REC-001 UI journey")
    end
    %w[
      startupRecovery.root
      startupRecovery.retry
      startupRecovery.exportDiagnostics
      startupRecovery.restorePortableArchive
      startupRecovery.quit
      popover.controller
      dashboard.sidebar.header
      onboarding.header
    ].each do |identifier|
      require_active_fragment!(body, %Q{"#{identifier}"}, "REC-001 UI assertion")
    end
    %w[
      generatedAt
      appVersion
      appBuild
      bundleIdentifier
      operatingSystem
      sandboxed
      stageCode
      attempt
      portableRecoveryOffered
    ].each do |safe_field|
      require_active_fragment!(body, %Q{"#{safe_field}"}, "diagnostics allowlist assertion")
    end
    require_active_fragment!(body, "surfaceLanguage", "bilingual REC-001 language selection")
    require_active_fragment!(body, "surfaceLabel(", "bilingual REC-001 copy assertion")

    make_app = swift_declaration_block(ui_tests, "private func makeApp(")
    %w[
      CHRONICLE_UI_TEST_PREDEFAULTS_STARTUP_FAILURE
      CHRONICLE_UI_TEST_PREDEFAULTS_DIAGNOSTICS_PATH
      CHRONICLE_UI_TEST_PREDEFAULTS_PORTABLE_ARCHIVE_PATH
    ].each do |environment_key|
      require_active_fragment!(make_app, environment_key, "makeApp REC-001 environment wiring")
    end

    smoke_script = sources.fetch(:smoke_script)
    plan = release_plan(smoke_script)
    unless plan.fetch(:surfaces).include?(PREDEFAULTS_RECOVERY_TEST)
      raise PreDefaultsRecoveryGateError,
            "REC-001 UI test is not active in the shared bilingual release surface plan"
    end
    REQUIRED_BILINGUAL_COMMANDS.each do |command|
      unless active_line_count(smoke_script, command) == 1
        raise PreDefaultsRecoveryGateError,
              "REC-001 release plan lost active bilingual command: #{command}"
      end
    end
    REQUIRED_LANGUAGE_WIRING.each do |line|
      unless active_line_count(smoke_script, line) == 1
        raise PreDefaultsRecoveryGateError,
              "REC-001 release plan lost active language wiring: #{line}"
      end
    end
  end

  def swift_declaration_block(source, anchor)
    uncommented_source = swift_code_without_comments(source)
    binary_source = uncommented_source.b
    anchor_index = binary_source.index(anchor.b)
    unless anchor_index
      raise PreDefaultsRecoveryGateError, "REC-001 source declaration is missing: #{anchor}"
    end
    opening_index = binary_source.index("{".b, anchor_index + anchor.bytesize)
    unless opening_index
      raise PreDefaultsRecoveryGateError, "REC-001 source declaration has no body: #{anchor}"
    end

    depth = 0
    (opening_index...binary_source.bytesize).each do |index|
      case binary_source.getbyte(index)
      when "{".ord
        depth += 1
      when "}".ord
        depth -= 1
        if depth.zero?
          return binary_source.byteslice(anchor_index, index - anchor_index + 1)
            .force_encoding(uncommented_source.encoding)
        end
      end
    end
    raise PreDefaultsRecoveryGateError, "REC-001 source declaration is unterminated: #{anchor}"
  end

  def assert_exact_swift_fields!(block, expected, label)
    actual = block.scan(/^\s*let\s+([A-Za-z0-9_]+)\s*:\s*([^=\n{]+?)\s*$/).map do |name, type|
      [name, type.strip]
    end
    return if actual == expected

    raise PreDefaultsRecoveryGateError,
          "REC-001 #{label} changed: expected #{expected.inspect}, got #{actual.inspect}"
  end

  def require_active_fragment!(source, fragment, label)
    return if swift_code_without_comments(source).include?(fragment)

    raise PreDefaultsRecoveryGateError,
          "REC-001 #{label} is missing or commented out: #{fragment}"
  end

  def swift_code_without_comments(source)
    # Swift permits nested block comments. Strip innermost complete comments repeatedly so an
    # outer comment cannot make a declaration or assertion look active to a source-level gate.
    # Preserve newlines while masking comment bytes so declaration layout remains inspectable.
    code = source.dup
    loop do
      stripped = code.gsub(%r{/\*(?:(?!/\*|\*/).)*\*/}m) do |comment|
        comment.gsub(/[^\r\n]/, " ")
      end
      break if stripped == code

      code = stripped
    end
    if code.match?(%r{/\*|\*/})
      raise PreDefaultsRecoveryGateError,
            "REC-001 Swift comment structure is unterminated or unsupported"
    end
    code.lines.map do |line|
      line.sub(%r{//.*$}) { |comment| " " * comment.length }
    end.join
  end
end
