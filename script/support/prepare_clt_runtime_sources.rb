#!/usr/bin/env ruby
# frozen_string_literal: true

require "fileutils"
require "digest"
require "json"
require "pathname"

def fail_preparation(message)
  warn "CLT source preparation: #{message}"
  exit 1
end

def identity(stat)
  [stat.dev, stat.ino, stat.size, stat.mtime.to_r, stat.ctime.to_r, stat.nlink]
end

def read_regular_source(path, relative)
  before = path.lstat
  unless before.file? && !before.symlink? && before.nlink == 1
    fail_preparation("source must be a non-symlink, single-link regular file: #{relative}")
  end

  bytes = File.open(path, File::RDONLY | File::NOFOLLOW) do |file|
    opened = file.stat
    unless identity(opened) == identity(before)
      fail_preparation("source identity changed before read: #{relative}")
    end
    content = file.read
    after = file.stat
    unless identity(after) == identity(opened)
      fail_preparation("source changed while it was read: #{relative}")
    end
    content
  end
  final = path.lstat
  unless identity(final) == identity(before)
    fail_preparation("source identity changed after read: #{relative}")
  end
  bytes
rescue Errno::ENOENT
  fail_preparation("source disappeared while it was read: #{relative}")
rescue SystemCallError => error
  fail_preparation("source could not be read safely: #{relative}: #{error.message}")
end

root = Pathname(ARGV.fetch(0) do
  fail_preparation("usage: prepare_clt_runtime_sources.rb <source-root> <empty-destination>")
end).expand_path
destination = Pathname(ARGV.fetch(1) do
  fail_preparation("usage: prepare_clt_runtime_sources.rb <source-root> <empty-destination>")
end).expand_path
fail_preparation("unexpected arguments") unless ARGV.length == 2
fail_preparation("source root is not a directory: #{root}") unless root.directory?
fail_preparation("destination is not a directory: #{destination}") unless destination.directory?
fail_preparation("destination must not be a symlink") if destination.symlink?
fail_preparation("destination must be empty") unless destination.children.empty?

source_root = root.join("Chronicle")
fail_preparation("Chronicle source directory is missing") unless source_root.directory?
source_paths = Dir.glob(source_root.join("**/*.swift").to_s).sort.map { |path| Pathname(path) }
fail_preparation("no production Swift sources found") if source_paths.empty?
preview_manifest_path = Pathname(__dir__).join("clt_preview_sources.txt")
fail_preparation("reviewed preview manifest is missing") unless preview_manifest_path.file? && !preview_manifest_path.symlink?
expected_preview_sources = File.readlines(preview_manifest_path, chomp: true).reject(&:empty?)
unless expected_preview_sources.uniq.length == expected_preview_sources.length &&
       expected_preview_sources.all? { |path| path.match?(/\AChronicle\/[A-Za-z0-9_+ .\/-]+[.]swift\z/) }
  fail_preparation("reviewed preview manifest is invalid")
end

prepared = []
preview_sources = []
source_records = []
source_paths.each do |source_path|
  relative = source_path.relative_path_from(root)
  bytes = read_regular_source(source_path, relative)
  original_digest = Digest::SHA256.hexdigest(bytes)
  begin
    text = bytes.force_encoding(Encoding::UTF_8)
    fail_preparation("source is not valid UTF-8: #{relative}") unless text.valid_encoding?
  rescue EncodingError => error
    fail_preparation("source encoding failed for #{relative}: #{error.message}")
  end

  lines = text.lines
  if relative.to_s == "Chronicle/ChronicleApp.swift"
    main_indices = lines.each_index.select { |index| lines[index].match?(/^@main\s*$/) }
    unless main_indices.length == 1
      fail_preparation("ChronicleApp.swift must contain exactly one standalone @main line")
    end
    lines.delete_at(main_indices.fetch(0))
  elsif lines.any? { |line| line.match?(/^@main\s*$/) }
    fail_preparation("unexpected production @main declaration: #{relative}")
  end

  preview_index = lines.index { |line| line.match?(/^\s*#Preview\b/) }
  if preview_index
    preview_sources << relative.to_s
    tail = lines.drop(preview_index)
    forbidden_tail = tail.drop(1).find do |line|
      line.match?(/^\s*(?:@[A-Za-z_][A-Za-z0-9_.]*(?:\([^\n]*\))?\s*)*(?:public\s+|internal\s+|fileprivate\s+|private\s+|nonisolated\s+)*(?:actor|class|enum|extension|func|import|protocol|struct|typealias)\b/)
    end
    if forbidden_tail
      fail_preparation(
        "#{relative} contains a top-level declaration after its first #Preview: #{forbidden_tail.strip}"
      )
    end

    conditional_depth = 0
    lines.take(preview_index).each do |line|
      if line.match?(/^\s*#if(?:\s|$)/)
        conditional_depth += 1
      elsif line.match?(/^\s*#endif(?:\s|$)/)
        conditional_depth -= 1
        fail_preparation("unbalanced #endif before #Preview in #{relative}") if conditional_depth.negative?
      end
    end
    lines = lines.take(preview_index)
    conditional_depth.times { lines << "#endif\n" }
  end

  target = destination.join(relative)
  FileUtils.mkdir_p(target.dirname)
  fail_preparation("prepared target unexpectedly exists: #{target}") if target.exist? || target.symlink?
  prepared_bytes = lines.join
  File.open(target, File::WRONLY | File::CREAT | File::EXCL | File::NOFOLLOW, 0o600) do |file|
    file.write(prepared_bytes)
    file.flush
    file.fsync
  end
  prepared << relative.to_s
  source_records << {
    "path" => relative.to_s,
    "original_size" => bytes.bytesize,
    "original_sha256" => original_digest,
    "prepared_size" => prepared_bytes.bytesize,
    "prepared_sha256" => Digest::SHA256.hexdigest(prepared_bytes)
  }
end

unless preview_sources == expected_preview_sources
  fail_preparation(
    "preview inventory changed: expected #{expected_preview_sources.inspect}, got #{preview_sources.inspect}"
  )
end

manifest = {
  "schema_version" => 1,
  "source_count" => prepared.length,
  "preview_source_count" => preview_sources.length,
  "sources" => prepared,
  "preview_sources" => preview_sources,
  "source_records" => source_records
}
puts JSON.generate(manifest)
