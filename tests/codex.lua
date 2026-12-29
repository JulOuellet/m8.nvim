-- Drive the adapter directly so replies can arrive in any order.
local function session()
	local adapter = dofile("lua/m8/providers/codex.lua")
	local w = adapter.worker({ prompt = "instructions", schema = { required = { "text", "why" } } })
	local sent, results = {}, {}
	w.send = function(msg)
		sent[msg.method] = msg
	end
	w.finish = function(out, _, kind)
		table.insert(results, kind or out)
	end
	w.fail = function(reason)
		error(reason)
	end
	function w.reply(method, result, err)
		w.receive({ id = sent[method].id, result = result, error = err })
	end
	function w.thread(id)
		w.reply("thread/start", { thread = { id = id } })
	end
	function w.complete(id)
		w.receive({ method = "item/completed", params = { threadId = id, item = { type = "agentMessage", text = id } } })
		w.receive({ method = "turn/completed", params = { threadId = id, turn = { status = "completed" } } })
	end
	w.start()
	w.reply("initialize", {})
	eq(sent["thread/start"].params.isolatedDynamicTools, true)
	w.thread("one")
	w.ask("source")
	return w, sent, results
end

case("Codex ignores cancelled turn errors and late notifications", function()
	local w, sent, results = session()
	local old = sent["turn/start"].id
	w.abandon()
	w.thread("two")
	w.ask("new")
	w.receive({ id = old, error = { code = -32001 } })
	w.complete("one")
	w.complete("two")
	eq(results, { "two" })
end)

case("Codex interrupts a late turn acknowledgement by its original id", function()
	local w, sent, results = session()
	local old = sent["turn/start"].id
	w.abandon()
	w.thread("two")
	w.ask("new")
	w.receive({ id = old, result = { turn = { id = "late" } } })
	eq(sent["turn/interrupt"].params, { threadId = "one", turnId = "late" })
	w.complete("two")
	eq(results, { "two" })
end)

case("Codex can finish when preparing the next thread failed", function()
	local w, sent, results = session()
	local spare = sent["thread/start"].id
	w.reply("thread/start", nil, { code = -32001 })
	w.complete("one")
	eq(results, { "one" })
	w.ask("retry")
	eq(sent["thread/start"].id > spare, true)
	w.thread("two")
	w.complete("two")
	eq(results, { "one", "two" })
end)

case("Codex retries failed speculative preparation once when a request is waiting", function()
	local w, sent, results = session()
	w.complete("one")
	w.ask("next")
	local spare = sent["thread/start"].id
	w.reply("thread/start", nil, { code = -32001 })
	eq(sent["thread/start"].id > spare, true)
	w.thread("two")
	w.complete("two")
	eq(results, { "one", "two" })
end)

case("Codex handles retryable HTTP and terminal rate limits once", function()
	for _, info in ipairs({ "rateLimitExceeded", { responseStreamDisconnected = { httpStatusCode = 429 } } }) do
		local w, _, results = session()
		local err = { codexErrorInfo = info }
		w.receive({ method = "error", params = { threadId = "one", willRetry = type(info) == "table", error = err } })
		eq(results, { "limited" })
		w.receive({
			method = "turn/completed",
			params = { threadId = "one", turn = { status = "failed", error = err } },
		})
		eq(results, { "limited" })
	end
	local w, _, results = session()
	w.receive({
		method = "turn/completed",
		params = { threadId = "one", turn = { status = "failed", error = { codexErrorInfo = "rateLimitExceeded" } } },
	})
	eq(results, { "limited" })
end)

case("Codex thread creation errors belong to the waiting request", function()
	local w, sent, results = session()
	w.complete("one")
	w.reply("thread/start", nil, { code = -32001 })
	w.ask("same")
	local old = sent["thread/start"].id
	w.abandon()
	w.ask("same")
	w.receive({ id = old, error = { code = -32001 } })
	eq(sent["thread/start"].id > old, true)
	w.thread("new")
	w.complete("new")
	eq(results, { "one", "new" })
end)

case("Codex switches schemas on a warmed worker for Ask and back", function()
	local w, sent = session()
	eq(sent["turn/start"].params.outputSchema.required, { "text", "why" })
	w.complete("one")
	w.ask("edit", { schema = { required = { "text", "why", "replace" } } })
	w.thread("two")
	eq(sent["turn/start"].params.outputSchema.required, { "text", "why", "replace" })
	w.complete("two")
	w.thread("three")
	w.ask("complete")
	eq(sent["turn/start"].params.outputSchema.required, { "text", "why" })
end)
