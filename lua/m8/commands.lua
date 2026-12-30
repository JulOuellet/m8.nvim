local api = vim.api
local M = {}
local actions = {
	"ask",
	"question",
	"edit",
	"chat",
	"context",
	"new",
	"compact",
	"notes",
	"suggest",
	"provider",
	"auto",
	"status",
	"usage",
	"setup",
	"login",
}
local function choices(action)
	if action == "auto" then
		return { "on", "off" }
	end
	if action == "provider" then
		return vim.list_extend({ "auto" }, require("m8.providers").names)
	end
	if action == "login" then
		return require("m8.providers").names
	end
	return {}
end

function M.complete(lead, line, cursor)
	local before = line:sub(1, cursor - #lead):match("M8%s+(.*)$") or ""
	local list = actions
	if before:find("%S") then
		list = choices(before:match("^%s*(%S+)%s*$"))
	end
	return vim.tbl_filter(function(item)
		return vim.startswith(item, lead)
	end, list)
end

local function suggest(m8)
	local mode = api.nvim_get_mode().mode
	if not require("m8.context").allowed(0) then
		require("m8.ui").notice("Buffer excluded or not editable", true)
	elseif mode == "n" or mode == "niI" then
		-- Use 'a' in Normal mode, or wait for CTRL-O to return to Insert.
		local keys = (mode == "n" and "a" or "") .. "<Plug>(m8-suggest)"
		api.nvim_feedkeys(vim.keycode(keys), "ni", false)
	else
		m8.suggest()
	end
end

local function command(args)
	local m8 = require("m8")
	local action, arg = unpack(args.fargs)
	if #args.fargs <= 2 then
		if not arg then
			if action == "ask" or action == "question" or action == "edit" then
				return m8.ask(action == "question" and "chat" or action)
			elseif action == "chat" then
				return m8.chat()
			elseif action == "context" then
				m8.dismiss()
				return require("m8.chat").inspect()
			elseif action == "notes" or action == "compact" then
				m8.dismiss()
				return require("m8.notes").open(action == "compact")
			elseif action == "new" then
				m8.dismiss()
				if require("m8.chat").source() then
					local history = require("m8.history")
					history.clear(history.current(api.nvim_buf_get_name(0)))
					require("m8.ui").notice("Started a new conversation")
				end
				return
			end
		end
		if action == "suggest" and not arg then
			return suggest(m8)
		end
		if action == "usage" and not arg then
			return require("m8.usage").open()
		end
		if action == "setup" and not arg then
			return require("m8.health").choose()
		end
		if action == "login" and (not arg or vim.tbl_contains(choices(action), arg)) then
			return require("m8.health").login(arg or require("m8.state").provider)
		end
		if action == "provider" and arg and m8.provider(arg) then
			return require("m8.ui").notice(m8.status())
		end
		if action == "auto" and (arg == "on" or arg == "off") then
			m8.auto(arg == "on")
			return require("m8.ui").notice(m8.status())
		end
		if not action or (action == "status" and not arg) then
			return require("m8.ui").notice(m8.status())
		end
	end
	require("m8.ui").notice("Unknown arguments. See :help m8", true)
end

function M.register()
	api.nvim_set_hl(0, "M8Suggestion", { link = "Comment", default = true })
	api.nvim_create_user_command(
		"M8",
		command,
		{ nargs = "*", complete = M.complete, desc = "m8 inline suggestions and provider setup" }
	)
end
return M
