;; ---------------------------------------------------------------------------
;; TableGen syntax highlighting
;;
;; Zed's tree-sitter highlighter uses last-match-wins: when two rules overlap,
;; the one that appears later in the file wins. The `(identifier) @variable`
;; fallback and the UPPER_CASE heuristic are therefore placed BEFORE every
;; context-specific identifier rule that needs to override them.
;; ---------------------------------------------------------------------------

;; Comments
(line_comment) @comment
(block_comment) @comment

;; Preprocessor
[
  "#define"
  "#ifdef"
  "#ifndef"
  "#else"
  "#endif"
] @preproc

(macro_name) @constant

;; Include directive
"include" @keyword

;; Keywords
[
  "assert"
  "class"
  "multiclass"
  "field"
  "let"
  "def"
  "defm"
  "defset"
  "deftype"
  "defvar"
  "dump"
  "foreach"
  "if"
  "else"
  "then"
  "in"
] @keyword

(let_mode) @keyword

;; Identifier fallback — keep BEFORE the specific identifier rules below.
(identifier) @variable

;; Broad heuristic — keep before context-specific and definition-name rules so
;; those later captures can override UPPER_CASE identifiers in semantic slots.
((identifier) @type
  (#match? @type "^_*[A-Z][A-Z0-9_]+$"))

;; Variable substitution (`$foo` / `$0` inside code_literal, `$bare` in DAG).
;; Capturing the strictly narrower `"$"` and `substitution_name` children of
;; `variable_substitution` keeps `@variable.special` layered above injected C++
;; `(identifier)` captures (which span the full `$foo` token) in Zed's
;; highlight stack while preserving identical coloring in non-injected blocks.
(variable_substitution
  "$" @variable.special
  name: (substitution_name) @variable.special)
(variable_name) @variable.special

;; Template parameters and foreach iteration variables
(template_parameter name: (identifier) @variable.parameter)
(foreach_statement variable: (identifier) @variable.parameter)

;; Member access, record fields, let target fields, and named arguments
(value_suffix_dot field: (identifier) @property)
(field_declaration name: (identifier) @property)
(let_assignment name: (identifier) @property)
(let_item name: (identifier) @property)
(named_argument name: (identifier) @property)

;; Local variable bindings — keep AFTER UPPER_CASE heuristic so `defvar FOO`
;; stays `@variable` while RHS references are untouched.
(defvar_statement name: (identifier) @variable)

;; Types
(type name: (identifier) @type)

[
  "bit"
  "bits"
  "int"
  "string"
  "dag"
  "code"
  "list"
] @type.builtin

;; Definition names — parser-aligned highlight groups.
;; `object_name` accepts paste expressions (`def NAME#"x"`), suffixed values
;; (`def Rec.name`), string literals (`def "literal"`), and anonymous defs
;; (`def : Parent`). Anchoring `. (identifier) .` highlights only the bare
;; single-identifier form; other forms keep their expression highlighting.
(class_definition name: (identifier) @type)
(def_definition name: (object_name . (identifier) @constant .))
(multiclass_definition name: (identifier) @function)
(defm_definition name: (object_name . (identifier) @constant .))
(defset_definition name: (identifier) @constant)
(deftype_definition name: (identifier) @type)

;; Parent class references
(parent_class name: (identifier) @type)

;; Anonymous records
(anonymous_record name: (identifier) @type)

;; Bang operators / built-in functions.
;; `!cond` (`cond_operator_call`) and `!switch` (`switch_operator_call`) live
;; in their own grammar nodes instead of the flat `bang_operator` choice, so
;; they need explicit anonymous-token rules to receive the same highlight.
(bang_operator) @function
"!cond" @function
"!switch" @function

;; Operators
[
  "="
  "#"
  "-"
  "..."
] @operator

;; Brackets
[
  "("
  ")"
  "["
  "]"
  "{"
  "}"
  "<"
  ">"
] @punctuation.bracket

;; Delimiters
[
  ","
  ":"
  ";"
  "."
] @punctuation.delimiter

;; Literals
(string_literal) @string
(escape_sequence) @string.escape
;; Capture the whole `code_literal` (rather than individual `code_chunk`
;; siblings) so the outer `@string` layer starts once at `[{` before any
;; injected C++ capture; otherwise a `code_chunk` resuming after `$var` inside
;; a C++ comment would sort after the comment start and override its tail.
(code_literal) @string
(integer_literal) @number
(boolean_literal) @boolean
(unset_value) @constant.builtin

;; ---------------------------------------------------------------------------
;; MLIR dialect-flavor predicates
;;
;; Dialect identification lives in the queries rather than the grammar, so the
;; TableGen parser stays dialect-agnostic and these ODS heuristics can change
;; without a parser release. The alternation string below cannot be wrapped
;; and is the one place this file exceeds 80 columns.
;;
;; Upstream's `@property.builtin` overrides for common ODS fields flatten into
;; `@property` here because Zed's official capture table has no
;; `@property.builtin` and `field_declaration`, `let_assignment`, and `let_item`
;; already capture their target field as `@property`.
;; ---------------------------------------------------------------------------

;; Common MLIR ODS base classes
(parent_class name: (identifier) @type.builtin
  (#match? @type.builtin
    "^(Op|Pattern|Pat|Intrinsic|Attr|AttrDef|TypeDef|Dialect|Interface|OpInterface|AttrInterface|TypeInterface|Constraint|Pred|Property)$"))

;; ODS def names that follow the "Op" / "Type" / "Attr" suffix convention
(def_definition name: (object_name . (identifier) @type .)
  (#match? @type
    "Op$|Type$|Attr$"))
