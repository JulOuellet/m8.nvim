local providers = require("m8.providers")
local process = require("m8.process")
local M = {}

function M.inspect(name)
	local adapter = providers.registry[name]
	if not providers.available(name) then
		return { status = "missing", adapter = adapter }
	end
	local version = (process.probe({ name, "--version" }) or ""):match("%d+%.%d+%.%d+")
	local out = process.probe(adapter.auth, adapter.auth_stderr)
	local signed = out and adapter.authenticated(out)
	return { status = signed and "signed in" or "login unconfirmed", version = version, adapter = adapter }
end

function M.check()
	local h = vim.health
	h.start("m8.nvim")
	if vim.fn.has("nvim-0.11") == 1 then
		h.ok("Neovim 0.11+")
	else
		h.error("Requires Neovim 0.11+")
	end
	h.info(require("m8").status())
	for _, name in ipairs(providers.names) do
		local info = M.inspect(name)
		local adapter = info.adapter
		if info.status == "missing" then
			local report = name == require("m8.state").route("completion") and h.warn or h.info
			report(name .. " missing. " .. adapter.install)
		else
			if info.version and vim.version.ge(info.version, adapter.version) then
				h.ok(name .. " " .. info.version)
			else
				h.warn(name .. " " .. (info.version or "version unknown") .. ". Flags target " .. adapter.version)
			end
			if info.status == "signed in" then
				h.ok(name .. " signed in")
			else
				h.warn(name .. " login unconfirmed. Run :M8 login " .. name)
			end
		end
	end
	for _, key in ipairs(require("m8.keymaps").skipped or {}) do
		h.warn("Existing mapping, skipped " .. key)
	end
end

function M.login(name)
	local adapter = providers.registry[name]
	if not providers.available(name) then
		vim.notify("Install " .. name .. " first. " .. adapter.install)
		return
	end
	vim.cmd("botright new")
	vim.bo.bufhidden = "wipe"
	local id = vim.fn.jobstart(adapter.login, { term = true })
	if id > 0 then
		vim.cmd("startinsert")
	else
		vim.notify("Could not open " .. name .. " login", vim.log.levels.ERROR)
	end
end

function M.choose()
	local items = {}
	for _, name in ipairs(providers.names) do
		table.insert(items, M.inspect(name))
	end
	vim.ui.select(items, {
		prompt = "Choose an m8 provider",
		format_item = function(item)
			return item.adapter.name .. " · " .. item.status
		end,
	}, function(item)
		if not item then
			return
		end
		local name = item.adapter.name
		if item.status == "missing" then
			vim.notify("Install " .. name .. " first. " .. item.adapter.install)
			return
		end
		require("m8").provider(name)
		if item.status == "signed in" then
			require("m8.ui").notice(require("m8").status())
		else
			vim.ui.select({ "Sign in", "Later" }, { prompt = name .. " login unconfirmed" }, function(choice)
				if choice == "Sign in" then
					M.login(name)
				end
			end)
		end
	end)
end
return M
