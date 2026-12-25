#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE_FINGERPRINT_TOOL="${ROOT_DIR}/script/support/release_source_fingerprint.rb"
SOURCE_PREPARER="${ROOT_DIR}/script/support/prepare_clt_runtime_sources.rb"
RUNTIME_HARNESS="${ROOT_DIR}/script/support/clt_runtime_smoke_main.swift"
CASE_MANIFEST="${ROOT_DIR}/script/support/clt_runtime_smoke_cases.txt"
PREVIEW_MANIFEST="${ROOT_DIR}/script/support/clt_preview_sources.txt"
RECEIPT_VERIFIER="${ROOT_DIR}/script/support/verify_clt_runtime_smoke_receipt.rb"
TIMEOUT_RUNNER="${ROOT_DIR}/script/support/run_with_timeout.rb"
LOG_INPUT="${CLT_RUNTIME_SMOKE_LOG_PATH:-${ROOT_DIR}/build/clt-runtime-smoke/chronicle-clt-runtime-smoke.log}"
RECEIPT_INPUT="${CLT_RUNTIME_SMOKE_RECEIPT_PATH:-${ROOT_DIR}/build/clt-runtime-smoke/chronicle-clt-runtime-smoke.receipt.json}"
EXPECTED_SOURCE_FINGERPRINT="${CLT_RUNTIME_SMOKE_SOURCE_FINGERPRINT:-}"
FRAMEWORK_INPUT="${CLT_RUNTIME_SMOKE_SQLCIPHER_FRAMEWORK:-}"
KEEP_WORK_DIR="${CLT_RUNTIME_SMOKE_KEEP_WORK_DIR:-0}"
LOG_STAGING=""
RECEIPT_STAGING=""
WORK_DIR=""

absolute_path() {
  /usr/bin/ruby -e 'puts File.expand_path(ARGV.fetch(0), ARGV.fetch(1))' "$1" "$ROOT_DIR"
}

prepare_evidence_paths() {
  local log_expanded
  local receipt_expanded
  local evidence_parent
  local physical_parent
  local log_leaf
  local receipt_leaf

  log_expanded="$(absolute_path "$LOG_INPUT")"
  receipt_expanded="$(absolute_path "$RECEIPT_INPUT")"
  evidence_parent="$(dirname "$log_expanded")"
  log_leaf="$(basename "$log_expanded")"
  receipt_leaf="$(basename "$receipt_expanded")"
  if [[ ! "$log_leaf" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*[.]log$ ]]; then
    echo "CLT runtime smoke log must have a safe .log basename: ${log_expanded}" >&2
    return 1
  fi
  if [[ ! "$receipt_leaf" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*[.]receipt[.]json$ ]]; then
    echo "CLT runtime smoke receipt must have a safe .receipt.json basename: ${receipt_expanded}" >&2
    return 1
  fi
  mkdir -p "$evidence_parent"
  physical_parent="$(cd "$evidence_parent" && pwd -P)"
  LOG_PATH="${physical_parent}/${log_leaf}"
  if [[ "$(cd "$(dirname "$receipt_expanded")" && pwd -P)" != "$physical_parent" ]]; then
    echo "CLT runtime smoke receipt must be a sibling of its log." >&2
    return 1
  fi
  RECEIPT_PATH="${physical_parent}/${receipt_leaf}"
  for evidence_path in "$LOG_PATH" "$RECEIPT_PATH"; do
    if [[ -L "$evidence_path" || ( -e "$evidence_path" && ! -f "$evidence_path" ) ]]; then
      echo "CLT runtime smoke evidence path is unsafe: ${evidence_path}" >&2
      return 1
    fi
  done
  LOG_STAGING="$(mktemp "${physical_parent}/.${log_leaf}.tmp.XXXXXX")"
  RECEIPT_STAGING="$(mktemp "${physical_parent}/.${receipt_leaf}.tmp.XXXXXX")"
  chmod 600 "$LOG_STAGING" "$RECEIPT_STAGING"
}

select_sqlcipher_framework() {
  local candidates=()
  local candidate
  if [[ -n "$FRAMEWORK_INPUT" ]]; then
    candidates+=("$(absolute_path "$FRAMEWORK_INPUT")")
  else
    candidates+=(
      "${ROOT_DIR}/build/Build/Products/Debug/SQLCipher.framework"
      "${ROOT_DIR}/build/ui-smoke/Build/Products/Debug/SQLCipher.framework"
    )
  fi
  for candidate in "${candidates[@]}"; do
    if [[ -d "$candidate" && ! -L "$candidate" && -f "$candidate/SQLCipher" ]]; then
      SQLCIPHER_FRAMEWORK="$(cd "$(dirname "$candidate")" && pwd -P)/$(basename "$candidate")"
      return 0
    fi
  done
  echo "A built SQLCipher.framework is required. Set CLT_RUNTIME_SMOKE_SQLCIPHER_FRAMEWORK to a fresh macOS framework from the pinned package." >&2
  return 1
}

cleanup() {
  if [[ -n "$LOG_STAGING" && -f "$LOG_STAGING" && ! -L "$LOG_STAGING" ]]; then
    /bin/rm -f -- "$LOG_STAGING"
  fi
  if [[ -n "$RECEIPT_STAGING" && -f "$RECEIPT_STAGING" && ! -L "$RECEIPT_STAGING" ]]; then
    /bin/rm -f -- "$RECEIPT_STAGING"
  fi
  if [[ "$KEEP_WORK_DIR" != "1" && -n "$WORK_DIR" && -d "$WORK_DIR" && ! -L "$WORK_DIR" ]]; then
    case "$WORK_DIR" in
      "${TMPDIR:-/tmp}"/chronicle-clt-runtime-smoke.*)
        /bin/rm -rf -- "$WORK_DIR"
        ;;
      *)
        echo "Refusing to remove unexpected CLT runtime smoke work directory: ${WORK_DIR}" >&2
        ;;
    esac
  fi
}
trap cleanup EXIT

finalize_file() {
  local staging="$1"
  local destination="$2"
  if [[ -L "$destination" || ( -e "$destination" && ! -f "$destination" ) ]]; then
    echo "CLT runtime smoke evidence destination became unsafe: ${destination}" >&2
    return 1
  fi
  /bin/mv -f -- "$staging" "$destination"
}

if (( $# != 0 )); then
  echo "Usage: $0" >&2
  exit 2
fi
if [[ "$KEEP_WORK_DIR" != "0" && "$KEEP_WORK_DIR" != "1" ]]; then
  echo "CLT_RUNTIME_SMOKE_KEEP_WORK_DIR must be 0 or 1." >&2
  exit 2
fi
for required_file in \
  "$SOURCE_FINGERPRINT_TOOL" \
  "$SOURCE_PREPARER" \
  "$RUNTIME_HARNESS" \
  "$CASE_MANIFEST" \
  "$PREVIEW_MANIFEST" \
  "$RECEIPT_VERIFIER" \
  "$TIMEOUT_RUNNER"; do
  if [[ ! -f "$required_file" || -L "$required_file" ]]; then
    echo "CLT runtime smoke input is missing or unsafe: ${required_file}" >&2
    exit 1
  fi
done

run_timed() {
  /usr/bin/ruby "$TIMEOUT_RUNNER" "$@"
}

SWIFTC_BIN="$(xcrun --find swiftc)"
CLANG_BIN="$(xcrun --find clang)"
if [[ -n "${CLT_RUNTIME_SMOKE_SWIFTC:-}" && "$(absolute_path "$CLT_RUNTIME_SMOKE_SWIFTC")" != "$SWIFTC_BIN" ]]; then
  echo "CLT_RUNTIME_SMOKE_SWIFTC cannot override the active xcrun toolchain." >&2
  exit 1
fi
if [[ -n "${CLT_RUNTIME_SMOKE_CLANG:-}" && "$(absolute_path "$CLT_RUNTIME_SMOKE_CLANG")" != "$CLANG_BIN" ]]; then
  echo "CLT_RUNTIME_SMOKE_CLANG cannot override the active xcrun toolchain." >&2
  exit 1
fi
if [[ ! -x "$SWIFTC_BIN" || "$(basename "$SWIFTC_BIN")" != "swiftc" ]]; then
  echo "CLT_RUNTIME_SMOKE_SWIFTC must resolve to an executable named swiftc." >&2
  exit 1
fi
if [[ ! -x "$CLANG_BIN" || "$(basename "$CLANG_BIN")" != "clang" ]]; then
  echo "CLT_RUNTIME_SMOKE_CLANG must resolve to an executable named clang." >&2
  exit 1
fi
SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
if [[ ! -d "$SDK_PATH" ]]; then
  echo "The macOS SDK path is unavailable: ${SDK_PATH}" >&2
  exit 1
fi
HOST_ARCH="$(uname -m)"
case "$HOST_ARCH" in
  arm64|x86_64) ;;
  *)
    echo "Unsupported CLT runtime smoke host architecture: ${HOST_ARCH}" >&2
    exit 1
    ;;
esac
TARGET_TRIPLE="${HOST_ARCH}-apple-macos14.0"
/usr/bin/ruby -e '
  project = File.binread(ARGV.fetch(0))
  required = [
    "MACOSX_DEPLOYMENT_TARGET = 14.0;",
    "SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor;",
    "SWIFT_APPROACHABLE_CONCURRENCY = YES;",
    "SWIFT_UPCOMING_FEATURE_MEMBER_IMPORT_VISIBILITY = YES;",
    "SWIFT_VERSION = 5.0;"
  ]
  missing = required.reject { |marker| project.include?(marker) }
  abort "CLT runtime smoke project semantics changed: #{missing.join(", ")}" unless missing.empty?
' "${ROOT_DIR}/Chronicle.xcodeproj/project.pbxproj"

prepare_evidence_paths
select_sqlcipher_framework
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/chronicle-clt-runtime-smoke.XXXXXX")"
SOURCE_STAGE="${WORK_DIR}/source"
DEPENDENCY_STAGE="${WORK_DIR}/dependencies"
mkdir -p "$SOURCE_STAGE" "$DEPENDENCY_STAGE"

SOURCE_FINGERPRINT_BEFORE="$(run_timed 900 /usr/bin/ruby "$SOURCE_FINGERPRINT_TOOL" "$ROOT_DIR")"
if [[ -n "$EXPECTED_SOURCE_FINGERPRINT" && "$SOURCE_FINGERPRINT_BEFORE" != "$EXPECTED_SOURCE_FINGERPRINT" ]]; then
  echo "CLT runtime smoke source fingerprint does not match the caller's expected source." >&2
  exit 1
fi
SOURCE_COMMIT="$(git -C "$ROOT_DIR" rev-parse HEAD)"
SOURCE_DIRTY="$(run_timed 900 /usr/bin/ruby "$SOURCE_FINGERPRINT_TOOL" "$ROOT_DIR" --dirty)"
STARTED_AT="$(/usr/bin/ruby -rtime -e 'puts Time.now.utc.iso8601(6)')"
SWIFTC_VERSION="$("$SWIFTC_BIN" --version | /usr/bin/head -n 1)"
CLANG_VERSION="$("$CLANG_BIN" --version | /usr/bin/head -n 1)"
SWIFTC_SHA256="$(/usr/bin/shasum -a 256 "$SWIFTC_BIN" | /usr/bin/awk '{print $1}')"
CLANG_SHA256="$(/usr/bin/shasum -a 256 "$CLANG_BIN" | /usr/bin/awk '{print $1}')"
read -r SQLCIPHER_VERSION SQLCIPHER_REVISION < <(/usr/bin/ruby -rjson -e '
  resolved = JSON.parse(File.binread(ARGV.fetch(0)))
  pins = resolved.fetch("pins", []).select { |pin| pin["identity"] == "sqlcipher.swift" }
  abort "expected exactly one SQLCipher.swift pin" unless pins.length == 1
  version = pins.fetch(0).dig("state", "version")
  revision = pins.fetch(0).dig("state", "revision")
  abort "SQLCipher.swift pin has no exact version" unless version.to_s.match?(/\A\d+\.\d+\.\d+\z/)
  abort "SQLCipher.swift pin has no full revision" unless revision.to_s.match?(/\A[0-9a-f]{40}\z/)
  puts "#{version} #{revision}"
' "${ROOT_DIR}/Chronicle.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved")

SOURCE_MANIFEST="${WORK_DIR}/prepared-sources.json"
CASE_OUTPUT="${WORK_DIR}/runtime-cases.log"
OBSERVED_CASES="${WORK_DIR}/observed-cases.json"
SQLCIPHER_VERSION_OUTPUT="${WORK_DIR}/sqlcipher-version.txt"
COPIED_FRAMEWORK="${DEPENDENCY_STAGE}/SQLCipher.framework"
SQLITE_BINDING_OBJECT="${WORK_DIR}/SQLiteBinding.o"
SMOKE_BINARY="${WORK_DIR}/chronicle-clt-runtime-smoke"
SWIFT_MODULE_CACHE="${WORK_DIR}/module-cache/swift"
CLANG_MODULE_CACHE="${WORK_DIR}/module-cache/clang"
RUNTIME_FIXED_HOME="${WORK_DIR}/runtime-home"
RUNTIME_TEMP="${WORK_DIR}/runtime-temp"
mkdir -p "$SWIFT_MODULE_CACHE" "$CLANG_MODULE_CACHE" "$RUNTIME_FIXED_HOME" "$RUNTIME_TEMP"

verify_prepared_sources() {
  /usr/bin/ruby -rdigest -rjson -rpathname -e '
    manifest_path, stage_path = ARGV
    manifest = JSON.parse(File.binread(manifest_path))
    records = manifest.fetch("source_records")
    paths = manifest.fetch("sources")
    abort "prepared source records do not match source inventory" unless records.map { |record| record.fetch("path") } == paths
    abort "prepared source count mismatch" unless records.length == manifest.fetch("source_count")
    records.each do |record|
      path = Pathname(stage_path).join(record.fetch("path"))
      stat = path.lstat
      abort "prepared source is not a single-link regular file: #{record.fetch("path")}" unless stat.file? && !stat.symlink? && stat.nlink == 1
      bytes = File.open(path, File::RDONLY | File::NOFOLLOW, &:read)
      abort "prepared source size mismatch: #{record.fetch("path")}" unless bytes.bytesize == record.fetch("prepared_size")
      abort "prepared source digest mismatch: #{record.fetch("path")}" unless Digest::SHA256.hexdigest(bytes) == record.fetch("prepared_sha256")
    end
  ' "$SOURCE_MANIFEST" "$SOURCE_STAGE"
}

run_smoke() {
  local prepared_source_count
  local declared_unit_count
  local runtime_status
  local original_sources=()
  local production_sources=()

  echo "CHRONICLE_CLT_RUNTIME_SMOKE semantic_mode=fresh_full_production_module"
  echo "CHRONICLE_CLT_RUNTIME_SMOKE source_fingerprint=${SOURCE_FINGERPRINT_BEFORE}"
  echo "CHRONICLE_CLT_RUNTIME_SMOKE sqlcipher_package_version=${SQLCIPHER_VERSION}"

  while IFS= read -r -d '' source_file; do
    original_sources+=("$source_file")
  done < <(/usr/bin/ruby -e 'Dir[File.join(ARGV.fetch(0), "Chronicle/**/*.swift")].sort.each { |path| STDOUT.write(path, "\0") }' "$ROOT_DIR")
  "$SWIFTC_BIN" -frontend -parse "${original_sources[@]}"

  /usr/bin/ruby "$SOURCE_PREPARER" "$ROOT_DIR" "$SOURCE_STAGE" > "$SOURCE_MANIFEST"
  prepared_source_count="$(/usr/bin/ruby -rjson -e 'puts JSON.parse(File.binread(ARGV.fetch(0))).fetch("source_count")' "$SOURCE_MANIFEST")"
  SOURCE_MANIFEST_SHA256="$(/usr/bin/shasum -a 256 "$SOURCE_MANIFEST" | /usr/bin/awk '{print $1}')"
  verify_prepared_sources
  if [[ "${#original_sources[@]}" != "$prepared_source_count" ]]; then
    echo "Original and prepared production-source inventories differ." >&2
    return 1
  fi
  declared_unit_count="$(/usr/bin/ruby -e '
    puts Dir["ChronicleTests/**/*.swift"].sum { |path| File.read(path).scan(/^\s*func\s+test[A-Za-z0-9_]*\s*\(/).length }
  ' )"
  printf 'CHRONICLE_CLT_RUNTIME_SMOKE production_sources=%s declared_unit_tests=%s\n' \
    "$prepared_source_count" "$declared_unit_count"

  /usr/bin/ditto "$SQLCIPHER_FRAMEWORK" "$COPIED_FRAMEWORK"
  if [[ ! -f "$COPIED_FRAMEWORK/SQLCipher" ||
        ! -f "$COPIED_FRAMEWORK/Headers/sqlite3.h" ||
        ! -f "$COPIED_FRAMEWORK/Modules/module.modulemap" ]]; then
    echo "The copied SQLCipher framework is incomplete." >&2
    return 1
  fi
  SQLCIPHER_ARCHITECTURES="$(/usr/bin/lipo -archs "$COPIED_FRAMEWORK/SQLCipher")"
  case " ${SQLCIPHER_ARCHITECTURES} " in
    *" ${HOST_ARCH} "*) ;;
    *)
      echo "SQLCipher.framework does not contain the host architecture ${HOST_ARCH}: ${SQLCIPHER_ARCHITECTURES}" >&2
      return 1
      ;;
  esac
  if ! /usr/bin/grep -Fq 'sqlite3_key(' "$COPIED_FRAMEWORK/Headers/sqlite3.h"; then
    echo "SQLCipher.framework does not expose sqlite3_key under SQLITE_HAS_CODEC." >&2
    return 1
  fi
  SQLCIPHER_BINARY_SHA256="$(/usr/bin/shasum -a 256 "$COPIED_FRAMEWORK/SQLCipher" | /usr/bin/awk '{print $1}')"
  SQLCIPHER_HEADER_SHA256="$(/usr/bin/shasum -a 256 "$COPIED_FRAMEWORK/Headers/sqlite3.h" | /usr/bin/awk '{print $1}')"
  SQLCIPHER_MODULEMAP_SHA256="$(/usr/bin/shasum -a 256 "$COPIED_FRAMEWORK/Modules/module.modulemap" | /usr/bin/awk '{print $1}')"
  printf 'CHRONICLE_CLT_RUNTIME_SMOKE sqlcipher_sha256=%s architectures=%s\n' \
    "$SQLCIPHER_BINARY_SHA256" "$SQLCIPHER_ARCHITECTURES"

  CLANG_MODULE_CACHE_PATH="$CLANG_MODULE_CACHE" run_timed 900 "$CLANG_BIN" \
    -c "${ROOT_DIR}/Chronicle/Support/SQLiteBinding.m" \
    -o "$SQLITE_BINDING_OBJECT" \
    -target "$TARGET_TRIPLE" \
    -isysroot "$SDK_PATH" \
    -F "$DEPENDENCY_STAGE" \
    -DSQLITE_HAS_CODEC=1 \
    -fmodules \
    -fmodules-cache-path="$CLANG_MODULE_CACHE" \
    -Wall \
    -Wextra \
    -Werror

  while IFS= read -r -d '' source_file; do
    production_sources+=("$source_file")
  done < <(/usr/bin/ruby -rjson -e '
    manifest, stage = ARGV
    JSON.parse(File.binread(manifest)).fetch("sources").each do |relative|
      STDOUT.write(File.join(stage, relative), "\0")
    end
  ' "$SOURCE_MANIFEST" "$SOURCE_STAGE")
  if [[ "${#production_sources[@]}" != "$prepared_source_count" ]]; then
    echo "Prepared production-source inventory changed before compilation." >&2
    return 1
  fi

  CLANG_MODULE_CACHE_PATH="$CLANG_MODULE_CACHE" run_timed 900 "$SWIFTC_BIN" \
    "${production_sources[@]}" \
    "$RUNTIME_HARNESS" \
    "$SQLITE_BINDING_OBJECT" \
    -o "$SMOKE_BINARY" \
    -parse-as-library \
    -target "$TARGET_TRIPLE" \
    -sdk "$SDK_PATH" \
    -module-cache-path "$SWIFT_MODULE_CACHE" \
    -F "$DEPENDENCY_STAGE" \
    -framework SQLCipher \
    -import-objc-header "${ROOT_DIR}/Chronicle/Support/SQLiteBinding.h" \
    -Xcc -DSQLITE_HAS_CODEC=1 \
    -Xcc -fmodules-cache-path="$CLANG_MODULE_CACHE" \
    -swift-version 5 \
    -default-isolation MainActor \
    -enable-bare-slash-regex \
    -enable-upcoming-feature MemberImportVisibility \
    -enable-upcoming-feature DisableOutwardActorInference \
    -enable-upcoming-feature InferSendableFromCaptures \
    -enable-upcoming-feature GlobalActorIsolatedTypesUsability \
    -enable-upcoming-feature InferIsolatedConformances \
    -enable-upcoming-feature NonisolatedNonsendingByDefault \
    -warnings-as-errors \
    -Xlinker -rpath \
    -Xlinker "$DEPENDENCY_STAGE"

  verify_prepared_sources

  set +e
  CFFIXED_USER_HOME="$RUNTIME_FIXED_HOME" \
  TMPDIR="$RUNTIME_TEMP" \
  CHRONICLE_EXPECTED_SQLCIPHER_VERSION="$SQLCIPHER_VERSION" \
    run_timed 60 "$SMOKE_BINARY" | /usr/bin/tee "$CASE_OUTPUT"
  runtime_status=${PIPESTATUS[0]}
  set -e
  if [[ "$runtime_status" -ne 0 ]]; then
    echo "CLT runtime smoke executable failed with status ${runtime_status}." >&2
    return "$runtime_status"
  fi

  /usr/bin/ruby -rjson -e '
    expected_path, output_path, observed_path, version_path = ARGV
    expected = File.readlines(expected_path, chomp: true).reject(&:empty?)
    output = File.binread(output_path)
    observed = output.scan(/^CHRONICLE_CLT_RUNTIME_CASE ([a-z0-9][a-z0-9._-]*) PASS$/).flatten
    abort "runtime case output mismatch: expected #{expected.inspect}, got #{observed.inspect}" unless observed == expected
    versions = output.scan(/^CHRONICLE_CLT_SQLCIPHER_VERSION ([0-9]+[.][0-9]+[.][0-9]+(?: community)?)$/).flatten
    abort "expected exactly one safe SQLCipher runtime version marker" unless versions.length == 1
    File.binwrite(observed_path, JSON.generate(observed))
    File.binwrite(version_path, versions.fetch(0))
  ' "$CASE_MANIFEST" "$CASE_OUTPUT" "$OBSERVED_CASES" "$SQLCIPHER_VERSION_OUTPUT"
  echo "CHRONICLE_CLT_RUNTIME_SMOKE_RESULT passed"
}

cd "$ROOT_DIR"
set +e
run_smoke 2>&1 | /usr/bin/tee "$LOG_STAGING"
smoke_status=${PIPESTATUS[0]}
set -e
FINISHED_AT="$(/usr/bin/ruby -rtime -e 'puts Time.now.utc.iso8601(6)')"
SOURCE_FINGERPRINT_AFTER="$(run_timed 900 /usr/bin/ruby "$SOURCE_FINGERPRINT_TOOL" "$ROOT_DIR")"
if [[ "$SOURCE_FINGERPRINT_AFTER" != "$SOURCE_FINGERPRINT_BEFORE" ]]; then
  printf '%s\n' "CLT runtime smoke rejected: source changed while compilation or runtime cases were executing." | /usr/bin/tee -a "$LOG_STAGING" >&2
  smoke_status=1
fi

finalize_file "$LOG_STAGING" "$LOG_PATH"
LOG_STAGING=""

if [[ -f "$SOURCE_MANIFEST" ]]; then
  PRODUCTION_SOURCE_COUNT="$(/usr/bin/ruby -rjson -e 'puts JSON.parse(File.binread(ARGV.fetch(0))).fetch("source_count")' "$SOURCE_MANIFEST")"
  SOURCE_MANIFEST_SHA256="${SOURCE_MANIFEST_SHA256:-$(/usr/bin/shasum -a 256 "$SOURCE_MANIFEST" | /usr/bin/awk '{print $1}')}"
else
  PRODUCTION_SOURCE_COUNT=0
  SOURCE_MANIFEST_SHA256="$(printf '0%.0s' {1..64})"
fi
UNIT_TEST_COUNT="$(/usr/bin/ruby -e '
  puts Dir["ChronicleTests/**/*.swift"].sum { |path| File.read(path).scan(/^\s*func\s+test[A-Za-z0-9_]*\s*\(/).length }
')"
if [[ -f "$OBSERVED_CASES" ]]; then
  CASES_JSON="$(File="$OBSERVED_CASES" /usr/bin/ruby -rjson -e 'puts JSON.generate(JSON.parse(File.binread(ENV.fetch("File"))))')"
else
  CASES_JSON='[]'
fi
if [[ -f "$SQLCIPHER_VERSION_OUTPUT" ]]; then
  SQLCIPHER_RUNTIME_VERSION="$(<"$SQLCIPHER_VERSION_OUTPUT")"
else
  SQLCIPHER_RUNTIME_VERSION=""
fi
SQLCIPHER_BINARY_SHA256="${SQLCIPHER_BINARY_SHA256:-$(/usr/bin/shasum -a 256 "$SQLCIPHER_FRAMEWORK/SQLCipher" | /usr/bin/awk '{print $1}')}"
SQLCIPHER_HEADER_SHA256="${SQLCIPHER_HEADER_SHA256:-$(/usr/bin/shasum -a 256 "$SQLCIPHER_FRAMEWORK/Headers/sqlite3.h" | /usr/bin/awk '{print $1}')}"
SQLCIPHER_MODULEMAP_SHA256="${SQLCIPHER_MODULEMAP_SHA256:-$(/usr/bin/shasum -a 256 "$SQLCIPHER_FRAMEWORK/Modules/module.modulemap" | /usr/bin/awk '{print $1}')}"
SQLCIPHER_ARCHITECTURES="${SQLCIPHER_ARCHITECTURES:-$(/usr/bin/lipo -archs "$SQLCIPHER_FRAMEWORK/SQLCipher")}"

CLT_RECEIPT_EXIT_CODE="$smoke_status" \
CLT_RECEIPT_STARTED_AT="$STARTED_AT" \
CLT_RECEIPT_FINISHED_AT="$FINISHED_AT" \
CLT_RECEIPT_SOURCE_BEFORE="$SOURCE_FINGERPRINT_BEFORE" \
CLT_RECEIPT_SOURCE_AFTER="$SOURCE_FINGERPRINT_AFTER" \
CLT_RECEIPT_SOURCE_COMMIT="$SOURCE_COMMIT" \
CLT_RECEIPT_SOURCE_DIRTY="$SOURCE_DIRTY" \
CLT_RECEIPT_SOURCE_MANIFEST_SHA256="$SOURCE_MANIFEST_SHA256" \
CLT_RECEIPT_PRODUCTION_COUNT="$PRODUCTION_SOURCE_COUNT" \
CLT_RECEIPT_UNIT_COUNT="$UNIT_TEST_COUNT" \
CLT_RECEIPT_CASES_JSON="$CASES_JSON" \
CLT_RECEIPT_SQLCIPHER_VERSION="$SQLCIPHER_VERSION" \
CLT_RECEIPT_SQLCIPHER_REVISION="$SQLCIPHER_REVISION" \
CLT_RECEIPT_SQLCIPHER_SHA256="$SQLCIPHER_BINARY_SHA256" \
CLT_RECEIPT_SQLCIPHER_HEADER_SHA256="$SQLCIPHER_HEADER_SHA256" \
CLT_RECEIPT_SQLCIPHER_MODULEMAP_SHA256="$SQLCIPHER_MODULEMAP_SHA256" \
CLT_RECEIPT_SQLCIPHER_RUNTIME_VERSION="$SQLCIPHER_RUNTIME_VERSION" \
CLT_RECEIPT_SQLCIPHER_ARCHITECTURES="$SQLCIPHER_ARCHITECTURES" \
CLT_RECEIPT_SWIFTC_VERSION="$SWIFTC_VERSION" \
CLT_RECEIPT_CLANG_VERSION="$CLANG_VERSION" \
CLT_RECEIPT_SWIFTC_PATH="$SWIFTC_BIN" \
CLT_RECEIPT_CLANG_PATH="$CLANG_BIN" \
CLT_RECEIPT_SWIFTC_SHA256="$SWIFTC_SHA256" \
CLT_RECEIPT_CLANG_SHA256="$CLANG_SHA256" \
CLT_RECEIPT_SDK_PATH="$SDK_PATH" \
CLT_RECEIPT_HOST_ARCH="$HOST_ARCH" \
CLT_RECEIPT_TARGET_TRIPLE="$TARGET_TRIPLE" \
CLT_RECEIPT_LOG_PATH="$LOG_PATH" \
CLT_RECEIPT_STAGING="$RECEIPT_STAGING" \
  /usr/bin/ruby -rdigest -rjson -e '
    log_path = ENV.fetch("CLT_RECEIPT_LOG_PATH")
    log_bytes = File.binread(log_path)
    cases = JSON.parse(ENV.fetch("CLT_RECEIPT_CASES_JSON"))
    receipt = {
      "schema_version" => 1,
      "receipt_type" => "chronicle_clt_runtime_smoke_execution",
      "command" => {
        "runner" => "script/run_clt_runtime_smoke.sh",
        "semantic_mode" => "fresh_full_production_module",
        "runtime_harness" => "script/support/clt_runtime_smoke_main.swift",
        "isolated_runtime_environment" => true
      },
      "compiler" => {
        "configuration" => "release_conditions_clt_supplement",
        "target" => ENV.fetch("CLT_RECEIPT_TARGET_TRIPLE"),
        "swift_language_version" => "5",
        "fresh_module_cache" => true,
        "swift_semantic_flags" => [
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
      },
      "result" => {
        "exit_code" => Integer(ENV.fetch("CLT_RECEIPT_EXIT_CODE"), 10),
        "started_at" => ENV.fetch("CLT_RECEIPT_STARTED_AT"),
        "finished_at" => ENV.fetch("CLT_RECEIPT_FINISHED_AT")
      },
      "source" => {
        "fingerprint_schema" => "chronicle-release-source-fingerprint-v1",
        "before" => ENV.fetch("CLT_RECEIPT_SOURCE_BEFORE"),
        "after" => ENV.fetch("CLT_RECEIPT_SOURCE_AFTER"),
        "commit" => ENV.fetch("CLT_RECEIPT_SOURCE_COMMIT"),
        "dirty" => ENV.fetch("CLT_RECEIPT_SOURCE_DIRTY") == "true",
        "prepared_manifest_sha256" => ENV.fetch("CLT_RECEIPT_SOURCE_MANIFEST_SHA256")
      },
      "inventory" => {
        "production_original_sources_parsed" => Integer(ENV.fetch("CLT_RECEIPT_PRODUCTION_COUNT"), 10),
        "production_swift_sources" => Integer(ENV.fetch("CLT_RECEIPT_PRODUCTION_COUNT"), 10),
        "objective_c_implementations_compiled" => 1,
        "sqlite_bridging_header_bound" => true,
        "declared_unit_test_methods" => Integer(ENV.fetch("CLT_RECEIPT_UNIT_COUNT"), 10),
        "typechecked_unit_test_methods" => 0,
        "executed_unit_test_methods" => 0,
        "runtime_case_count" => cases.length
      },
      "dependency" => {
        "package_identity" => "sqlcipher.swift",
        "package_version" => ENV.fetch("CLT_RECEIPT_SQLCIPHER_VERSION"),
        "package_revision" => ENV.fetch("CLT_RECEIPT_SQLCIPHER_REVISION"),
        "framework_binary_sha256" => ENV.fetch("CLT_RECEIPT_SQLCIPHER_SHA256"),
        "framework_header_sha256" => ENV.fetch("CLT_RECEIPT_SQLCIPHER_HEADER_SHA256"),
        "framework_modulemap_sha256" => ENV.fetch("CLT_RECEIPT_SQLCIPHER_MODULEMAP_SHA256"),
        "runtime_cipher_version" => ENV.fetch("CLT_RECEIPT_SQLCIPHER_RUNTIME_VERSION"),
        "runtime_cipher_version_verified" => Integer(ENV.fetch("CLT_RECEIPT_EXIT_CODE"), 10).zero?,
        "framework_architectures" => ENV.fetch("CLT_RECEIPT_SQLCIPHER_ARCHITECTURES").split
      },
      "toolchain" => {
        "swiftc_version" => ENV.fetch("CLT_RECEIPT_SWIFTC_VERSION"),
        "clang_version" => ENV.fetch("CLT_RECEIPT_CLANG_VERSION"),
        "swiftc_path" => ENV.fetch("CLT_RECEIPT_SWIFTC_PATH"),
        "clang_path" => ENV.fetch("CLT_RECEIPT_CLANG_PATH"),
        "swiftc_sha256" => ENV.fetch("CLT_RECEIPT_SWIFTC_SHA256"),
        "clang_sha256" => ENV.fetch("CLT_RECEIPT_CLANG_SHA256"),
        "sdk_path" => ENV.fetch("CLT_RECEIPT_SDK_PATH"),
        "host_arch" => ENV.fetch("CLT_RECEIPT_HOST_ARCH")
      },
      "cases" => cases,
      "log" => {
        "name" => File.basename(log_path),
        "size" => log_bytes.bytesize,
        "sha256" => Digest::SHA256.hexdigest(log_bytes)
      }
    }
    path = ENV.fetch("CLT_RECEIPT_STAGING")
    File.binwrite(path, JSON.pretty_generate(receipt) << "\n")
  '

finalize_file "$RECEIPT_STAGING" "$RECEIPT_PATH"
RECEIPT_STAGING=""

if [[ "$smoke_status" -eq 0 ]]; then
  run_timed 900 /usr/bin/ruby "$RECEIPT_VERIFIER" \
    "$ROOT_DIR" \
    "$RECEIPT_PATH" \
    "$LOG_PATH" \
    "$SOURCE_FINGERPRINT_BEFORE"
  echo "CLT runtime smoke passed."
  echo "Log: ${LOG_PATH}"
  echo "Receipt: ${RECEIPT_PATH}"
else
  echo "CLT runtime smoke failed with status ${smoke_status}." >&2
  echo "Log: ${LOG_PATH}" >&2
  echo "Receipt: ${RECEIPT_PATH}" >&2
  exit "$smoke_status"
fi
