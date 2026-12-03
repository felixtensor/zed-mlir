#!/usr/bin/env bash
set -euo pipefail

# Smoke-test languages/*/*.scm against the exact grammar commits in extension.toml.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
EXTENSION_TOML="$REPO_ROOT/extension.toml"

USE_LOCAL_GRAMMARS=0
ALLOW_LOCAL_DRIFT=0
TIMEOUT_SECS=5

usage() {
  cat <<'EOF'
Usage: scripts/check-queries.sh [OPTIONS]

Validate all Tree-sitter queries under languages/*/*.scm against the exact
grammar commits pinned in extension.toml.

Options:
  --use-local-grammars   Reuse local grammars/<name> checkouts instead of fetching
                         (requires clean local HEAD matching the pinned SHA)
  --allow-local-drift    With --use-local-grammars, warn instead of failing on
                         HEAD SHA mismatch or uncommitted local changes
  --timeout SECONDS      Per-query timeout in seconds (default: 5)
  -h, --help             Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --use-local-grammars)
      USE_LOCAL_GRAMMARS=1
      shift
      ;;
    --allow-local-drift)
      ALLOW_LOCAL_DRIFT=1
      shift
      ;;
    --timeout)
      if [[ $# -lt 2 ]] || ! [[ "$2" =~ ^[1-9][0-9]*$ ]]; then
        echo "Error: --timeout requires a positive integer number of seconds" >&2
        exit 2
      fi
      TIMEOUT_SECS="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Error: unknown option '$1'" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [[ "$ALLOW_LOCAL_DRIFT" -eq 1 && "$USE_LOCAL_GRAMMARS" -eq 0 ]]; then
  echo "Error: --allow-local-drift requires --use-local-grammars" >&2
  exit 2
fi

for cmd in git python3 tree-sitter; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Error: required tool '$cmd' not found in PATH" >&2
    exit 1
  fi
done

if [[ ! -f "$EXTENSION_TOML" ]]; then
  echo "Error: $EXTENSION_TOML not found" >&2
  exit 1
fi

run_with_timeout() {
  local secs="$1"
  shift
  if command -v timeout >/dev/null 2>&1; then
    timeout "${secs}s" "$@"
  elif command -v gtimeout >/dev/null 2>&1; then
    gtimeout "${secs}s" "$@"
  else
    python3 - "$secs" "$@" <<'PY'
import subprocess, sys
secs = int(sys.argv[1])
try:
    proc = subprocess.run(sys.argv[2:], timeout=secs)
    sys.exit(proc.returncode)
except subprocess.TimeoutExpired:
    sys.exit(124)
PY
  fi
}

fixtures_for_grammar() {
  case "$1" in
    mlir)
      printf '%s\n' \
        "examples/LLVMIR/nvvm-mma-sp-ordered.mlir" \
        "examples/LLVMIR/bytecode.mlir" \
        "examples/NVGPU/canonicalization.mlir"
      ;;
    pdll)
      printf '%s\n' \
        "examples/mlir-pdll/CodeGen/CPP/general.pdll" \
        "examples/mlir-pdll/Parser/pattern.pdll"
      ;;
    tablegen)
      printf '%s\n' \
        "examples/mlir/IR/BuiltinOps.td" \
        "examples/mlir/IR/OpAsmInterface.td"
      ;;
    *)
      echo "Error: no representative fixtures configured for grammar '$1'" >&2
      return 1
      ;;
  esac
}

parse_grammar_pins() {
  python3 - "$EXTENSION_TOML" <<'PY'
import re, sys

path = sys.argv[1]
grammars = {}
current = None
kv_re = re.compile(r"""^([A-Za-z0-9_-]+)\s*=\s*(?:"([^"]+)"|'([^']+)')$""")
sha_re = re.compile(r"^[0-9a-fA-F]{40}$")

with open(path, "r", encoding="utf-8") as fh:
    for raw_line in fh:
        line = raw_line.split("#", 1)[0].strip()
        if not line:
            continue
        m = re.match(r"^\[grammars\.([A-Za-z0-9_-]+)\]$", line)
        if m:
            current = m.group(1)
            if current in grammars:
                sys.exit(f"Error: duplicate [grammars.{current}] section in extension.toml")
            grammars[current] = {}
            continue
        if line.startswith("["):
            current = None
            continue
        if current is not None:
            kv = kv_re.match(line)
            if kv:
                grammars[current][kv.group(1)] = kv.group(2) if kv.group(2) is not None else kv.group(3)

if not grammars:
    sys.exit("Error: no [grammars.*] entries found in extension.toml")

rows = []
for name, info in grammars.items():
    repo = info.get("repository")
    commit = info.get("commit")
    if not repo or not commit:
        sys.exit(f"Error: grammar '{name}' in extension.toml is missing repository or commit")
    if not sha_re.match(commit):
        sys.exit(
            f"Error: grammar '{name}' commit '{commit}' in extension.toml must be a full 40-char hex SHA"
        )
    rows.append(f"{name}\t{repo}\t{commit}")

for row in rows:
    print(row)
PY
}

parse_language_configs() {
  python3 - "$REPO_ROOT" <<'PY'
import glob, os, re, sys

repo_root = sys.argv[1]
lang_dirs = sorted(
    d for d in glob.glob(os.path.join(repo_root, "languages", "*"))
    if os.path.isdir(d)
)
if not lang_dirs:
    sys.exit("Error: no language directories found under languages/")

grammar_re = re.compile(r"""^grammar\s*=\s*(?:"([^"]+)"|'([^']+)')$""")
rows = []
for lang_dir in lang_dirs:
    dir_name = os.path.basename(lang_dir)
    cfg = os.path.join(lang_dir, "config.toml")
    if not os.path.isfile(cfg):
        sys.exit(f"Error: missing config.toml in languages/{dir_name}")
    grammar = None
    with open(cfg, "r", encoding="utf-8") as fh:
        for raw_line in fh:
            line = raw_line.split("#", 1)[0].strip()
            if not line:
                continue
            if line.startswith("["):
                break
            m = grammar_re.match(line)
            if m:
                grammar = m.group(1) if m.group(1) is not None else m.group(2)
                break
    if not grammar:
        sys.exit(f"Error: missing top-level `grammar` field in languages/{dir_name}/config.toml")
    rows.append(f"{dir_name}\t{grammar}")

for row in rows:
    print(row)
PY
}

validate_query_captures() {
  local rel_query="$1"
  local query_file="$2"
  local out_file="$3"

  python3 - "$rel_query" "$query_file" "$out_file" <<'PY'
import os, re, sys

rel_query, query_file, out_file = sys.argv[1], sys.argv[2], sys.argv[3]
kind = os.path.basename(query_file)

TEXTOBJECT_AROUND = {"function.around", "class.around", "comment.around"}
TEXTOBJECT_INSIDE = {"function.inside", "class.inside", "comment.inside"}

pattern_re = re.compile(r"^\s*pattern:\s*(\d+)\s*$")
capture_re = re.compile(r"^\s*capture:\s*(?:\d+\s*-\s*)?([^,\s]+)")
set_lang_re = re.compile(
    r"""\(\s*#set!\s+(?:injection\.language|"injection\.language")\s+"[^"]+"\s*\)"""
)


def split_top_level_patterns(source: str):
    patterns = []
    buf = []
    depth = 0
    i, n = 0, len(source)
    while i < n:
        ch = source[i]
        if ch == ";":
            while i < n and source[i] != "\n":
                i += 1
            continue
        if ch == '"':
            start = i
            i += 1
            while i < n:
                if source[i] == "\\":
                    i += 2
                    continue
                if source[i] == '"':
                    i += 1
                    break
                i += 1
            tok = source[start:i]
            if depth > 0:
                buf.append(tok)
            else:
                patterns.append(tok)
            continue
        if ch in "([":
            depth += 1
            buf.append(ch)
            i += 1
            continue
        if ch in ")]":
            depth -= 1
            buf.append(ch)
            i += 1
            if depth == 0:
                patterns.append("".join(buf))
                buf = []
            continue
        if depth > 0:
            buf.append(ch)
            i += 1
            continue
        # Skip top-level capture names (e.g. `@_audit`) so their `_` is not read as a wildcard.
        if ch == "@":
            i += 1
            while i < n and (source[i].isalnum() or source[i] in "_.-"):
                i += 1
            continue
        if ch == "_" and (i + 1 == n or not (source[i + 1].isalnum() or source[i + 1] in "_.-")):
            patterns.append("_")
        i += 1
    return patterns


matches = []
current = None
all_captures = []

with open(out_file, "r", encoding="utf-8") as fh:
    for line in fh:
        pm = pattern_re.match(line)
        if pm:
            current = (int(pm.group(1)), set())
            matches.append(current)
            continue
        cm = capture_re.match(line)
        if cm:
            name = cm.group(1)
            all_captures.append(name)
            if current is None:
                current = (-1, set())
                matches.append(current)
            current[1].add(name)

seen = set(all_captures)
non_private = [c for c in all_captures if not c.startswith("_")]


def fail(reason: str):
    seen_str = ", ".join(sorted(seen)) if seen else "<none>"
    print(f"FAIL: {rel_query}: {reason} (saw captures: {seen_str})", file=sys.stderr)
    sys.exit(1)


if not all_captures:
    fail("produced 0 captures on representative fixtures")

if kind == "brackets.scm":
    if not any({"open", "close"}.issubset(caps) for _, caps in matches):
        fail("no match produced both '@open' and '@close'")
elif kind == "highlights.scm":
    if not non_private:
        fail("produced only private '@_...' captures, no highlight captures")
elif kind == "indents.scm":
    if "indent" not in seen:
        fail("missing required '@indent' capture")
elif kind == "injections.scm":
    with open(query_file, "r", encoding="utf-8") as qf:
        top_patterns = split_top_level_patterns(qf.read())
    content_matches = [(idx, caps) for idx, caps in matches if "injection.content" in caps]
    if not content_matches:
        fail("missing required '@injection.content' capture")
    has_lang = any(
        "injection.language" in caps
        or (0 <= idx < len(top_patterns) and set_lang_re.search(top_patterns[idx]))
        for idx, caps in content_matches
    )
    if not has_lang:
        fail("no '@injection.content' match also provides 'injection.language'")
elif kind == "outline.scm":
    if not any({"item", "name"}.issubset(caps) for _, caps in matches):
        fail("no match produced both '@item' and '@name'")
elif kind == "overrides.scm":
    if not ({"comment", "comment.inclusive"} & seen):
        fail("missing required comment scope capture ('@comment' or '@comment.inclusive')")
    if "string" not in seen:
        fail("missing required '@string' scope capture")
elif kind == "textobjects.scm":
    if not (TEXTOBJECT_AROUND & seen):
        fail("missing required '*.around' textobject capture")
    if not (TEXTOBJECT_INSIDE & seen):
        fail("missing required '*.inside' textobject capture")
else:
    if not non_private:
        fail("produced only private '@_...' captures")

print(len(all_captures))
PY
}

check_capture_whitelists() {
  python3 - "$REPO_ROOT" <<'PY'
import glob, os, sys

repo_root = sys.argv[1]

# https://zed.dev/docs/extensions/languages#syntax-highlighting
OFFICIAL_HIGHLIGHT_CAPTURES = {
    "attribute", "boolean", "comment", "comment.doc", "constant", "constant.builtin",
    "constructor", "embedded", "emphasis", "emphasis.strong", "enum", "function",
    "hint", "keyword", "label", "link_text", "link_uri", "number", "operator",
    "predictive", "preproc", "primary", "property", "punctuation",
    "punctuation.bracket", "punctuation.delimiter", "punctuation.list_marker",
    "punctuation.special", "string", "string.escape", "string.regex",
    "string.special", "string.special.symbol", "tag", "tag.doctype", "text.literal",
    "title", "type", "type.builtin", "variable", "variable.parameter",
    "variable.special", "variant",
}

OFFICIAL_TEXTOBJECT_CAPTURES = {
    "class.around", "class.inside", "comment.around", "comment.inside",
    "function.around", "function.inside",
}


def extract_captures(source: str):
    captures = []
    i, n, line = 0, len(source), 1
    while i < n:
        ch = source[i]
        if ch == "\n":
            line += 1
            i += 1
        elif ch == ";":
            while i < n and source[i] != "\n":
                i += 1
        elif ch == '"':
            i += 1
            while i < n:
                c = source[i]
                if c == "\\":
                    if i + 1 < n and source[i + 1] == "\n":
                        line += 1
                    i += 2
                    continue
                if c == "\n":
                    line += 1
                if c == '"':
                    i += 1
                    break
                i += 1
        elif ch == "@":
            start = i + 1
            j = start
            while j < n and (source[j].isalnum() or source[j] in "_.-"):
                j += 1
            if j > start:
                captures.append((line, source[start:j]))
            i = j
        else:
            i += 1
    return captures


errors = 0


def validate_files(pattern: str, allowed: set, label: str):
    global errors
    files = sorted(glob.glob(os.path.join(repo_root, pattern)))
    if not files:
        print(f"FAIL: no files matched {pattern}", file=sys.stderr)
        errors += 1
        return
    for path in files:
        rel = os.path.relpath(path, repo_root)
        with open(path, "r", encoding="utf-8") as fh:
            src = fh.read()
        used = set()
        bad = []
        for lineno, name in extract_captures(src):
            if name.startswith("_"):
                continue
            used.add(name)
            if name not in allowed:
                bad.append((lineno, name))
        if bad:
            for lineno, name in bad:
                print(
                    f"FAIL: {rel}:{lineno}: unsupported {label} capture '@{name}'",
                    file=sys.stderr,
                )
            errors += 1
        else:
            print(f"  OK   {rel} ({len(used)} official {label} captures)")


print("==> Validating Zed capture whitelists")
validate_files("languages/*/highlights.scm", OFFICIAL_HIGHLIGHT_CAPTURES, "highlight")
validate_files("languages/*/textobjects.scm", OFFICIAL_TEXTOBJECT_CAPTURES, "textobject")

sys.exit(1 if errors else 0)
PY
}

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
mkdir -p "$WORK_DIR/grammars" "$WORK_DIR/lib" "$WORK_DIR/fixtures"

case "$(uname -s)" in
  Darwin) LIB_EXT="dylib" ;;
  *)      LIB_EXT="so" ;;
esac

echo "Using $(tree-sitter --version) (per-query timeout: ${TIMEOUT_SECS}s)"

# Eagerly evaluate manifest parsers so non-zero exits are never hidden by redirection.
GRAMMAR_PINS="$(parse_grammar_pins)"
LANGUAGE_CONFIGS="$(parse_language_configs)"

FAILURES=0
TOTAL_QUERIES=0
PINNED_GRAMMARS=()

while IFS=$'\t' read -r grammar repo commit; do
  PINNED_GRAMMARS+=("$grammar")
  echo "==> Preparing grammar: $grammar (${commit:0:12})"

  if [[ "$USE_LOCAL_GRAMMARS" -eq 1 ]]; then
    grammar_dir="$REPO_ROOT/grammars/$grammar"
    if [[ ! -d "$grammar_dir" ]]; then
      echo "FAIL: local grammar directory not found: $grammar_dir" >&2
      FAILURES=$((FAILURES + 1))
      continue
    fi
    if ! local_head="$(git -C "$grammar_dir" rev-parse --verify HEAD 2>/dev/null)"; then
      echo "FAIL: local grammars/$grammar is not a valid git checkout" >&2
      FAILURES=$((FAILURES + 1))
      continue
    fi
    if [[ "$local_head" != "$commit" ]]; then
      if [[ "$ALLOW_LOCAL_DRIFT" -eq 1 ]]; then
        echo "  WARN local grammars/$grammar HEAD (${local_head:0:12}) differs from extension.toml (${commit:0:12})" >&2
      else
        echo "FAIL: local grammars/$grammar HEAD (${local_head:0:12}) differs from extension.toml (${commit:0:12}); pass --allow-local-drift to test unpinned local checkouts" >&2
        FAILURES=$((FAILURES + 1))
        continue
      fi
    fi
    if [[ -n "$(git -C "$grammar_dir" status --porcelain --untracked-files=no)" ]]; then
      if [[ "$ALLOW_LOCAL_DRIFT" -eq 1 ]]; then
        echo "  WARN local grammars/$grammar has uncommitted changes" >&2
      else
        echo "FAIL: local grammars/$grammar has uncommitted changes; pass --allow-local-drift to test dirty local checkouts" >&2
        FAILURES=$((FAILURES + 1))
        continue
      fi
    fi
  else
    grammar_dir="$WORK_DIR/grammars/$grammar"
    git init -q "$grammar_dir"
    git -C "$grammar_dir" fetch --depth 1 -q "$repo" "$commit"
    git -C "$grammar_dir" checkout -q FETCH_HEAD
  fi

  lib_path="$WORK_DIR/lib/${grammar}.${LIB_EXT}"
  tree-sitter build -o "$lib_path" "$grammar_dir"

  if ! rel_fixtures_raw="$(fixtures_for_grammar "$grammar")"; then
    FAILURES=$((FAILURES + 1))
    continue
  fi

  fixtures=()
  fixtures_list_file="$WORK_DIR/fixtures/${grammar}.list"
  : > "$fixtures_list_file"
  missing_fixture=0
  while IFS= read -r rel_fixture; do
    fixture_path="$grammar_dir/$rel_fixture"
    if [[ ! -f "$fixture_path" ]]; then
      echo "FAIL: representative fixture missing for $grammar: $rel_fixture" >&2
      missing_fixture=1
      break
    fi
    fixtures+=("$fixture_path")
    printf '%s\n' "$fixture_path" >> "$fixtures_list_file"
  done <<< "$rel_fixtures_raw"

  if [[ "$missing_fixture" -ne 0 ]]; then
    FAILURES=$((FAILURES + 1))
    continue
  fi

  if ! run_with_timeout "$TIMEOUT_SECS" tree-sitter parse -q -l "$lib_path" --lang-name "$grammar" "${fixtures[@]}"; then
    echo "FAIL: representative fixtures failed to parse cleanly for $grammar" >&2
    FAILURES=$((FAILURES + 1))
    continue
  fi
  echo "  OK   parsed ${#fixtures[@]} representative fixture(s) with 0 errors"
done <<< "$GRAMMAR_PINS"

REFERENCED_GRAMMARS=()

while IFS=$'\t' read -r lang_dir grammar; do
  REFERENCED_GRAMMARS+=("$grammar")
  echo "==> Checking queries: languages/$lang_dir (grammar = $grammar)"

  pinned_found=0
  for pinned in "${PINNED_GRAMMARS[@]}"; do
    if [[ "$pinned" == "$grammar" ]]; then
      pinned_found=1
      break
    fi
  done
  if [[ "$pinned_found" -eq 0 ]]; then
    echo "FAIL: languages/$lang_dir/config.toml declares grammar '$grammar', which is not in extension.toml" >&2
    FAILURES=$((FAILURES + 1))
    continue
  fi

  lib_path="$WORK_DIR/lib/${grammar}.${LIB_EXT}"
  fixtures_list_file="$WORK_DIR/fixtures/${grammar}.list"
  if [[ ! -f "$lib_path" || ! -f "$fixtures_list_file" ]]; then
    echo "FAIL: skipping languages/$lang_dir because grammar '$grammar' failed preparation" >&2
    FAILURES=$((FAILURES + 1))
    continue
  fi

  fixtures=()
  while IFS= read -r fixture_path; do
    fixtures+=("$fixture_path")
  done < "$fixtures_list_file"

  shopt -s nullglob
  queries=("$REPO_ROOT/languages/$lang_dir"/*.scm)
  shopt -u nullglob

  if [[ ${#queries[@]} -eq 0 ]]; then
    echo "FAIL: no query files found under languages/$lang_dir/" >&2
    FAILURES=$((FAILURES + 1))
    continue
  fi

  for query_file in "${queries[@]}"; do
    TOTAL_QUERIES=$((TOTAL_QUERIES + 1))
    rel_query="${query_file#"$REPO_ROOT"/}"
    out_file="$WORK_DIR/query.out"
    err_file="$WORK_DIR/query.err"

    rc=0
    run_with_timeout "$TIMEOUT_SECS" \
      tree-sitter query -l "$lib_path" --lang-name "$grammar" "$query_file" "${fixtures[@]}" \
      >"$out_file" 2>"$err_file" || rc=$?

    if [[ $rc -eq 124 ]]; then
      echo "FAIL: $rel_query timed out after ${TIMEOUT_SECS}s (possible query compilation stall)" >&2
      FAILURES=$((FAILURES + 1))
      continue
    elif [[ $rc -ne 0 ]]; then
      echo "FAIL: $rel_query failed (exit $rc)" >&2
      cat "$err_file" >&2
      FAILURES=$((FAILURES + 1))
      continue
    fi

    if ! capture_count="$(validate_query_captures "$rel_query" "$query_file" "$out_file")"; then
      FAILURES=$((FAILURES + 1))
      continue
    fi

    echo "  OK   $rel_query ($capture_count captures)"
  done
done <<< "$LANGUAGE_CONFIGS"

for pinned in "${PINNED_GRAMMARS[@]}"; do
  used=0
  for ref in "${REFERENCED_GRAMMARS[@]}"; do
    if [[ "$ref" == "$pinned" ]]; then
      used=1
      break
    fi
  done
  if [[ "$used" -eq 0 ]]; then
    echo "FAIL: [grammars.$pinned] in extension.toml is not referenced by any languages/*/config.toml" >&2
    FAILURES=$((FAILURES + 1))
  fi
done

if ! check_capture_whitelists; then
  FAILURES=$((FAILURES + 1))
fi

if [[ "$FAILURES" -ne 0 ]]; then
  echo "Query validation failed with $FAILURES error(s) across $TOTAL_QUERIES queries." >&2
  exit 1
fi

echo "All $TOTAL_QUERIES queries and capture whitelists passed."
