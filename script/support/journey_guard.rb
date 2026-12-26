# frozen_string_literal: true

# Source-level release gate for JOURNEY-001. The runtime smoke exercises the
# note-only ReviewInbox contract; this verifier keeps Notes on the exact
# Pending Review -> immutable snapshot -> Timeline/Reviewed Markdown path and
# ignores declarations hidden inside Swift or strings-file comments.
module ChronicleJourneyGuard
  class GateError < StandardError; end

  REQUIRED_PATHS = %w[
    Chronicle/Models/ReviewInbox.swift
    Chronicle/Models/ReviewDomain.swift
    Chronicle/Services/Database/DatabaseService+ReviewInbox.swift
    Chronicle/Services/Database/DatabaseService+ReviewDomain.swift
    Chronicle/Services/Database/DatabaseService+Schema.swift
    Chronicle/Services/Database/DatabaseService+WorkBlockHistory.swift
    Chronicle/Services/Database/DatabaseService+ReviewExport.swift
    Chronicle/Services/Reports/ReviewMarkdownExportService.swift
    Chronicle/Views/PendingReviewView.swift
    Chronicle/Views/WorkBlockTimelineView.swift
    ChronicleUITests/ChronicleUITests.swift
    Chronicle/en.lproj/Localizable.strings
    Chronicle/zh-Hans.lproj/Localizable.strings
    script/support/clt_runtime_smoke_cases.txt
    script/support/clt_runtime_smoke_main.swift
  ].freeze

  LOCALIZATION_KEYS = %w[
    pending_review.notes.title
    pending_review.notes.detail
    pending_review.notes.point
    pending_review.notes.interval
    timeline.review_notes.point
    timeline.review_notes.interval
    timeline.review_notes.saved_in
    timeline.review_notes.continues_before
    timeline.review_notes.continues_after
    timeline.review_notes.legacy_unavailable
    review_markdown.content.notes
    review_markdown.content.note.point
    review_markdown.content.note.interval
    review_markdown.content.note.continues_before
    review_markdown.content.note.continues_after
    review_markdown.content.legacy_notes_unavailable
  ].freeze

  FROZEN_READER_PATHS = %w[
    Chronicle/Services/Database/DatabaseService+WorkBlockHistory.swift
    Chronicle/Services/Database/DatabaseService+ReviewExport.swift
    Chronicle/Services/Reports/ReviewMarkdownExportService.swift
    Chronicle/Views/WorkBlockTimelineView.swift
  ].freeze

  LIVE_NOTE_PATTERNS = {
    /\bMarkers\b/ => "Markers table",
    /\bMarkerSpans\b/ => "MarkerSpans table",
    /\bfetchReviewInboxNotesInternal\b/ => "live ReviewInbox Notes loader",
    /\bfetchMarkers[A-Za-z0-9_]*\b/ => "live point-Note loader",
    /\bfetchMarkerSpans[A-Za-z0-9_]*\b/ => "live interval-Note loader",
    /\bMarkerRow\b/ => "live point-Note model",
    /\bMarkerSpanRow\b/ => "live interval-Note model"
  }.freeze

  module_function

  def verify!(root:, source_overrides: {})
    root = File.expand_path(root)
    sources = REQUIRED_PATHS.to_h do |relative|
      source = source_overrides.fetch(relative) do
        path = File.join(root, relative)
        begin
          stat = File.lstat(path)
        rescue Errno::ENOENT
          raise GateError, "JOURNEY-001 required source is missing: #{relative}"
        end
        unless stat.file? && !stat.symlink?
          raise GateError, "JOURNEY-001 required source is unsafe: #{relative}"
        end
        File.binread(path)
      end
      [relative, source]
    end

    review_inbox_model = code_without_comments(
      sources.fetch("Chronicle/Models/ReviewInbox.swift")
    )
    review_domain_model = code_without_comments(
      sources.fetch("Chronicle/Models/ReviewDomain.swift")
    )
    inbox_database = code_without_comments(
      sources.fetch("Chronicle/Services/Database/DatabaseService+ReviewInbox.swift")
    )
    review_database = code_without_comments(
      sources.fetch("Chronicle/Services/Database/DatabaseService+ReviewDomain.swift")
    )
    schema = code_without_comments(
      sources.fetch("Chronicle/Services/Database/DatabaseService+Schema.swift")
    )
    history_database = code_without_comments(
      sources.fetch("Chronicle/Services/Database/DatabaseService+WorkBlockHistory.swift")
    )
    review_export_database = code_without_comments(
      sources.fetch("Chronicle/Services/Database/DatabaseService+ReviewExport.swift")
    )
    reviewed_markdown = code_without_comments(
      sources.fetch("Chronicle/Services/Reports/ReviewMarkdownExportService.swift")
    )
    pending_review = code_without_comments(
      sources.fetch("Chronicle/Views/PendingReviewView.swift")
    )
    timeline = code_without_comments(
      sources.fetch("Chronicle/Views/WorkBlockTimelineView.swift")
    )
    harness = code_without_comments(
      sources.fetch("script/support/clt_runtime_smoke_main.swift")
    )

    %w[
      let\ notes:\ [ReviewInboxNote]
      var\ isEmpty:\ Bool\ {\ blocks.isEmpty\ &&\ notes.isEmpty\ }
      &&\ lhs.notes\ ==\ rhs.notes
      nonisolated\ struct\ ReviewInboxNote
    ].each do |escaped_fragment|
      fragment = escaped_fragment.gsub("\\ ", " ")
      require_fragment!(review_inbox_model, fragment, "ReviewInbox Notes contract")
    end

    %w[
      let\ notesCaptureVersion:\ Int?
      nonisolated\ struct\ ReviewSnapshotNoteRow
      let\ notes:\ [ReviewSnapshotNoteRow]
    ].each do |escaped_fragment|
      fragment = escaped_fragment.gsub("\\ ", " ")
      require_fragment!(review_domain_model, fragment, "immutable snapshot Notes model")
    end

    inbox_fetch = extract_swift_function_containing(
      inbox_database,
      "fetchReviewInbox",
      "let notes = try fetchReviewInboxNotesInternal("
    )
    require_order!(
      inbox_fetch,
      "let reviewFloor = checkpoint ?? 0",
      "let notes = try fetchReviewInboxNotesInternal(",
      "Pending Review cutoff before Notes read"
    )
    require_order!(
      inbox_fetch,
      "let notes = try fetchReviewInboxNotesInternal(",
      "notes.first?.startTime",
      "note-only Pending Review range"
    )
    require_order!(
      inbox_fetch,
      "notes.first?.startTime",
      "notes: notes",
      "Pending Review Notes delivery"
    )

    live_note_fetch = extract_swift_function(
      inbox_database,
      "fetchReviewInboxNotesInternal"
    )
    %w[
      FROM\ Markers
      kind:\ .point
      FROM\ MarkerSpans
      kind:\ .interval
      return\ notes.sorted
    ].each do |escaped_fragment|
      fragment = escaped_fragment.gsub("\\ ", " ")
      require_fragment!(live_note_fetch, fragment, "point/interval Pending Review Notes load")
    end

    completion = extract_swift_function_containing(
      review_database,
      "completeReview",
      "reviewedInbox: ReviewInbox"
    )
    require_order!(
      completion,
      'BEGIN IMMEDIATE TRANSACTION;',
      "let currentNotes = try fetchReviewInboxNotesInternal(",
      "transactional Notes refresh"
    )
    require_order!(
      completion,
      "let currentNotes = try fetchReviewInboxNotesInternal(",
      "notes: currentNotes",
      "exact refreshed ReviewInbox Notes"
    )
    require_order!(
      completion,
      "notes: currentNotes",
      "guard currentInbox == reviewedInbox",
      "exact-inbox equality before freeze"
    )
    require_order!(
      completion,
      "guard currentInbox == reviewedInbox",
      "let snapshotId = try insertReviewSnapshotInternal(",
      "snapshot insert after equality"
    )
    require_order!(
      completion,
      "let snapshotId = try insertReviewSnapshotInternal(",
      "try insertReviewSnapshotNoteInternal(",
      "immutable Notes insert after snapshot"
    )
    require_order!(
      completion,
      "try insertReviewSnapshotNoteInternal(",
      'COMMIT;',
      "immutable Notes insert before commit"
    )

    snapshot_insert = extract_swift_function(
      review_database,
      "insertReviewSnapshotInternal"
    )
    require_fragment!(snapshot_insert, "notes_capture_version", "Notes capture version column")
    require_fragment!(
      snapshot_insert,
      "VALUES (?, ?, ?, ?, ?, NULL, NULL, 1);",
      "authoritative Notes capture version"
    )
    note_insert = extract_swift_function(
      review_database,
      "insertReviewSnapshotNoteInternal"
    )
    require_fragment!(note_insert, "INSERT INTO ReviewSnapshotNotes", "immutable Notes insert")
    require_fragment!(note_insert, "note.text", "immutable Notes text insert")
    note_copy = extract_swift_function(
      review_database,
      "copyReviewSnapshotNotesInternal"
    )
    require_fragment!(note_copy, "FROM ReviewSnapshotNotes", "revision Notes copy source")

    notes_table = extract_swift_function(
      schema,
      "createReviewSnapshotNotesTableIfNeeded"
    )
    %w[
      CREATE\ TABLE\ IF\ NOT\ EXISTS\ ReviewSnapshotNotes
      UNIQUE\ (snapshot_id,\ ordinal)
      UNIQUE\ (snapshot_id,\ kind,\ source_id)
      FOREIGN\ KEY\ (snapshot_id)\ REFERENCES\ ReviewSnapshots(id)\ ON\ DELETE\ CASCADE
    ].each do |escaped_fragment|
      fragment = escaped_fragment.gsub("\\ ", " ")
      require_fragment!(notes_table, fragment, "immutable ReviewSnapshotNotes schema")
    end
    if notes_table.match?(/REFERENCES\s+(?:Markers|MarkerSpans)\b/)
      raise GateError, "JOURNEY-001 immutable ReviewSnapshotNotes must not reference live Notes tables"
    end
    migration = extract_swift_function(schema, "migrateReviewSnapshotNotesIfNeeded")
    require_fragment!(migration, "notes_capture_version", "legacy Notes availability marker")
    require_fragment!(
      migration,
      "createReviewSnapshotNotesTableIfNeeded()",
      "immutable Notes migration"
    )

    note_history = extract_swift_function(
      history_database,
      "fetchReviewNoteHistoryInternal"
    )
    require_fragment!(
      note_history,
      "SELECT n.id, n.snapshot_id, n.ordinal, n.kind, n.source_id,",
      "Timeline frozen Notes projection"
    )
    require_fragment!(note_history, "FROM ReviewSnapshotNotes n", "Timeline frozen Notes query")
    require_fragment!(note_history, "ReviewSnapshotNoteRow(", "Timeline frozen Notes model")
    %w[
      let\ notes:\ [ReviewSnapshotNoteRow]
      DatabaseService.shared.fetchReviewNoteHistory(
      ReviewNoteHistoryRow(
      timeline.reviewNote.\(note.snapshotId):\(note.ordinal)
    ].each do |escaped_fragment|
      fragment = escaped_fragment.gsub("\\ ", " ")
      require_fragment!(timeline, fragment, "Timeline frozen Notes presentation")
    end

    export_fetch = extract_swift_function(
      review_export_database,
      "fetchCurrentReviewSnapshotDetailsInternal"
    )
    require_fragment!(export_fetch, "FROM ReviewSnapshotNotes note_overlap", "Reviewed Markdown range query")
    require_fragment!(
      export_fetch,
      "notes: try fetchReviewSnapshotNotesInternal(snapshotId: snapshot.id)",
      "Reviewed Markdown frozen Notes hydration"
    )
    daily_documents = extract_swift_function(reviewed_markdown, "dailyDocuments")
    require_fragment!(
      daily_documents,
      "let notes = detail.notes.compactMap",
      "Reviewed Markdown frozen Notes source"
    )
    require_fragment!(daily_documents, "kind: note.kind", "Reviewed Markdown Notes rendering model")
    markdown_render = extract_swift_function(reviewed_markdown, "render")
    require_fragment!(
      markdown_render,
      'review_markdown.content.notes',
      "Reviewed Markdown Notes section"
    )
    require_fragment!(
      markdown_render,
      'review_markdown.content.legacy_notes_unavailable',
      "truthful legacy Reviewed Markdown"
    )

    # A nested counter such as pendingReview.notes.count cannot stand in for
    # the section that owns the notes. Require the complete identifier.
    require_fragment!(
      pending_review,
      '.accessibilityIdentifier("pendingReview.notes")',
      "Pending Review Notes stable identifier"
    )
    require_fragment!(
      pending_review,
      '.accessibilityIdentifier("pendingReview.note.\(note.id)")',
      "Pending Review Note row stable identifier"
    )

    FROZEN_READER_PATHS.each do |relative|
      reader = code_without_comments(sources.fetch(relative))
      LIVE_NOTE_PATTERNS.each do |pattern, label|
        next unless reader.match?(pattern)

        raise GateError, "JOURNEY-001 #{relative} reads #{label} instead of frozen ReviewSnapshotNotes"
      end
    end

    # The UI journey checks the visible heading independently of the stable
    # section identifier. Catch stale expectations before launching two Macs.
    journey = extract_swift_function(
      code_without_comments(sources.fetch("ChronicleUITests/ChronicleUITests.swift")),
      "testProductionLikeRuntimeReviewJourney"
    )
    { "en" => "english", "zh-Hans" => "simplifiedChinese" }.each do |locale, argument|
      relative = "Chronicle/#{locale}.lproj/Localizable.strings"
      localized = code_without_comments(sources.fetch(relative))
      LOCALIZATION_KEYS.each do |key|
        count = localized.scan(/^\s*"#{Regexp.escape(key)}"\s*=/).length
        next if count == 1

        raise GateError,
              "JOURNEY-001 #{relative} must define active localized key #{key} exactly once; found #{count}"
      end
      heading = localized[/^\s*"pending_review\.notes\.title"\s*=\s*("(?:\\.|[^"\\])+")\s*;/, 1]
      unless heading && journey.match?(/\b#{argument}:\s*#{Regexp.escape(heading)}/)
        raise GateError, "JOURNEY-001 review UI test and #{locale} pending_review.notes.title disagree"
      end
    end

    manifest_cases = sources.fetch("script/support/clt_runtime_smoke_cases.txt")
      .lines.map(&:strip).reject(&:empty?)
    runtime_case = "pending_review.live_projection_truth"
    unless manifest_cases.count(runtime_case) == 1
      raise GateError, "JOURNEY-001 runtime manifest must contain #{runtime_case} exactly once"
    end
    require_fragment!(
      harness,
      '("pending_review.live_projection_truth", liveProjectionStaysTruthful)',
      "active runtime registration"
    )
    runtime = extract_swift_function(harness, "liveProjectionStaysTruthful")
    %w[
      let\ frozenPointNote\ =\ ReviewInboxNote(
      let\ noteOnlyInbox\ =\ ReviewInbox(
      notes:\ [frozenPointNote]
      !noteOnlyInbox.isEmpty
      emptyInbox.isEmpty
      noteOnlyInbox\ !=\ emptyInbox
      noteOnlyInbox\ !=\ changedNoteInbox
    ].each do |escaped_fragment|
      fragment = escaped_fragment.gsub("\\ ", " ")
      require_fragment!(runtime, fragment, "note-only ReviewInbox runtime assertion")
    end

    true
  end

  def require_fragment!(source, fragment, label)
    return if source.include?(fragment)

    raise GateError, "JOURNEY-001 #{label} is missing or commented out: #{fragment}"
  end

  def require_order!(source, first, second, label)
    first_index = source.index(first)
    second_index = source.index(second)
    return if first_index && second_index && first_index < second_index

    raise GateError, "JOURNEY-001 #{label} is missing or out of order"
  end

  def extract_swift_function(source, name)
    functions = swift_functions_named(source, name)
    return functions.fetch(0) if functions.length == 1
    raise GateError, "JOURNEY-001 Swift function is missing: #{name}" if functions.empty?

    raise GateError, "JOURNEY-001 Swift function is ambiguous: #{name}"
  end

  def extract_swift_function_containing(source, name, fragment)
    matches = swift_functions_named(source, name).select { |body| body.include?(fragment) }
    return matches.fetch(0) if matches.length == 1
    if matches.empty?
      raise GateError,
            "JOURNEY-001 Swift function #{name} containing #{fragment} is missing or commented out"
    end

    raise GateError, "JOURNEY-001 Swift function #{name} containing #{fragment} is ambiguous"
  end

  def swift_functions_named(source, name)
    matches = []
    offset = 0
    pattern = /\bfunc\s+#{Regexp.escape(name)}\s*\(/
    while (match = pattern.match(source, offset))
      opening = source.index("{", match.begin(0))
      raise GateError, "JOURNEY-001 Swift function body is missing: #{name}" unless opening

      depth = 0
      finish = nil
      source.each_char.with_index do |character, index|
        next if index < opening

        depth += 1 if character == "{"
        next unless character == "}"

        depth -= 1
        if depth.zero?
          finish = index
          break
        end
      end
      raise GateError, "JOURNEY-001 Swift function body is unbalanced: #{name}" unless finish

      matches << source.byteslice(match.begin(0), finish - match.begin(0) + 1)
      offset = finish + 1
    end
    matches
  end

  def code_without_comments(source)
    code = source.dup
    loop do
      stripped = code.gsub(%r{/\*(?:(?!/\*|\*/).)*\*/}m) do |comment|
        comment.gsub(/[^\r\n]/, " ")
      end
      break if stripped == code

      code = stripped
    end
    if code.match?(%r{/\*|\*/})
      raise GateError, "JOURNEY-001 source comment structure is unterminated or unsupported"
    end
    code.lines.map do |line|
      line.sub(%r{//.*$}) { |comment| " " * comment.length }
    end.join
  end
end

if $PROGRAM_NAME == __FILE__
  root = ARGV.fetch(0, File.expand_path("../..", __dir__))
  begin
    ChronicleJourneyGuard.verify!(root: root)
    puts "ok: JOURNEY-001 freezes Pending Review Notes for Timeline and Reviewed Markdown"
  rescue ChronicleJourneyGuard::GateError => error
    warn error.message
    exit 1
  end
end
