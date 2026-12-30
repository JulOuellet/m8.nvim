# m8.nvim

[![CI](https://github.com/JulOuellet/m8.nvim/actions/workflows/ci.yml/badge.svg)](https://github.com/JulOuellet/m8.nvim/actions/workflows/ci.yml)

An inline pair programmer for Neovim. Preview a change, read why it was suggested, then take a word, accept the rest or keep typing. Suggestions stay out of the buffer until you accept them.

**Experimental.** Suggestions can take several seconds. The Lua API and defaults may change as the plugin evolves.

m8 calls your installed Codex or Claude Code CLI. It uses the CLI's own authentication and never reads your credential files. Automatic requests are opt-in. By default, autocomplete and interactive requests use separate warm CLI processes. m8 manages the project conversation across providers.

## Try it locally

Use Neovim 0.11 or newer. Install [Codex CLI](https://developers.openai.com/codex/cli/) or [Claude Code](https://code.claude.com/docs/en/setup) and make sure the executable is on Neovim's PATH. The command flags target Codex CLI 0.180.0 and Claude Code 2.1.358.

Try the demo without changing your Neovim configuration.

```sh
git clone https://github.com/JulOuellet/m8.nvim.git
cd m8.nvim
nvim --clean -c 'luafile examples/try.lua'
```

The example opens a Lua function in Insert mode. Press **Alt-s** to request your first suggestion. Opening the example alone sends no code. If you need to sign in, press Escape and run `:M8 setup`.

To test **automatic suggestions** in the same demo, press Escape, run `:M8 auto on`, then press `A` on the `return` line and type `math.`. Stay in Insert mode and pause. After a 350 ms pause, m8 requests a suggestion, with at least one second between requests. Text may appear while the provider label is visible. Wait for that label to disappear before accepting. Typing more, moving the cursor or pressing Escape cancels the pending request. Run `:M8 status` to see the last outcome.

## Ask a question or request a change

Press `<leader>ma` in Normal mode or **Alt-a** in Insert mode and ask “Why is this buffer allocated on the heap?” Answers open the conversation in a right-hand split. Edits preview directly in the source window.

With the panel open, `<leader>ma` from either window starts a question at the bottom of the transcript. In the panel, **Enter** or **i** also starts a follow-up. Type “Use a stack buffer instead” and press **Enter** to send. The panel stays open while you review the edit in your source file.

**Esc** cancels a draft. In Normal mode, **q** or **Esc** closes the panel. Toggle it with `<leader>mc` in Normal mode or **Alt-c** in Insert mode.

Ask chooses between an answer and an edit in one model request. Use `:M8 question` for an answer only or `:M8 edit` to request code explicitly.

Put the cursor on a line you want to change and press `<leader>ma` in Normal mode, **Alt-a** in Insert mode, or run `:M8 ask`. For example, place the cursor anywhere on `puts(argv[1]);` inside C's `main` and ask “Loop over all arguments and print each on its own line.”

Press **Enter** to send the request, cursor line and nearby code to your provider. Escape cancels the prompt. Ask waits for the full reply before showing the preview.

- **Edits** appear as an inline diff. Lines marked `-` will be removed and lines marked `+` will be added. The original block must match the supplied code exactly and include the cursor line. Ambiguous matches are discarded.
- **Insertions** appear as ghost text at the cursor, after the current character if you started in Normal mode.

Press **Alt-l** to accept or **Alt-]** to dismiss. You can undo the entire edit with **Esc** then **u**. Set `keymaps = { ask = false }` to disable the shortcut or supply a different key.

## Project memory

m8 keeps the last 50 turns in memory per Git worktree. Outside Git it uses the file’s directory. Unnamed buffers use the working directory to find the project. Questions and edits include a project-relative filename for named files, fresh nearby source, saved notes and recent whole turns up to `history_bytes` (default 16,384). A turn records the question and either an answer or a proposed edit with its outcome. Autocomplete receives only nearby source and the filetype.

**Switching providers shares this context with the new provider on the next interactive request.** Inspect it with `:M8 context`. Run `:M8 new` to clear recent turns. Set `history_bytes = 0` to omit prior turns from requests.

At the end of a session, run **`:M8 compact`** to draft up to five short notes about decisions and open questions. This sends the recent conversation and any saved notes to the chat route. Review and edit the draft in Neovim.

- **Ctrl-s** replaces the notes and clears the current conversation. The limit is five lines and 1,200 bytes.
- **q** in Normal mode discards the draft and keeps the conversation.
- **`:M8 notes`** lets you edit notes locally. Save an empty buffer to remove them.

Neovim exits without generating a summary or saving the transcript. Only explicitly saved notes persist, in plain text under `stdpath("state")/m8/notes/`. Review them for sensitive information before saving.

## Shortcuts

In **Normal mode**, use your leader followed by `m` and an action. With Space as leader, press **Space m a** to ask. Neovim's default leader is `\`. Set `vim.g.mapleader` before loading m8.

| Normal | Insert | Action | Mapping target |
|---|---|---|---|
| `<leader>ma` | Alt-a | Ask for an answer or edit | `<Plug>(m8-ask)` |
| `<leader>mc` | Alt-c | Toggle the conversation split | `<Plug>(m8-chat)` |
| `<leader>me` | | Request an edit | `<Plug>(m8-edit)` |
| `<leader>mq` | | Ask for an answer only | `<Plug>(m8-question)` |
| `<leader>mn` | | Start a new conversation | `<Plug>(m8-new)` |
| `<leader>mu` | | Show session usage | `<Plug>(m8-usage)` |
| `<leader>mx` | | Inspect project context | `<Plug>(m8-context)` |
| | Alt-s | Request a suggestion | `<Plug>(m8-suggest)` |
| | Alt-? | Explain the suggestion | `<Plug>(m8-why)` |
| | Alt-w | Accept one word or punctuation mark | `<Plug>(m8-accept-word)` |
| | Alt-l | Accept the edit or remaining ghost text | `<Plug>(m8-accept)` |
| | Alt-] | Cancel or dismiss | `<Plug>(m8-dismiss)` |

Typing a matching prefix shortens the preview. Moving away or typing something else dismisses it. Each accepted edit starts a new undo block.

## Install with lazy.nvim

```lua
return { "JulOuellet/m8.nvim" }
```

Run `:M8 setup` to pick a provider and check your login. In Insert mode, press **Alt-s** to request a suggestion and **Alt-l** to accept it. Set `auto = true` to request suggestions after you pause typing in a named file.

If your plugin manager sources `plugin/m8.lua`, the commands and shortcuts work without calling `setup()`. To customize a manual installation, call `require("m8").setup(opts)`. See [the help file](doc/m8.txt) for every option and the Lua API.

### Customize shortcuts

Set `opts = { prefix = "<leader>a" }` to move Normal mode shortcuts to `<leader>a`. Ask then uses `<leader>aa`. Set `opts = { keymaps = false }` to keep only the commands, Lua API and `<Plug>` targets for these actions.

To restore the previous Alt shortcuts in both modes, use `opts = { keymaps = { ask = "<M-a>", chat = "<M-c>" } }`. To change one mode, supply a complete key sequence for `n` or `i`. For example, `keymaps = { ask = { n = "<leader>?", i = false } }` maps Ask to `<leader>?` and disables its Insert shortcut. Existing global mappings take priority. Run `:checkhealth m8` to see skipped shortcuts.

## Route requests by task

The default configuration works with one installed CLI. If both are available, you can split the work between them. For example, to use Codex for autocomplete and Claude for discussion, set these options.

```lua
require("m8").setup({
    routes = {
        completion = { provider = "codex", effort = "low" },
        ask = { provider = "claude", model = "sonnet" },
        chat = { provider = "claude", model = "sonnet" },
        edit = { provider = "codex", model = false },
    },
})
```

`ask` handles `:M8 ask` and follow-ups, including the decision to answer or edit. `chat` handles `:M8 question` and compaction. `edit` handles `:M8 edit`. Omitted chat and edit routes use the Ask route. Each route can set a provider, model and effort. Choose models supported by your accounts. A session override such as `:M8 provider claude` takes precedence over all routes. Use `:M8 provider auto` to resume routing.

## Commands

| Command | Effect |
|---|---|
| `:M8 ask` | Type in the conversation panel or use a quick prompt when it is closed |
| `:M8 question`, `:M8 edit` | Request an answer or a code change explicitly |
| `:M8 chat` | Toggle the project conversation |
| `:M8 context` | Inspect the current Ask context locally |
| `:M8 new` | Clear this project’s in-memory conversation |
| `:M8 compact`, `:M8 notes` | Draft a summary or edit saved notes locally |
| `:M8 setup` | Check available CLIs, select a provider and optionally sign in |
| `:checkhealth m8` | Check versions, login status and skipped mappings |
| `:M8 login [codex\|claude]` | Open the official CLI login in a terminal split |
| `:M8 provider codex`, `:M8 provider claude`, `:M8 provider auto` | Select a provider for this session |
| `:M8` or `:M8 status` | Show the active provider, automatic mode and last result |
| `:M8 usage` | Compare session activity, tokens and available cost estimates by provider |
| `:M8 suggest` | Request after the cursor from Normal mode |
| `:M8 auto on`, `:M8 auto off` | Enable or disable requests after typing pauses in named buffers |
| `:help m8` | Read the manual |

Auto selection prefers an installed Codex CLI, followed by Claude. It checks executables locally. Use `:checkhealth m8` to verify authentication. An explicit choice stays fixed, even if a request fails. With neither CLI available, Neovim starts normally and `:M8 setup` shows installation guidance.

## Session usage

Run `:M8 usage` to compare Codex and Claude in the current Neovim session. Press **q** or **Esc** to close. Opening the report makes no provider requests. The report keeps aggregate counters in memory. Ask counts include questions, edits and compaction. Only code previews affect the acceptance rate.

Each preview counts as accepted the first time you take a word or accept the whole change. Cached previews count toward acceptance. They add no provider requests and are excluded from mean preview time.

**Token reports** and **Cost reports** show coverage. For example, `7/10` means the CLI supplied that measurement for seven of ten attempts. Cancelled or failed requests can still consume usage. A dash means the data is unavailable.

Both CLIs can report input and output tokens. Claude can also report an estimated USD cost. Codex currently supplies no dollar figure. The report cannot tell you how much of a subscription remains or what you will be billed.

## What gets sent

Completion and Ask requests include the filetype, the cursor line, up to 40 preceding lines and up to 10 following lines. Byte limits apply. This can include unsaved edits. See [Project memory](#project-memory) for the additional context sent with interactive requests. m8 avoids common sensitive names, resolved symlinks, special buffers and read-only files. Filename checks cannot detect arbitrary secrets.

Only request suggestions on material you can share with the selected provider. Use `:let b:m8_disable = v:true` or an `exclude` callback for additional exclusions. Requests may consume plan usage or incur charges, including when cancelled. Review your CLI login and billing settings.

Requests run from a private temporary directory. The default models are `gpt-6-luna` and `haiku`, with low effort. Set individual entries in `models` and `effort` to `false` to use CLI defaults.

With the default `persistent = true`, m8 previews ordinary completions as they stream. Only a complete, validated response can be accepted. After the first request, or with auto mode enabled, entering Insert mode can start the CLI without sending buffer text.

- Codex prepares a separate ephemeral thread without tools for each suggestion. Its app server can read your Codex configuration.
- Claude runs in restricted mode with tools disabled. The worker enables slash commands to send `/clear` after each completed or interrupted request. Source text is wrapped in JSON. If Claude cannot confirm the reset, m8 replaces the process before sending more code. Leaving the buffer stops Claude.

Changing providers or idling for five minutes ends the affected workers. When a worker detects a rate limit, automatic requests pause for 30 seconds.

Set `persistent = false` to start a new CLI per request. Codex then uses ephemeral read-only mode and ignores user configuration. Claude keeps its tools disabled and also disables slash commands.

## Development

```sh
nvim --clean --headless -i NONE -n -c 'luafile tests/run.lua'
nix develop -c make test fmt-check
```

The offline suite uses isolated, embedded Neovim instances with 80×24 screens and temporary CLI stand-ins. The tests require a POSIX shell and exercise editor behavior, provider protocols and process cleanup without making model requests. Use `make fmt` for StyLua and `make help-tags` for a local help index.

MIT licensed. See [LICENSE](LICENSE).
