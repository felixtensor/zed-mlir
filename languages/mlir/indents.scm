;; ---------------------------------------------------------------------------
;; MLIR indentation rules
;;
;; Regions are the primary indentation construct in MLIR: function bodies,
;; control-flow bodies, module bodies, and so on.
;;
;; Basic block labels (`^bb0:`, `^bb1(%arg: i32):`) align with the enclosing
;; region delimiter (matching `mlir-opt` canonical formatting) while indenting
;; the operations that follow them. Following Zed's native `@start` / `@outdent`
;; model (as in Zed's `cpp/indents.scm` for `case_statement`):
;;   - Each `block_label` truncates the innermost enclosing `@indent` range via
;;     `@outdent` so the label itself outdents back to the region's opening line.
;;   - A new `@indent` range starts immediately after `block_label`'s `:` (`@start`)
;;     and runs until the region's closing `}` (`@end`), indenting the block body.
;;
;; Multi-line delimited containers (`dictionary_attribute`, `array_attribute`,
;; `func_arg_list`, `block_arg_list`) are matched explicitly rather than via a
;; generic `(_ "(" ")" @end)` rule because `custom_operation` flattens unnamed
;; punctuation as sibling tokens.
;; ---------------------------------------------------------------------------

(region "}" @end) @indent

(region
  (block
    (block_label ":" @start))
  "}" @end) @indent

(region
  (block
    (block_label) @outdent))

(dictionary_attribute "}" @end) @indent
(array_attribute "]" @end) @indent
(func_arg_list ")" @end) @indent
(block_arg_list ")" @end) @indent
