local api = vim.api
local cfg = require("m8.config")
local context = require("m8.context")
local edit = require("m8.edit")
local providers = require("m8.providers")
local state = require("m8.state")
local ui = require("m8.ui")
local usage = require("m8.usage")
local history = require("m8.history")
local M = {}
local active, timer, scheduled
local LIMITED_MS = 30000
local function now()
	return vim.uv.hrtime() / 1e6
end

function M.dismiss()
	if scheduled then
		state.last = "Cancelled before sending"
	end
	scheduled = nil
	if timer and not timer:is_closing() then
		timer:stop()
	end
	local old = active
	active = nil
	if old then
		if old.turn then
			old.turn.outcome = old.turn.outcome or "dismissed"
			history.record(old.project, old.turn)
			require("m8.chat").refresh(old.project)
		end
		if old.panel then
			old.panel.clear()
		end
		if old.cancel then
			old.stats.cancelled = old.stats.cancelled + 1
			state.last = "Request cancelled before reply"
			old.cancel()
		end
		ui.clear(old.pos.buf)
	end
end

function M.reset()
	if package.loaded["m8.notes"] then
		require("m8.notes").close()
	end
	M.dismiss()
	if timer and not timer:is_closing() then
		timer:close()
	end
	timer = nil
	providers.close()
	state.cache = {}
end

-- Leaving a buffer drops anything derived from its text.
local function leave(event)
	M.dismiss()
	providers.leave(event.buf)
	state.cache = {}
end

-- Have the CLI running before the first request, once m8 is clearly in use.
local function warm()
	if not cfg.options.persistent or not (state.auto or state.used) then
		return
	end
	if not context.blocker(api.nvim_get_current_buf(), not state.auto) then
		providers.warm(state.route("completion"))
	end
end

local function show(pos, text, why, stats)
	active = { pos = pos, stats = stats, text = text, why = why or "", line = api.nvim_get_current_line() }
	ui.render(pos, text)
end

local function failed(message, kind, manual)
	state.last = message
	if kind == "limited" then
		state.resume_at = now() + LIMITED_MS
	end
	if manual then
		ui.notice(message, true)
		return
	end
	if kind == "limited" then
		return
	end
	state.failures = state.failures + 1
	if kind == "timeout" or kind == "invalid" or kind == "signal" then
		if state.failures < 3 then
			return
		end
	end
	state.auto = false
	ui.notice("Auto paused. See :M8 status", true)
end

local function request(manual, instruction, kind, origin, panel)
	M.dismiss()
	local pos = panel and panel.pos or context.position()
	local blocked = context.blocker(pos.buf, manual)
	if (not panel and not context.insert()) or blocked then
		if manual then
			ui.notice(blocked or "Enter Insert mode first", true)
		end
		return
	end
	local input, err = context.capture(pos)
	if not input then
		state.last = err
		if manual then
			ui.notice(err, true)
		end
		return
	end
	local project
	if instruction then
		project = history.current(pos.path)
		history.attach(project, input, pos.path)
		input.mode = kind
		input.instruction = instruction
		input.cursor_line = api.nvim_buf_get_lines(pos.buf, pos.row, pos.row + 1, false)[1]
	end
	local name, model, effort = state.route(kind or "completion")
	local stats = usage.get(name)
	local key = { pos.buf, pos.path, name, input.language, input.prefix, input.suffix }
	-- Manual requests are explicit retries. Cache only automatic lookups.
	if not manual then
		for _, entry in ipairs(state.cache) do
			if vim.deep_equal(entry.key, key) then
				state.last = "Cached suggestion"
				stats.cached = stats.cached + 1
				stats.shown = stats.shown + 1
				show(pos, entry.value.text, entry.value.why, stats)
				return
			end
		end
	end
	local category = instruction and "ask" or manual and "manual" or "auto"
	stats[category] = stats[category] + 1
	local pending = { pos = pos, stats = stats, panel = panel }
	active = pending
	local started = now()
	state.last_request = started
	state.used = true
	if panel then
		panel.wait(instruction, name)
	else
		ui.waiting(pos, name)
	end
	local function finish(result, failure, error_kind, report)
		if active ~= pending then
			return
		end
		pending.cancel = nil
		usage.report(stats, report)
		M.dismiss()
		if
			(panel and not panel.valid())
			or (not panel and (not context.current(pos) or not context.allowed(pos.buf)))
		then
			return
		end
		if failure then
			stats.failed = stats.failed + 1
			failed(failure, error_kind, manual)
			return
		end
		state.failures = 0
		local turn
		if project then
			turn = { instruction = instruction, provider = name, file = input.file, answer = result.answer }
			if result.answer then
				history.record(project, turn)
				state.last = ("Last answer in %.0f ms"):format(now() - started)
				require("m8.chat").answer(project, origin)
				return
			end
			turn.edit = result.text
		end
		local hunks, reason
		if instruction and result.replace and result.replace ~= "" then
			hunks, reason = edit.resolve(pos, input, result.replace, result.text)
			if not hunks then
				stats.failed = stats.failed + 1
				state.last = reason
				ui.notice(reason, true)
				return
			end
		elseif not result.text:find("%S") then
			state.last = "No suggestion"
			if manual then
				ui.notice(state.last)
			end
			return
		end
		if panel then
			panel.edit(instruction)
		end
		local elapsed = now() - started
		stats.shown = stats.shown + 1
		stats.elapsed = stats.elapsed + elapsed
		state.last = ("Last %s in %.0f ms"):format(hunks and "edit" or "suggestion", elapsed)
		if hunks then
			active = { pos = pos, project = project, turn = turn, hunks = hunks, why = result.why or "", stats = stats }
			ui.diff(pos, hunks)
			return
		end
		if not instruction and cfg.options.cache_size > 0 then
			table.insert(state.cache, 1, { key = key, value = result })
			if #state.cache > cfg.options.cache_size then
				table.remove(state.cache)
			end
		end
		show(pos, result.text, result.why, stats)
		active.project, active.turn = project, turn
	end
	local function preview(line)
		if active == pending and context.current(pos) then
			ui.render(pos, line)
		end
	end
	-- Until Ask returns its target, a streamed fragment could belong anywhere.
	pending.cancel = providers.request(
		name,
		model,
		input,
		cfg.options.timeout_ms,
		finish,
		not instruction and preview or nil,
		effort
	)
	return true
end

function M.ask(kind)
	kind = kind or "ask"
	local chat = require("m8.chat")
	M.dismiss()
	if chat.has_panel() then
		return chat.compose(kind, function(text, anchor, panel)
			return request(true, text, kind, anchor, panel)
		end)
	end
	local ok, origin = chat.source()
	if not ok then
		return
	end
	local blocked = context.blocker(api.nvim_get_current_buf(), true)
	if blocked then
		return ui.notice(blocked, true)
	end
	require("m8.prompt").open(function(instruction, anchor)
		request(true, instruction, kind, anchor)
	end, kind, origin)
end

function M.suggest()
	request(true)
end
function M.waiting()
	return active and not active.text and not active.hunks
end

local function visible()
	return active and (active.text or active.hunks) and context.current(active.pos) and context.allowed(active.pos.buf)
end

function M.why()
	if visible() then
		ui.explain(active.why ~= "" and active.why or "No explanation supplied")
	end
end

local function apply(partial)
	if not visible() then
		return false
	end
	if active.hunks then
		if partial then
			ui.notice("Accept the entire edit or dismiss it")
			return false
		end
		local proposal = active
		proposal.turn.outcome = "accepted"
		M.dismiss()
		vim.go.undolevels = vim.go.undolevels
		edit.apply(proposal.pos, proposal.hunks)
		proposal.stats.accepted = proposal.stats.accepted + 1
		return true
	end
	local pos, text, why, stats = active.pos, active.text, active.why, active.stats
	local insert = partial and vim.fn.matchstr(text, [[^\_s*\(\k\+\|.\)]]) or text
	if insert == "" then
		return false
	end
	if active.turn then
		active.turn.outcome = #insert == #text and "accepted" or "partially accepted"
	end
	local turn, project = active.turn, active.project
	local rest = text:sub(#insert + 1)
	if rest:find("%S") then
		active.turn = nil
	end
	M.dismiss()
	local lines = vim.split(insert, "\n", { plain = true })
	-- :help undo-close-block. Preserve any buffer-local undolevels override.
	vim.go.undolevels = vim.go.undolevels
	api.nvim_buf_set_text(pos.buf, pos.row, pos.col, pos.row, pos.col, lines)
	local col = #lines == 1 and pos.col + #insert or #lines[#lines]
	api.nvim_win_set_cursor(pos.win, { pos.row + #lines, col })
	-- Only the first accept counts, even across several word accepts.
	if stats then
		stats.accepted = stats.accepted + 1
	end
	if rest:find("%S") then
		show(context.position(), rest, why)
		active.turn, active.project = turn, project
	end
	return true
end

function M.accept()
	return apply(false)
end
function M.accept_word()
	return apply(true)
end

-- Reuse a visible completion only for an exact insertion at its old cursor.
-- A changed suffix, deletion, or unrelated line edit invalidates the preview.
local function typed_through(pos)
	if not active or not active.text then
		return false
	end
	local prev = active.pos
	if
		pos.buf ~= prev.buf
		or pos.win ~= prev.win
		or pos.row ~= prev.row
		or pos.path ~= prev.path
		or pos.tick == prev.tick
		or pos.col <= prev.col
	then
		return false
	end
	local line = api.nvim_get_current_line()
	local typed = line:sub(prev.col + 1, pos.col)
	if line:sub(1, prev.col) .. line:sub(pos.col + 1) ~= active.line or not vim.startswith(active.text, typed) then
		return false
	end
	local rest, why, stats = active.text:sub(#typed + 1), active.why, active.stats
	local turn, project = active.turn, active.project
	if turn then
		if rest:find("%S") then
			active.turn = nil
		else
			turn.outcome = "typed"
		end
	end
	M.dismiss()
	if rest:find("%S") then
		show(pos, rest, why, stats)
		active.turn, active.project = turn, project
	end
	return true
end

local function changed()
	if not context.insert() then
		return
	end
	if active and context.current(active.pos) then
		return
	end
	if not active and not state.auto then
		return
	end
	local pos = context.position()
	if typed_through(pos) then
		return
	end
	M.dismiss()
	if not state.auto or pos.path == "" then
		return
	end
	local delay = math.max(
		cfg.options.debounce_ms,
		math.ceil((state.last_request or 0) + cfg.options.min_interval_ms - now()),
		math.ceil((state.resume_at or 0) - now())
	)
	scheduled = pos
	timer = timer or assert(vim.uv.new_timer())
	timer:start(
		delay,
		0,
		vim.schedule_wrap(function()
			if scheduled ~= pos then
				return
			end
			scheduled = nil
			if state.auto and context.current(pos) then
				request(false)
			end
		end)
	)
end

function M.attach()
	local group = api.nvim_create_augroup("m8", { clear = true })
	local function on(events, callback, pattern)
		api.nvim_create_autocmd(events, { group = group, callback = callback, pattern = pattern })
	end
	on({ "TextChangedI", "TextChangedP" }, changed)
	on("CursorMovedI", function()
		if active and not context.current(active.pos) then
			-- CursorMovedI can precede TextChangedI for the same edit.
			if api.nvim_buf_get_changedtick(0) == active.pos.tick then
				M.dismiss()
			end
		end
	end)
	on("ModeChanged", function()
		if not context.insert() then
			M.dismiss()
		end
	end, "i*:*")
	on({ "InsertLeave", "WinLeave" }, M.dismiss)
	on("InsertEnter", warm)
	on("BufLeave", leave)
	on({ "BufFilePost", "VimLeavePre" }, M.reset)
end

return M
