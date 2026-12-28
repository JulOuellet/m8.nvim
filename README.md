# m8.nvim

A pair programmer for Neovim. Ask for a small change at the cursor, see its purpose, then take as much of it as you want. The buffer stays untouched until you accept.

This first prototype supports inline completions through the local Codex and Claude Code CLIs. Each request starts a fresh process. The longer-term goal is a shared editing session where you can discuss a change in place and steer it as it develops.

## Try it

Use Neovim 0.11+ and a recent, signed-in `codex` or `claude` on your PATH. The CLI flags target Codex CLI 0.180.0 and Claude Code 2.1.358. Older releases may reject flags.

From the repository root, run

```sh
nvim --clean -c 'luafile examples/try.lua'
```

The example opens a Lua function in Insert mode. Startup makes no provider requests. Press **Alt-s** to ask Codex for a suggestion. To use Claude instead, press Escape, run `:M8 provider claude`, then run `:M8 suggest` to resume at the end of the line.

| Insert mode | Action |
| --- | --- |
| Alt-s | Request a suggestion |
| Alt-? | Show the short explanation included with the suggestion |
| Alt-w | Accept one word or punctuation mark |
| Alt-l | Accept the remaining text |
| Alt-] | Cancel the request or dismiss the suggestion |

Typing, moving the cursor, switching windows, or leaving Insert mode invalidates a preview. A late result cannot overwrite a newer suggestion.

## Commands

| Command | Effect |
| --- | --- |
| `:M8` or `:M8 status` | Show the provider, automatic mode and last result or latency |
| `:M8 suggest` | In Normal mode, enter Insert mode after the cursor and request a suggestion |
| `:M8 provider claude` | Switch to Claude Code for this session |
| `:M8 provider codex` | Switch back to Codex |
| `:M8 auto on` | Request a suggestion after a typing pause in named, eligible buffers |
| `:M8 auto off` | Cancel any pending request and return to manual mode |

## Local installation

With lazy.nvim, add a local plugin spec. All options below are optional.

```lua
return {
    dir = vim.fn.expand("~/projects/m8.nvim"),
    main = "m8",
    opts = {
        provider = "codex",
        auto = false,
        debounce_ms = 750,
        timeout_ms = 30000,
        models = {}, -- e.g. { claude = "haiku" } to override a CLI default
        keymaps = {
            suggest = "<M-s>",
            accept = "<M-l>",
            accept_word = "<M-w>",
            why = "<M-?>",
            dismiss = "<M-]>",
        },
    },
}
```

If the repository is already on your runtime path, call `require("m8").setup()`. Existing Insert mappings are skipped. Use `false` for an individual mapping or for the entire `keymaps` option. The five actions are also Lua functions, e.g. `require("m8").accept_word()`. Change the `M8Suggestion` highlight group to customize the preview.

## Context and usage

- A prompt contains the filetype, the cursor line, up to 40 lines before it and up to 10 lines after it. Byte limits apply. This includes unsaved edits. m8 sends this context over stdin and starts the CLI in a temporary directory.
- Check your CLI authentication and billing settings before use. m8 relies on the installed CLI for credentials and model access. Requests can consume plan usage or incur charges. Cancelling a request may still count toward usage.
- Codex runs in ephemeral read-only mode with user config ignored and web search disabled. Claude runs in restricted print mode with built-in tools disabled and session persistence off. Each CLI's own policies and environment still apply.
- m8 skips special, binary and read-only buffers and common sensitive paths such as `.env*`, `.ssh/`, `.aws/`, `*.pem` and `*.key`. These checks cannot detect arbitrary secrets in code. Only request suggestions for material you can share. Auto mode applies across buffers and pauses on provider errors.
- Providers must return a small JSON object with a `text` field and optional `why`. Malformed output is discarded. Check `:M8 status` for failures.

## Development

Run the offline suite with Neovim alone or use the Nix development shell for Make and StyLua.

```sh
nvim --clean --headless -i NONE -n -c 'luafile tests/run.lua'
nix develop "path:$PWD" -c make test fmt-check
```

Tests use temporary shell stand-ins for both CLIs and exercise real Neovim input, extmarks, buffer edits, cancellation and stale responses. They require a POSIX shell and no provider credentials.

The editor interaction lives in `lua/m8/init.lua`, context selection in `lua/m8/context.lua`, and process handling in `lua/m8/providers.lua`. Before enabling automatic suggestions by default, measure startup and response latency and compare persistent workers. Keep future agent sessions separate from short completion requests so that reviewing a suggestion stays lightweight.
