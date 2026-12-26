# frozen_string_literal: true

# A target can crash after an assertion and be relaunched by XCUIApplication.
# Check the target's output even when XCTest counted every test as passed.
require "tmpdir"

bundle = ARGV.fetch(0)
Dir.mktmpdir("chronicle-ui-log-") do |root|
  out = File.join(root, "diagnostics")
  abort "Cannot read UI test diagnostics" unless system(
    "xcrun", "xcresulttool", "export", "diagnostics", "--path", bundle, "--output-path", out,
    out: File::NULL
  )
  logs = Dir.glob(File.join(out, "**", "StandardOutputAndStandardError-com.Chronicle.Chronicle.UISmoke.txt"))
  abort "Chronicle UI target output is missing" if logs.empty?
  logs.each do |file|
    abort "Unexpected UI target log" unless File.file?(file) && !File.symlink?(file)
    File.foreach(file, mode: "rb").with_index(1) do |line, number|
      plain = line.gsub(/\e\[[0-9;]*m/, "")
      if plain.match?(/Program crashed:|Terminating app due to uncaught exception|Fatal error:|Assertion failed:/)
        abort "Chronicle UI target reported a crash on line #{number}. Inspect the xcresult diagnostics."
      end
    end
  end
  puts "Chronicle UI target logs verified: no crash reports."
end
