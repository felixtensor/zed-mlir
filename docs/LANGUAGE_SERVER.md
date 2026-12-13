# Language Server Setup

This extension integrates the three language servers provided by LLVM:

| Language | Server ID |
|---|---|
| MLIR | `mlir-lsp-server` |
| PDLL | `mlir-pdll-lsp-server` |
| TableGen | `tblgen-lsp-server` |

The available LSP features depend on the server and LLVM version. The servers
are optional; Tree-sitter highlighting, symbol outlines, bracket matching,
indentation, and [Vim text objects](VIM_MODE.md) work without them.

## Server Capabilities

The following matrix reflects
[`llvm/llvm-project@c1568852c9bb`](https://github.com/llvm/llvm-project/commit/c1568852c9bb).
This extension does not pin or bundle LLVM, so capabilities may differ in other
LLVM builds.

| LSP capability | MLIR | PDLL | TableGen |
|---|:---:|:---:|:---:|
| Completion | ✅ | ✅ | ➖ |
| Diagnostics | ✅ | ✅ | ✅ |
| Signature help | ➖ | ✅ | ➖ |
| Definition | ✅ | ✅ | ✅ |
| References | ✅ | ✅ | ✅ |
| Document links | ➖ | ✅ | ✅ |
| Hover | ✅ | ✅ | ✅ |
| Document symbols | ⚠️ | ✅ | ➖ |
| Inlay hints | ➖ | ✅ | ➖ |
| Code actions | ✅ | ➖ | ➖ |
| Semantic tokens | ➖ | ➖ | ➖ |
| Formatting | ➖ | ➖ | ➖ |

*Key: ✅ Supported · ⚠️ Conditional · ➖ Not supported.*

Diagnostics use the standard `textDocument/publishDiagnostics` notification,
which is not advertised in the initialization capability object.
MLIR document symbols require the client to advertise hierarchical document
symbols (Zed does).

Completion items from the MLIR and PDLL servers are classified by their LSP kind
and detail, so values, blocks, dialects, operations, types, attributes,
constraints, and include paths are colored consistently.

## Disable LSP

If the LLVM language servers are not installed, disable LSP for these languages
to prevent Zed from trying to initialize them:

```jsonc
{
  "languages": {
    "MLIR": {
      "enable_language_server": false
    },
    "PDLL": {
      "enable_language_server": false
    },
    "TableGen": {
      "enable_language_server": false
    }
  }
}
```

Add this to your user `settings.json` or a project's `.zed/settings.json`.
See Zed's official documentation for
[enabling or disabling language servers](https://zed.dev/docs/configuring-languages#enabling-or-disabling-language-servers).

## Configure LSP

### Build the Servers

The three servers live in the `llvm-project` monorepo under `mlir/tools/`.
Follow the [official MLIR Getting Started guide](https://mlir.llvm.org/getting_started/)
to build them. A typical Unix-like flow is:

```bash
git clone https://github.com/llvm/llvm-project.git
mkdir llvm-project/build && cd llvm-project/build

cmake -G Ninja ../llvm \
  -DLLVM_ENABLE_PROJECTS=mlir \
  -DLLVM_TARGETS_TO_BUILD="Native" \
  -DCMAKE_BUILD_TYPE=Release \
  -DLLVM_ENABLE_ASSERTIONS=ON

cmake --build . --target mlir-lsp-server mlir-pdll-lsp-server tblgen-lsp-server
```

After a successful build, the binaries are in `llvm-project/build/bin/`.
Configure each server's binary path directly in Zed. Alternatively, make that
directory available on the worktree's `$PATH`.

If `mlir` is listed in `LLVM_ENABLE_PROJECTS` and you build the default `all`
target, the three servers are produced with the rest of MLIR and do not need a
separate build command.

### Configure Zed

Configure each server under `lsp.<server-id>` in Zed's `settings.json`.

To use the extension's structured `settings.*` options and automatic
compilation-database detection, select the executable via `settings.path` or
the worktree's `$PATH`, and omit `binary.path` and `binary.arguments`.

#### Extension Settings

| Field | Type | Applies to | Description |
|---|---|---|---|
| `path` | `string` | All | Path to the server binary |
| `compilation_database` | `string` | TableGen, PDLL | Path to the compilation-database YAML |
| `extra_dirs` | `string[]` | TableGen, PDLL | Extra include directories |
| `log` | `string` | All | Log verbosity: `"error"`, `"info"`, or `"verbose"` |
| `pretty` | `bool` | All | Pretty-print JSON output |

All fields are optional. When `compilation_database` is unset, the extension
searches the worktree's `build/` and `out/` directories for the TableGen or
PDLL compilation database.

#### Native Zed `binary` Overrides

Zed's native `binary.path`, `binary.arguments`, and `binary.env` fields are
handled directly by Zed:

- Setting `binary.path` launches that executable directly and bypasses the
  extension's command resolver — structured `settings.*` options and
  compilation-database auto-detection do not apply.
- Setting `binary.arguments` replaces the entire launch argument list generated
  by the extension; treat it as the complete list of flags to pass to the
  server.
- `binary.env` overlays matching environment variables in either mode.

#### Example

```jsonc
{
  "lsp": {
    "mlir-lsp-server": {
      "settings": {
        "path": "/path/to/mlir-lsp-server",
        "log": "verbose"
      }
    },
    "tblgen-lsp-server": {
      "settings": {
        "path": "/path/to/tblgen-lsp-server",
        "compilation_database": "/path/to/build/tablegen_compile_commands.yml",
        "extra_dirs": [
          "/path/to/llvm-project/llvm/include",
          "/path/to/llvm-project/mlir/include"
        ]
      }
    },
    "mlir-pdll-lsp-server": {
      "settings": {
        "path": "/path/to/mlir-pdll-lsp-server",
        "compilation_database": "/path/to/build/pdll_compile_commands.yml",
        "extra_dirs": [
          "/path/to/llvm-project/mlir/include"
        ]
      }
    }
  }
}
```

After changing a server's launch settings, open the command palette and run
`zed: restart language server`.

### Semantic Document Symbols

By default, Zed builds outlines and breadcrumbs from Tree-sitter queries
(`document_symbols` defaults to `"off"`). In MLIR, the offline Tree-sitter
outline covers `func.func`, `llvm.func`, `module`, `builtin.module`, and block
labels.

When `mlir-lsp-server` (or `mlir-pdll-lsp-server`) is configured, you can opt in
to semantic LSP document symbols per language:

```jsonc
{
  "languages": {
    "MLIR": {
      "document_symbols": "on"
    },
    "PDLL": {
      "document_symbols": "on"
    }
  }
}
```

With `document_symbols` enabled for MLIR, `mlir-lsp-server` populates the
outline from registered IR interfaces (`SymbolOpInterface`,
`FunctionOpInterface`, and `SymbolTable`, including `// -----` split-file
chunks). Two trade-offs apply:

- Zed does not fall back to Tree-sitter while `document_symbols` is `"on"`, and
  `mlir-lsp-server` clears the parsed IR of a chunk on parse errors, so the
  affected chunk's outline is temporarily empty while editing invalid syntax.
- Out-of-tree dialects that use custom assembly syntax (for example CIRCT, IREE,
  or Triton) require a project-specific LSP server built with
  `MlirLspServerMain` (configured via `lsp.mlir-lsp-server.settings.path`) to
  resolve their symbols; stock `mlir-lsp-server` only knows upstream LLVM
  dialects.

### SSH Remote Development

Language servers run on the remote server for projects opened over SSH. Set
remote binary paths with `zed: open server settings`, not
`zed: open settings file`, which edits settings on the local UI machine.

See [SSH Remote Development](REMOTE_DEVELOPMENT.md) for settings scopes, path
resolution, and a complete remote example.
