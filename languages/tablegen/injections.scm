;; ---------------------------------------------------------------------------
;; TableGen language injections
;;
;; TableGen `[{ ... }]` code blocks are injected as C++ — but ONLY when the
;; enclosing context is unambiguously C++ source, not arbitrary prose or DSL
;; text. Editors should provide tree-sitter-cpp as a sibling parser.
;;
;; Per the LLVM TableGen ProgRef, `code` is an alias for `string`; on the
;; parser side they produce indistinguishable values. The cases below
;; therefore key on different signals and cannot be collapsed:
;;   Case 1 — declared type is literally `code`, so any [{ ... }] is C++.
;;   Case 2 — non-`code` field declaration (in practice `string`) matching a
;;            known C++-carrying MLIR ODS field name.
;;   Case 3/4 — `let` override (`let_assignment` / `let_item`) matching a
;;              known C++-carrying MLIR ODS or LLVM backend key.
;;   Case 5 — top-level positional `code_literal` argument of standard MLIR
;;            `*Builder` anonymous records (anchoring to `positional_arguments`
;;            avoids `CArg<..., [{""}]>` inside `dag_value` or `#` fragments).
;;
;; Counter-examples deliberately NOT injected: `string assemblyFormat = ...`
;; (op assembly DSL), `string description = [{ ... }]` (Markdown prose), and
;; `let builders = [...]` (`list<OpBuilder>`, never a bare `code_literal`).
;;
;; Per-block grouping without `(#set! injection.combined)`:
;; Inside a `code_literal`, `$var` (`variable_substitution`) splits raw text
;; into alternating `code_chunk` and `variable_substitution` siblings. Because
;; `tree-sitter-cpp` accepts `$` as a valid identifier start character,
;; capturing `[(code_chunk) (variable_substitution)]+ @injection.content` feeds
;; the full inner body of each `[{ ... }]` block (excluding `[{` and `}]`) to
;; one isolated C++ layer with zero missing-operand syntax errors, while
;; `highlights.scm` captures the strictly narrower `"$"` and `substitution_name`
;; sub-ranges so TableGen's `@variable.special` still layers above C++
;; `(identifier)`.
;; ---------------------------------------------------------------------------

;; Case 1: field declared with `code` type — always C++.
;;   code extraClassDeclaration = [{ ... }];
(field_declaration
  type: (type) @_type
  value: (code_literal
    [(code_chunk) (variable_substitution)]+ @injection.content)
  (#eq? @_type "code")
  (#set! injection.language "cpp"))

;; Case 2: non-`code` field declaration (in practice `string`) whose name is
;; a known C++-carrying ODS key. Guarding `#not-eq? @_type "code"` keeps Case 1
;; and Case 2 mutually exclusive so `code extraClassDeclaration = [{ ... }];`
;; is not injected twice.
;;   string extraClassDeclaration = [{ ... }];
(field_declaration
  type: (type) @_type
  name: (identifier) @_name
  value: (code_literal
    [(code_chunk) (variable_substitution)]+ @injection.content)
  (#not-eq? @_type "code")
  (#match? @_name
    "^(extraClassDeclaration|extraClassDefinition|extraTraitClassDeclaration|extraSharedClassDeclaration|verify)$")
  (#set! injection.language "cpp"))

;; Case 3: standalone let-assignment with a known C++-carrying MLIR ODS or
;; LLVM backend (`Target.td` / `TargetSelectionDAG.td`) key.
;;   let extraClassDeclaration = [{ ... }];
;;   let GISelPredicateCode = [{ ... }];
(let_assignment
  name: (identifier) @_name
  value: (code_literal
    [(code_chunk) (variable_substitution)]+ @injection.content)
  (#match? @_name
    "^(extraClassDeclaration|extraClassDefinition|extraTraitClassDeclaration|extraSharedClassDeclaration|verify|MCOperandPredicate|GISelPredicateCode|AltOrderSelect)$")
  (#set! injection.language "cpp"))

;; Case 4: let-item inside a comma-separated `let ... in { }` block.
;;   let verify = [{ ... }],
;;       MCOperandPredicate = [{ ... }] in { ... }
(let_item
  name: (identifier) @_name
  value: (code_literal
    [(code_chunk) (variable_substitution)]+ @injection.content)
  (#match? @_name
    "^(extraClassDeclaration|extraClassDefinition|extraTraitClassDeclaration|extraSharedClassDeclaration|verify|MCOperandPredicate|GISelPredicateCode|AltOrderSelect)$")
  (#set! injection.language "cpp"))

;; Case 5: top-level positional `code_literal` argument of standard MLIR
;; `*Builder` anonymous records (`OpBase.td` / `AttrTypeBase.td`).
;;   OpBuilder<(ins "FuncOp":$callee), [{ $_state.addOperands(...); }]>
(anonymous_record
  name: (identifier) @_name
  arguments: (argument_list
    (positional_arguments
      (code_literal
        [(code_chunk) (variable_substitution)]+ @injection.content)))
  (#match? @_name
    "^(OpBuilder|DeprecatedOpBuilder|AttrBuilder|TypeBuilder|AttrOrTypeBuilder|AttrBuilderWithInferredContext|TypeBuilderWithInferredContext|AttrOrTypeBuilderWithInferredContext)$")
  (#set! injection.language "cpp"))
