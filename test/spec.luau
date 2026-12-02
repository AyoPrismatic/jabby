--!nocheck
-- Jabby spec. Run from the repo root after `wally install`: `lune run test/spec` (optional arg:
-- id filter, STRICT=1 turns on Vide's strict mode). There is no upstream suite. A server and a
-- client run in one process on fake remotes and fake instances that use Lune's Roblox reflection
-- database. Layout, real input and the network need Studio. Results: test/tests.json.

local process = require("@lune/process")
local game_ = require("./setup")({ strict = process.env.STRICT ~= nil })
local H, server, client, frames = game_.H, game_.server, game_.client, game_.frames
local test, known, eq, deepEq, throws = H.test, H.known, H.eq, H.deepEq, H.throws
local me, gui = game_.me, game_.gui
local jecs, jabby = server.jecs, server.jabby
local roblox = require("@lune/roblox")
local Vector2, Vector3, CFrame, Enum = roblox.Vector2, roblox.Vector3, roblox.CFrame, roblox.Enum
local apps, spawn_app = client.ui.apps, client.ui.spawn_app

local public = server.get("server/public")
local lon = server.get("modules/lon")
local query_parser = server.get("server/query_parser")

local function register_world(config)
	local world = config and config.world or jecs.world()
	config = config or {}
	config.world = world
	jabby.register({ name = "world", applet = jabby.applets.world, configuration = config })
	return world, #public
end
local function register_scheduler(name)
	local scheduler = jabby.scheduler.create()
	jabby.register({ name = name or "scheduler", applet = jabby.applets.scheduler, configuration = { scheduler = scheduler } })
	return scheduler, #public
end
local function named(world, name)
	local id = world:component()
	world:set(id, jecs.Name, name)
	return id
end

local function tagged(world, name)
	local id = world:entity()
	world:set(id, jecs.Name, name)
	return id
end

-- every visible text below an instance, in order
local function texts(instance)
	local out = {}
	for _, child in instance:GetDescendants() do
		if child:IsA("TextLabel") or child:IsA("TextBox") then
			local text = child.Text
			if text ~= "" then
				table.insert(out, tostring(text))
			end
		end
	end
	return out
end
local function has(instance, text)
	for _, t in texts(instance) do
		if string.find(t, text, 1, true) then
			return true
		end
	end
	return false
end
local function button(instance, name)
	for _, child in instance:GetDescendants() do
		if child:IsA("TextButton") and child.Name == name then
			return child
		end
	end
	error(`no button {name}`)
end
local function click(instance, name)
	H.fire(button(instance, name).Activated)
end

-- opens an app, runs fn(gui), closes it
local function app(name, props, fn)
	local before = gui:GetChildren()
	local close = spawn_app(if type(name) == "string" then apps[name] else name, props)
	local window
	for _, child in gui:GetChildren() do
		if not table.find(before, child) then
			window = child
		end
	end
	frames(5)
	local ok, message = pcall(fn, window, close)
	close()
	frames(2)
	if not ok then
		error(message, 0)
	end
end

local function props(id, extra)
	local out = { host = "server", vm = server.jabby.vm_id, id = id }
	for key, value in extra or {} do
		out[key] = value
	end
	return out
end

local remotes = client.get("modules/remotes")
local to_server = { host = "server", to_vm = server.jabby.vm_id }
-- collects what a client gets from one remote
local listening = {}
local function listen(name)
	local list = {}
	local connection = remotes[name]:connect(function(...)
		table.insert(list, table.pack(...))
	end)
	table.insert(listening, connection)
	return list, connection
end

-- Smoke ----------------------------------------------------------------------------------

test("surface", function()
	for _, name in { "set_check_function", "obtain_client", "vm_id", "scheduler", "broadcast_server", "applets", "register" } do
		eq(jabby[name] ~= nil, true, name)
	end
	for _, name in { "apps", "spawn_app", "unmount_all" } do
		eq(client.ui[name] ~= nil, true, name)
	end
	for _, name in { "home", "entity", "scheduler", "registry" } do
		eq(apps[name] ~= nil, true, name)
	end
end)

local function pick_host(window, host)
	local select = window:FindFirstChild("localplayer", true)
	for _, child in window:GetDescendants() do
		if child:IsA("TextButton") and child.Name == host and child ~= select then
			H.fire(child.Activated)
			return
		end
	end
	error("no host")
end

test("home/lists-server-objects", function()
	register_world()
	public[#public].name = "my world"
	register_scheduler("my scheduler")
	app("home", nil, function(window)
		pick_host(window, "server")
		frames(5)
		eq(has(window, "my world"), true)
		eq(has(window, "my scheduler"), true)
		register_scheduler("late scheduler")
		frames(5)
		eq(has(window, "late scheduler"), true)
	end)
end)

test("home/no-permission", function()
	game_.allowed[me] = nil
	app("home", nil, function(window)
		eq(has(window, "No objects found"), true)
	end)
	game_.allowed[me] = true
end)

-- Scheduler ------------------------------------------------------------------------------

test("scheduler/window", function()
	local scheduler, id = register_scheduler()
	local ran = 0
	local system = scheduler:register_system({ name = "move", phase = "update" })
	local other = scheduler:register_system({ name = "draw" })
	local function run()
		for _, s in { system, other } do
			scheduler:run(s, function(n)
				ran += n
			end, 2)
		end
	end
	run()
	eq(ran, 4)
	app("scheduler", props(id), function(window)
		for _ = 1, 5 do
			run()
			frames(1)
		end
		eq(has(window, "move"), true)
		eq(has(window, "draw"), true)
		eq(has(window, "update"), true)
		local box = window:FindFirstChildWhichIsA("TextBox", true)
		box.Text = "dra"
		frames(1)
		eq(window:FindFirstChild("move", true).Visible, false)
		eq(window:FindFirstChild("draw", true).Visible, true)
		click(window, "Pause all")
		frames(3)
		eq(scheduler:get_system_data(system).paused, true)
		ran = 0
		run()
		eq(ran, 0)
		click(window, "Resume all")
		frames(3)
		run()
		eq(ran, 4)
	end)
end)

test("scheduler/frames-are-kept", function()
	local scheduler = jabby.scheduler.create()
	local id = scheduler:register_system()
	for _ = 1, 60 do
		scheduler:run(id, function() end)
	end
	eq(#scheduler.system_frames[id], 50)
	eq(scheduler.system_frames[id][1].i, 59)
	eq(scheduler.system_frames[id][50].i, 10)
	local updated = 0
	for frame in scheduler.system_frames_updated[id] do
		updated += 1
		eq(table.find(scheduler.system_frames[id], frame) ~= nil, true)
	end
	eq(updated, 50)
	throws(function()
		scheduler:run(99, function() end)
	end, "unknown system")
	scheduler:remove_system(id)
	throws(function()
		scheduler:get_system_data(id)
	end, "unknown system")
end)

-- Registry -------------------------------------------------------------------------------

local function columns_of(list, query_id)
	local out = {}
	for _, message in list do
		if message[2] == query_id then
			out[message[4]] = out[message[4]] or {}
			out[message[4]][message[5]] = message[6]
		end
	end
	return out
end
local next_query = 5000
local function query(id, text, from, upto)
	next_query += 1
	remotes.request_query:fire(to_server, id, next_query, text)
	if from then
		remotes.advance_query_page:fire(to_server, next_query, from, upto)
	end
	return next_query
end
local function stop(query_id)
	remotes.disconnect_query:fire(to_server, query_id)
	frames(1)
end

test("registry/window", function()
	local world, id = register_world()
	local position, dead = named(world, "Position"), named(world, "Dead")
	local entities = {}
	for i = 1, 30 do
		local e = world:entity()
		world:set(e, position, i * 10)
		if i == 3 then
			world:add(e, dead)
		end
		entities[i] = e
	end
	app("registry", props(id), function(window)
		local box = window:FindFirstChildWhichIsA("TextBox", true)
		box.Text = "Position, !Dead"
		H.fire(box.FocusLost, true)
		frames(40)
		local sheet = {}
		for _, text in texts(window) do
			sheet[text] = true
		end
		eq(sheet["total entities: 29\tfrom: 1\tuntil: 20"], true)
		eq(sheet["/ 2"], true)
		box.Text = "Nope"
		frames(40)
		eq(has(window, "unknown component called Nope"), true)
	end)
end)

test("registry/query-values", function()
	local world, id = register_world()
	local value, child = named(world, "Value"), named(world, "Child")
	local parent = tagged(world, "Parent")
	local e1, e2 = world:entity(), world:entity()
	world:set(e1, value, "text")
	world:set(e2, value, { a = 1 })
	world:add(e2, jecs.pair(child, parent))
	local results, connection = listen("update_query_result")
	local counts = listen("count_total_entities")
	local q = query(id, "Value")
	frames(2)
	deepEq(columns_of(results, q), { { "id", tostring(e1), tostring(e2) }, { "Value", '"text"', "{a: 1}" } })
	eq(counts[#counts][3], 2)
	world:set(e1, value, "new")
	frames(1)
	eq(columns_of(results, q)[2][2], '"new"')
	stop(q)
	local pairs_query = query(id, "Value, #(Child, Parent)")
	frames(2)
	deepEq(columns_of(results, pairs_query)[1], { "id", tostring(e2) })
	stop(pairs_query)
	table.clear(results)
	frames(3)
	eq(#results, 0, "stopped")
	connection.disconnect()
end)

-- Entity ---------------------------------------------------------------------------------

local next_inspect = 9000
local function inspect(id, entity)
	next_inspect += 1
	remotes.inspect_entity:fire(to_server, id, entity, next_inspect)
	frames(1)
	return next_inspect
end
local function stop_inspect(inspect_id)
	remotes.stop_inspect_entity:fire(to_server, inspect_id)
	frames(1)
end

test("entity/window", function()
	local world, id = register_world()
	local health, dead = named(world, "Health"), tagged(world, "Dead")
	local e = world:entity()
	world:set(e, health, 10)
	world:add(e, dead)
	app("entity", props(id, { entity = e }), function(window)
		eq(has(window, "Health"), true)
		eq(has(window, "10"), true)
		eq(has(window, "Dead"), true)
		world:set(e, health, 20)
		frames(3)
		eq(has(window, "20"), true)
		H.fire(window:FindFirstChild("Health", true).Activated)
		frames(3)
		eq(has(window, "Editing Health"), true)
		local editor = window:FindFirstChild("Text Editor", true):FindFirstChildWhichIsA("TextBox", true)
		eq(editor.Text, "20")
		editor.Text = "35"
		click(window, "Save Changes")
		frames(3)
		eq(has(window, "Apply 1 Edits"), true)
		click(window, "Apply 1 Edits")
		frames(5)
		eq(world:get(e, health), 35)
		H.fire(window:FindFirstChild("Dead", true).Activated)
		frames(2)
		click(window, "Apply 1 Edits")
		frames(3)
		eq(world:has(e, dead), false)
		eq(has(window, "Dead"), false)
	end)
end)

test("entity/update-remote", function()
	local world, id = register_world()
	local value, tag = named(world, "Value"), tagged(world, "Tag")
	local parent = tagged(world, "Parent")
	local e = world:entity()
	world:set(e, value, { a = 1 })
	local inspect_id = inspect(id, e)
	remotes.update_entity:fire(to_server, inspect_id, { Value = "{b = 2}", Tag = "tag", ["(Tag, Parent)"] = "tag" })
	frames(1)
	deepEq(world:get(e, value), { b = 2 })
	eq(world:has(e, tag), true)
	eq(world:has(e, jecs.pair(tag, parent)), true)
	remotes.update_entity:fire(to_server, inspect_id, { Value = "nil" })
	frames(1)
	eq(world:has(e, value), false)
	stop_inspect(inspect_id)
end)

-- Watches --------------------------------------------------------------------------------

local next_watch = 7000
test("system/window", function()
	local world = register_world()
	local value = named(world, "Value")
	local e = world:entity()
	local scheduler, id = register_scheduler()
	local system = scheduler:register_system({ name = "writer" })
	app("scheduler", props(id), function()
		local system_app = client.get("client/apps/system")
		app(system_app, { host = "server", vm = server.jabby.vm_id, scheduler = id, system = system, name = "writer" }, function(window)
			local function run()
				scheduler:run(system, function()
					world:set(e, value, 1)
					world:set(e, value, 2)
				end)
				frames(1)
			end
			click(window, "Record")
			frames(2)
			run()
			run()
			eq(has(window, "Recorded 2 frames and tracked 4 changes"), true, table.concat(texts(window), "|"))
			local box = window:FindFirstChildWhichIsA("TextBox", true)
			box.Text = "1"
			H.fire(box.FocusLost, true)
			frames(5)
			eq(has(window, "Currently viewing frame 1"), true)
			click(window, "Pause")
			frames(2)
			run()
			eq(has(window, "Recorded 2 frames"), true)
		end)
	end)
	local set = world.set
	scheduler:run(system, function() end)
	eq(world.set, set)
end)

local function watched(run)
	local world = register_world()
	local scheduler, id = register_scheduler()
	local system = scheduler:register_system({ name = "x" })
	next_watch += 1
	local watch = next_watch
	remotes.create_watch:fire(to_server, id, system, watch)
	remotes.start_record_watch:fire(to_server, watch)
	frames(1)
	local data = listen("update_watch_data")
	run(world, scheduler, system, function(frame)
		table.clear(data)
		remotes.request_watch_data:fire(to_server, watch, frame)
		frames(1)
		return data[1] and data[1][4]
	end)
	remotes.remove_watch:fire(to_server, watch)
	frames(1)
end

test("watch/set-add-remove", function()
	watched(function(world, scheduler, system, get)
		local value, tag = named(world, "Value"), tagged(world, "Tag")
		local e = world:entity()
		scheduler:run(system, function()
			world:set(e, value, 1)
			world:set(e, value, 2)
			world:add(e, tag)
			world:remove(e, tag)
		end)
		local data = get(1)
		deepEq(data.types, { "move", "change", "add", "remove" })
		deepEq(data.entities, { e, e, e, e })
		deepEq(data.component, { "Value", "Value", "Tag", "Tag" })
		eq(data.values[2], "2")
	end)
end)

-- Picking --------------------------------------------------------------------------------

test("pick/shows-the-entity", function()
	local part = H.instance("Part", "Target", H.services.Workspace)
	local world
	world = jecs.world()
	local e = world:entity()
	world:set(e, named(world, "Health"), 5)
	local _, id = register_world({ world = world, entities = { [part] = e } })
	local results = listen("send_mouse_entity")
	H.raycast = { Instance = part }
	remotes.send_mouse_pointer:fire(to_server, id, Vector3.zero, Vector3.zero)
	frames(1)
	eq(results[1][3], part)
	eq(results[1][4], e)
	eq(results[1][5], `<b>#{e}</b>\n\n<b>Health</b>: 5`)
	H.raycast = nil
	remotes.send_mouse_pointer:fire(to_server, id, Vector3.zero, Vector3.zero)
	frames(1)
	eq(results[2][3], nil)
end)

-- Permissions and lifetimes ---------------------------------------------------------------

test("net/players-without-permission-are-ignored", function()
	local world, id = register_world()
	local value = named(world, "Value")
	world:set(world:entity(), value, 1)
	local results = listen("update_query_result")
	game_.allowed[me] = nil
	-- the client's own check stops nothing an exploiter sends, so fire the remotes directly
	local folder = H.services.ReplicatedStorage.JABBY_REMOTES
	local to = { host = "server", from_vm = 0, to_vm = 0 }
	folder.replicate_query:FireServer(to, id, 1, "Value")
	folder.create_watch:FireServer(to, id, 1, 1)
	folder.delete_entity:FireServer(to, 1)
	frames(2)
	eq(#results, 0)
	game_.allowed[me] = true
end)

-- Adds a second player, whose messages reach the server as if their client sent them.
local function visitor(run)
	local other = H.join("Visitor")
	game_.allowed[other] = true
	local to = { host = "server", from_vm = 0, to_vm = 0 }
	local folder = H.services.ReplicatedStorage.JABBY_REMOTES
	run(function(name, ...)
		H.fire(folder[name].OnServerEvent, other, table.clone(to), ...)
	end)
	frames(3)
	H.leave(other)
	frames(2)
	table.clear(H.remoteLog)
	frames(3)
	local sent = 0
	for _, entry in H.remoteLog do
		if entry.player == other then
			sent += 1
		end
	end
	eq(sent, 0, "messages to a player who left")
end

test("system/window-with-9000-frames", function()
	local tracker = client.get("client/apps/system/watch_tracker")
	local per_frame, changes = {}, { types = {}, entities = {}, component = {}, values = {} }
	for i = 1, 9000 do
		per_frame[i] = i % 7
		for _, column in changes do
			column[i] = `x{i}`
		end
	end
	local destroy, window = client.vide.root(function()
		return tracker({
			host = "server",
			recording = client.vide.source(false),
			watching_frame = client.vide.source(1),
			per_frame_data = client.vide.source(per_frame),
			changes = client.vide.source(changes),
		})
	end)
	eq(has(window, "Recorded 9000 frames"), true)
	destroy()
end)

-- Lua object notation ---------------------------------------------------------------------

local function parse(text, old)
	return lon.compile(lon.parse(text), { tag = "TAG", old = old })
end
local function round(value)
	return parse(lon.output(value, true, false), value)
end

test("lon/values", function()
	for _, value in { 0, -5, 1.5, 12345678, "", "text", "äö", true, false } do
		eq(round(value), value)
	end
	deepEq(round({ a = 1, b = { c = { 1, 2, 3 } }, ["x y"] = "z", [5] = true }), { a = 1, b = { c = { 1, 2, 3 } }, ["x y"] = "z", [5] = true })
	for _, value in { Vector3.new(1, 2.5, -3), Vector2.new(1, 2), Enum.Material.Plastic } do
		eq(round(value), value)
	end
	eq(parse("nil"), nil)
	eq(parse("tag"), "TAG")
	deepEq(parse("{1, 2, # comment\n 3,}"), { 1, 2, 3 })
	eq(lon.output({ 1 }, false), "{ [1] = 1, }")
end)

test("lon/old-values-survive", function()
	local part, fn = H.instance("Part", "P"), function() end
	local old = { part = part, nested = { fn = fn }, n = 1 }
	deepEq(round(old), old)
end)

test("lon/parse-errors", function()
	for _, text in { "", "{", "{1", "\"a", "{a = }", "@" } do
		eq(pcall(parse, text), false, text)
	end
end)

test("parser/terms", function()
	deepEq(query_parser("A, #B, !C"), {
		{ type = "Component", query = true, exclude = false, value = { type = "Name", name = "A" } },
		{ type = "Component", query = false, exclude = false, value = { type = "Name", name = "B" } },
		{ type = "Component", query = false, exclude = true, value = { type = "Name", name = "C" } },
	})
	deepEq(query_parser("$12; (A, *)"), {
		{ type = "Component", query = true, exclude = false, value = { type = "Entity", entity = 12 } },
		{
			type = "Relationship",
			query = true,
			exclude = false,
			left = { type = "Component", query = true, exclude = false, value = { type = "Name", name = "A" } },
			right = { type = "Wildcard", name = "*" },
		},
	})
	eq(query_parser('"a b.c"')[1].value.name, "a b.c")
	for _, text in { "(*, *)", "A B", "12", "*", "(A)", "((A, B), C)", "A)", "@", ",", '"a' } do
		eq(pcall(query_parser, text), false, text)
	end
end)

-- Bugs ------------------------------------------------------------------------------------

test("bug/registry-last-row", function()
	local world, id = register_world()
	local value = named(world, "Value")
	for i = 1, 40 do
		world:set(world:entity(), value, i)
	end
	local results = listen("update_query_result")
	local q = query(id, "Value")
	frames(2)
	eq(#columns_of(results, q)[1], 26)
	stop(q)
end)

test("bug/registry-smaller-page", function()
	local world, id = register_world()
	local value = named(world, "Value")
	for i = 1, 40 do
		world:set(world:entity(), value, i)
	end
	local results = listen("update_query_result")
	local q = query(id, "Value", 1, 30)
	frames(2)
	remotes.advance_query_page:fire(to_server, q, 1, 10)
	frames(2)
	eq(#columns_of(results, q)[1], 11)
	stop(q)
end)

test("bug/registry-validates-both-sides", function()
	local world, id = register_world()
	named(world, "Child")
	local results = listen("validate_result")
	remotes.validate_query:fire(to_server, id, "(Child, Nope)")
	frames(1)
	deepEq({ results[1][5], results[1][6] }, { false, "unknown component called Nope" })
end)

test("bug/registry-query-without-values", function()
	local world, id = register_world()
	local value, dead = named(world, "Value"), named(world, "Dead")
	world:set(world:entity(), value, 1)
	local e = world:entity()
	world:add(e, dead)
	local results, validated = listen("update_query_result"), listen("validate_result")
	for _, text in { "!Dead", "" } do
		remotes.validate_query:fire(to_server, id, text)
		frames(1)
		eq(validated[#validated][5], false, text)
		stop(query(id, text))
	end
	local q = query(id, "#Dead")
	frames(2)
	deepEq(columns_of(results, q), { { "id", tostring(e) } })
	stop(q)
end)

test("bug/registry-large-tables-fit-the-remote", function()
	local world, id = register_world()
	local value = named(world, "Value")
	local big = {}
	for i = 1, 200 do
		big[`key{i}`] = "some text"
	end
	world:set(world:entity(), value, big)
	local results = listen("update_query_result")
	local q = query(id, "Value")
	frames(2)
	eq(#columns_of(results, q)[2][2] <= 800, true)
	stop(q)
end)

test("bug/registry-huge-page", function()
	local world, id = register_world()
	world:set(world:entity(), named(world, "Value"), 1)
	local results = listen("update_query_result")
	local q = query(id, "Value", 1, 1e6)
	local start = os.clock()
	frames(1)
	local took = os.clock() - start
	stop(q)
	eq(took < 0.05, true, "time")
	eq(#columns_of(results, q)[1], 2)
end)

test("bug/registry-deleted-pair-target", function()
	local world, id = register_world()
	local child, parent = named(world, "Child"), named(world, "Parent")
	local e = world:entity()
	world:add(e, jecs.pair(child, parent))
	local results = listen("update_query_result")
	local q = query(id, "(Child, Parent)")
	frames(2)
	world:delete(child)
	table.clear(results)
	frames(2)
	eq(#results, 0)
	stop(q)
end)

test("bug/entity-edit-an-unsaved-change", function()
	local world, id = register_world()
	local e = world:entity()
	world:set(e, named(world, "Health"), 10)
	local results = listen("return_component")
	local inspect_id = inspect(id, e)
	remotes.get_component:fire(to_server, inspect_id, "Health")
	frames(1)
	deepEq({ results[1][3], results[1][4] }, { "Health", "10" })
	stop_inspect(inspect_id)
end)

test("bug/entity-unknown-component", function()
	local world, id = register_world()
	local health = named(world, "Health")
	local e = world:entity()
	local inspect_id = inspect(id, e)
	remotes.update_entity:fire(to_server, inspect_id, { Nope = "1" })
	remotes.update_entity:fire(to_server, inspect_id, { ["((("] = "1" })
	remotes.update_entity:fire(to_server, inspect_id, { Health = "5" })
	frames(1)
	eq(world:get(e, health), 5)
	stop_inspect(inspect_id)
end)

test("bug/entity-unknown-inspector", function()
	local world, id = register_world()
	local health = named(world, "Health")
	local e = world:entity()
	remotes.delete_entity:fire(to_server, 1)
	remotes.get_component:fire(to_server, 1, "Health")
	remotes.update_entity:fire(to_server, 1, { Health = "5" })
	frames(1)
	local inspect_id = inspect(id, e)
	remotes.update_entity:fire(to_server, inspect_id, { Health = "5" })
	frames(1)
	eq(world:get(e, health), 5)
	stop_inspect(inspect_id)
end)

test("bug/watch-delete-and-clear", function()
	watched(function(world, scheduler, system, get)
		local e, f = world:entity(), world:entity()
		scheduler:run(system, function()
			world:clear(e)
			world:delete(f)
		end)
		local data = get(1)
		deepEq(data.types, { "clear", "delete" })
		deepEq(data.component, { "", "" })
		deepEq(data.values, { "", "" })
	end)
end)

test("bug/watch-unhooks-after-an-error", function()
	watched(function(world, scheduler, system, get)
		local e = world:entity()
		local tag = tagged(world, "Tag")
		for _ = 1, 3 do
			pcall(scheduler.run, scheduler, system, function()
				error("boom")
			end)
		end
		scheduler:run(system, function()
			world:add(e, tag)
		end)
		eq(#get(4).types, 1)
	end)
end)

test("bug/watch-unknown-ids", function()
	remotes.create_watch:fire(to_server, 12345, 1, 1)
	for _, name in { "start_record_watch", "stop_watch", "connect_watch", "disconnect_watch", "remove_watch" } do
		remotes[name]:fire(to_server, 1)
	end
	remotes.request_watch_data:fire(to_server, 1, 1)
	remotes.request_scheduler:fire(to_server, 12345)
	remotes.scheduler_system_pause:fire(to_server, 12345, 1, true)
	remotes.send_mouse_pointer:fire(to_server, 12345, Vector3.zero, Vector3.zero)
	frames(2)
	watched(function(_, scheduler, system, get)
		scheduler:run(system, function() end)
		deepEq(get(1).types, {})
	end)
end)

test("bug/net-bad-targets-leave-nothing", function()
	game_.allowed[me] = nil
	local folder = H.services.ReplicatedStorage.JABBY_REMOTES
	local weak = setmetatable({}, { __mode = "k" })
	local connections = folder.replicate_query.OnServerEvent.list
	for _ = 1, 20 do
		local host = {}
		weak[host] = true
		H.task.spawn(connections[1].fn, me, { host = host, from_vm = 0 })
	end
	H.task.spawn(connections[1].fn, me, nil)
	H.task.spawn(connections[1].fn, me, { from_vm = 0 })
	game_.allowed[me] = true
	H.collect()
	eq(next(weak), nil)
end)

test("bug/net-departed-players", function()
	local world, id = register_world()
	local value = named(world, "Value")
	local e = world:entity()
	world:set(e, value, {})
	local scheduler, scheduler_id = register_scheduler()
	local system = scheduler:register_system()
	local connection = H.services.RunService.Heartbeat:Connect(function()
		scheduler:run(system, function() end)
	end)
	visitor(function(fire)
		fire("client_registered")
		fire("replicate_query", id, 4242, "Value")
		fire("inspect_entity", id, e, 4242)
		fire("initiate_replicate_scheduler", scheduler_id)
		fire("create_watch", scheduler_id, system, 4242)
		fire("connect_to_watch", 4242)
		fire("start_record_watch", 4242)
	end)
	register_world()
	frames(2)
	connection:Disconnect()
	eq(next(scheduler.system_watches[system] or {}), nil, "watch")
end)

test("bug/home-updates-once-per-client", function()
	for _ = 1, 3 do
		remotes.bind_to_server_core:fire(to_server)
	end
	frames(1)
	local results = listen("update_server_data")
	register_world()
	frames(1)
	eq(#results, 1)
end)

test("bug/closed-windows-stop-listening", function()
	local _, id = register_world()
	local _, scheduler_id = register_scheduler()
	app("home", nil, function() end)
	app("registry", props(id), function() end)
	app("entity", props(id, { entity = 1 }), function() end)
	app("scheduler", props(scheduler_id), function() end)
	for _, connection in listening do
		connection.disconnect()
	end
	local weak = setmetatable({}, { __mode = "k" })
	for _, name in
		{ "update_server_data", "update_query_result", "validate_result", "inspect_entity_update", "scheduler_system_update" }
	do
		local payload = {}
		weak[payload] = name
		remotes[name]:fire({ host = me, to_vm = client.jabby.vm_id }, payload)
	end
	frames(2)
	H.collect()
	local _, kept = next(weak)
	eq(kept, nil)
end)

test("bug/pick-highlights-the-registered-part", function()
	local part = H.instance("Model", "Target", H.services.Workspace)
	local child = H.instance("Part", "Child", part)
	local world = jecs.world()
	local e = world:entity()
	local _, id = register_world({ world = world, entities = { [part] = e } })
	local results = listen("send_mouse_entity")
	H.raycast = { Instance = child }
	remotes.send_mouse_pointer:fire(to_server, id, Vector3.zero, Vector3.zero)
	frames(1)
	H.raycast = nil
	eq(results[1][4], e)
	eq(results[1][3], part)
end)

test("bug/lon-strings-survive", function()
	for _, value in { 'a"b', "a\nb", "a\\b", "\t", "a\\", "line\r\nline", "\0", "'" } do
		eq(round(value), value)
	end
	eq(query_parser([["a\"b"]])[1].value.name, 'a"b')
end)

test("bug/lon-nested-calls", function()
	local a, b = Vector3.new(1, 2, 3), Vector3.new(4, 5, 6)
	client.get("modules/lon")
	local value = parse("{Vector3.new(1, 2, 3), NumberRange.new(1, 2)}")
	eq(value[1], a)
	local region = parse("CFrame.fromMatrix(Vector3.new(1, 2, 3), Vector3.new(1, 0, 0), Vector3.new(0, 1, 0), Vector3.new(0, 0, 1))")
	eq(region.Position, a)
	local _ = b
end)

test("bug/lon-numbers", function()
	for _, value in { 1e-5, 1e100, -2.5e-7, math.huge, -math.huge } do
		eq(round(value), value)
	end
	local nan = round(0 / 0)
	eq(type(nan) == "number" and nan ~= nan, true)
end)

test("bug/lon-cframe-and-brickcolor", function()
	local cframe = CFrame.new(1, 2, 3) * CFrame.Angles(0.5, 1, 0)
	local text = lon.output(cframe, true, false)
	local value = parse(text)
	eq((value.Position - cframe.Position).Magnitude < 1e-3 and (value.XVector - cframe.XVector).Magnitude < 1e-3, true, text)
	eq(round(CFrame.new(1, 2, 3)), CFrame.new(1, 2, 3))
	eq(round(roblox.BrickColor.new("Really red")), roblox.BrickColor.new("Really red"))
end)

test("bug/lon-a-typo-does-not-remove", function()
	throws(function()
		parse("flase")
	end, "flase")
	eq(parse("{a = nil}").a, nil)
	eq(parse("old"), nil)
end)

test("bug/lon-shared-and-cyclic-tables", function()
	local shared = { x = 1 }
	local value = round({ a = shared, b = { c = shared } })
	deepEq(value, { a = { x = 1 }, b = { c = { x = 1 } } })
	eq(value.a, value.b.c)
	local root = { child = { deep = {} } }
	root.child.deep.up = root.child
	root.child.deep.root = root
	local copy = round(root)
	eq(copy.child.deep.up, copy.child)
	eq(copy.child.deep.root, copy)
end)

test("bug/parser-unfinished-relationship", function()
	throws(function()
		query_parser("(A, B")
	end)
end)

test("bug/scheduler-search-with-a-broken-pattern", function()
	local scheduler, id = register_scheduler()
	scheduler:register_system({ name = "a(b" })
	scheduler:register_system({ name = "c" })
	app("scheduler", props(id), function(window)
		window:FindFirstChildWhichIsA("TextBox", true).Text = "("
		frames(1)
		eq(window:FindFirstChild("a(b", true).Visible, true)
		eq(window:FindFirstChild("c", true).Visible, false)
	end)
end)

test("bug/scheduler-systems-that-never-ran", function()
	local scheduler, id = register_scheduler()
	scheduler:register_system({ name = "idle" })
	app("scheduler", props(id), function(window)
		for _, text in texts(window) do
			eq(string.find(string.lower(text), "nan", 1, true), nil, text)
		end
		for _, frame in window:GetDescendants() do
			if frame:IsA("GuiObject") then
				eq(frame.Size.X.Scale, frame.Size.X.Scale, "size")
			end
		end
	end)
end)

test("bug/scheduler-removed-system", function()
	local scheduler, id = register_scheduler()
	local a = scheduler:register_system({ name = "a" })
	scheduler:register_system({ name = "b" })
	app("scheduler", props(id), function(window)
		scheduler:remove_system(a)
		frames(3)
		eq(window:FindFirstChild("a", true), nil)
		eq(window:FindFirstChild("b", true) ~= nil, true)
	end)
end)

test("bug/scheduler-duplicate-frames", function()
	local frames_source = client.vide.source({ {} })
	local get = client.get("client/apps/overview_scheduler/systems/get_scheduler_data")
	local context = {
		host = me,
		vm = client.jabby.vm_id,
		id = 1,
		system_ids = client.vide.source({ true }),
		system_data = client.vide.source({ { name = "a" } }),
		system_frames = frames_source,
	}
	local destroy, step = client.vide.root(function()
		return get(context)
	end)
	for _, i in { 1, 2, 2, 1, 3 } do
		remotes.scheduler_system_update:fire({ host = me, to_vm = client.jabby.vm_id }, 1, 1, i, 1)
	end
	step()
	for i = 4, 80 do
		remotes.scheduler_system_update:fire({ host = me, to_vm = client.jabby.vm_id }, 1, 1, i, 1)
	end
	local list = {}
	for _, frame in frames_source()[1] do
		table.insert(list, frame.i)
	end
	deepEq(list, { 3, 2, 1 })
	step()
	eq(#frames_source()[1], 50)
	destroy()
end)

test("bug/registry-window-bad-page-numbers", function()
	local world, id = register_world()
	world:set(world:entity(), named(world, "Value"), 1)
	app("registry", props(id), function(window)
		local boxes = {}
		for _, child in window:GetDescendants() do
			if child:IsA("TextBox") then
				table.insert(boxes, child)
			end
		end
		boxes[1].Text = "Value"
		H.fire(boxes[1].FocusLost, true)
		frames(3)
		for _, box in { boxes[2], boxes[3] } do
			for _, text in { "0", "-3", "nan" } do
				box.Text = text
				H.fire(box.FocusLost, true)
				frames(3)
				eq(tonumber(box.Text) >= 1, true, text)
			end
		end
		eq(has(window, "/ 1"), true)
	end)
end)

test("bug/entity-window-new-component-shows", function()
	local world, id = register_world()
	named(world, "Health")
	local e = world:entity()
	app("entity", props(id, { entity = e }), function(window)
		click(window, "Add Component")
		frames(2)
		window:FindFirstChild("Add Component", true):FindFirstChildWhichIsA("TextBox", true).Text = "Health"
		click(window, "Edit")
		frames(3)
		window:FindFirstChild("Text Editor", true):FindFirstChildWhichIsA("TextBox", true).Text = "5"
		click(window, "Save Changes")
		eq(has(window, "Health"), true)
	end)
end)

test("bug/entity-window-deletes-once", function()
	local world, id = register_world()
	local e = world:entity()
	local sent = 0
	local connection = H.services.ReplicatedStorage.JABBY_REMOTES.delete_entity.OnServerEvent:Connect(function()
		sent += 1
	end)
	app("entity", props(id, { entity = e }), function(window)
		click(window, "Delete Id")
		frames(5)
		eq(world:contains(e), false)
	end)
	connection:Disconnect()
	eq(sent, 1)
end)

test("bug/queue-keeps-messages", function()
	local queue = server.get("modules/queue")()
	queue:add(1, nil, "x", nil, "y")
	queue:add(2)
	local seen = {}
	for a, b, c, d, e in queue:iter() do
		table.insert(seen, { a, c, e })
		if a == 1 then
			queue:add(3, 4)
		end
	end
	deepEq(seen, { { 1, "x", "y" }, { 2 } })
	for a, b in queue:iter() do
		table.insert(seen, { a, b })
	end
	deepEq(seen, { { 1, "x", "y" }, { 2 }, { 3, 4 } })
	queue:add(5)
	queue:add(6)
	pcall(function()
		for a in queue:iter() do
			error(a)
		end
	end)
	eq(#queue, 0, "an error doesn't repeat the messages")
end)

test("bug/convert-units-tiny", function()
	local convert = client.get("modules/convert_units")
	eq(convert("s", 0.0015), "1.5ms")
	eq(convert("s", 0), "0 s")
	eq(type(convert("s", 1e-20)), "string")
	eq(type(convert("s", 1e20)), "string")
end)

test("bug/watch-needs-permission", function()
	local folder = H.services.ReplicatedStorage.JABBY_REMOTES
	local scheduler = client.jabby.scheduler.create()
	client.jabby.register({ name = "client", applet = client.jabby.applets.scheduler, configuration = { scheduler = scheduler } })
	local id = #client.get("server/public")
	local system = scheduler:register_system()
	-- a player without permission, relayed by the server to this client
	local other = H.player("Other")
	H.fire(folder.create_watch.OnClientEvent, { host = other, from_vm = 0, to_vm = 0 }, id, system, 31337)
	frames(2)
	other:Destroy()
	eq(scheduler.system_watches[system], nil)
end)

test("bug/ping-drops-its-arguments", function()
	local ping = server.get("modules/remotes").ping
	local seen
	local connection = ping:connect(function(...)
		seen = select("#", ...)
	end)
	H.fire(H.services.ReplicatedStorage.JABBY_REMOTES.ping.OnServerEvent, me, { host = "server", from_vm = 0 }, table.unpack(table.create(500, 1)))
	connection.disconnect()
	eq(seen, 1)
end)

test("bug/ping-only-answers-allowed-players", function()
	game_.allowed[me] = nil
	table.clear(H.remoteLog)
	H.fire(H.services.ReplicatedStorage.JABBY_REMOTES.ping.OnServerEvent, me, { host = "server", from_vm = 0 })
	frames(1)
	game_.allowed[me] = true
	eq(#H.remoteLog, 0)
end)

test("bug/scheduler-recursive-yielding-and-removed-systems", function()
	local scheduler = jabby.scheduler.create()
	local a = scheduler:register_system()
	local depth = 0
	local function recursive()
		depth += 1
		if depth < 3 then
			scheduler:run(a, recursive)
		end
	end
	scheduler:run(a, recursive)
	eq(#scheduler.system_frames[a], 3)
	for _ = 1, 2 do
		H.task.spawn(function()
			scheduler:run(a, function()
				H.task.wait(0.01)
			end)
		end)
	end
	frames(3)
	eq(#scheduler.system_frames[a], 5)
	scheduler:run(a, function()
		scheduler:remove_system(a)
	end)
	eq(scheduler.system_frames[a], nil)
end)

test("bug/watch-world-registered-twice", function()
	local world = register_world()
	register_world({ world = world })
	local scheduler, id = register_scheduler()
	local system = scheduler:register_system()
	local e, value = world:entity(), named(world, "Value")
	local set = world.set
	next_watch += 1
	remotes.create_watch:fire(to_server, id, system, next_watch)
	remotes.start_record_watch:fire(to_server, next_watch)
	frames(1)
	scheduler:run(system, function()
		world:set(e, value, 1)
	end)
	local _, data = next(scheduler.system_watches[system])
	eq(#data.watch.frames[1].types, 1)
	eq(world.set, set)
	remotes.remove_watch:fire(to_server, next_watch)
	frames(1)
end)

test("bug/watch-set-nil", function()
	watched(function(world, scheduler, system, get)
		local value = named(world, "Value")
		local e = world:entity()
		scheduler:run(system, function()
			world:set(e, value, 1)
			pcall(world.set, world, e, value, nil)
			world:set(e, value, 3)
		end)
		eq(get(1).values[3], "3")
	end)
end)

test("bug/watch-pairs-have-names", function()
	watched(function(world, scheduler, system, get)
		local a, b = tagged(world, "A"), tagged(world, "B")
		local e = world:entity()
		scheduler:run(system, function()
			world:add(e, jecs.pair(a, b))
		end)
		eq(get(1).component[1], "(A, B)")
	end)
end)

test("bug/watch-start-and-stop-in-one-frame", function()
	local scheduler, id = register_scheduler()
	local system = scheduler:register_system()
	next_watch += 1
	remotes.create_watch:fire(to_server, id, system, next_watch)
	frames(1)
	remotes.start_record_watch:fire(to_server, next_watch)
	remotes.stop_watch:fire(to_server, next_watch)
	frames(1)
	eq(scheduler.system_watches[system][1].active, false)
	remotes.remove_watch:fire(to_server, next_watch)
	frames(1)
end)

test("bug/watch-system-that-runs-twice-a-frame", function()
	local scheduler, id = register_scheduler()
	local system = scheduler:register_system()
	next_watch += 1
	remotes.create_watch:fire(to_server, id, system, next_watch)
	remotes.connect_watch:fire(to_server, next_watch)
	remotes.start_record_watch:fire(to_server, next_watch)
	frames(1)
	local results = listen("update_overview")
	for _ = 1, 3 do
		scheduler:run(system, function() end)
		scheduler:run(system, function() end)
		frames(1)
	end
	local seen = {}
	for _, message in results do
		seen[message[3]] = true
	end
	deepEq(seen, { true, true, true, true, true, true })
	remotes.remove_watch:fire(to_server, next_watch)
	frames(1)
end)

test("bug/scheduler-sends-every-frame", function()
	local scheduler, id = register_scheduler()
	local system = scheduler:register_system()
	for _ = 1, 60 do
		scheduler:run(system, function() end)
	end
	local results = listen("scheduler_system_update")
	remotes.request_scheduler:fire(to_server, id)
	frames(1)
	eq(#results <= 2, true, "no burst for a new client")
	table.clear(results)
	for _ = 1, 5 do
		scheduler:run(system, function() end)
	end
	frames(1)
	eq(#results, 5)
	remotes.disconnect_scheduler:fire(to_server, id)
	frames(1)
end)

test("bug/scheduler-forgets-old-changes", function()
	local scheduler, id = register_scheduler()
	for _ = 1, 50 do
		scheduler:remove_system(scheduler:register_system())
	end
	scheduler:register_system()
	local results = listen("scheduler_system_static_update")
	remotes.request_scheduler:fire(to_server, id)
	frames(2)
	eq(#results, 1)
	remotes.disconnect_scheduler:fire(to_server, id)
	frames(1)
end)

test("bug/closed-windows-leave-no-scheduler", function()
	local _, id = register_world()
	local function count()
		local n = 0
		for _ in client.jabby.scheduler.schedulers do
			n += 1
		end
		return n
	end
	local before = count()
	for _ = 1, 3 do
		app("entity", props(id, { entity = 1 }), function() end)
	end
	eq(count(), before)
end)

test("bug/lon-objects-are-kept", function()
	local class = { __index = {}, __iter = function()
		return next, { z = 9 }
	end }
	local object = setmetatable({ a = 1 }, class)
	local old = { o = object, n = 1 }
	local value = parse(lon.output(old, true, false), old)
	eq(value.o, object)
	eq(value.n, 1)
	local copy = parse("{a = 2}", object)
	eq(copy.a, 2)
	eq(getmetatable(copy), class)
	eq(lon.output(object, false), "{ a = 1, }")
end)

test("bug/lon-keys", function()
	local fn, part, key = function() end, H.instance("Part", "Some"), {}
	local old = { x = { [fn] = 1 }, y = { [part] = 2 }, z = { [key] = 3 }, ["true"] = 4, ["nil"] = 5 }
	deepEq(round(old), old)
	eq(round(old).x, old.x)
end)

test("bug/lon-precision", function()
	local range = roblox.NumberRange.new(0, 16777215)
	eq(round(range), range)
	local color = roblox.Color3.new(0.5, 0.123, 1)
	local copy = round(color)
	eq(math.abs(copy.R - 0.5) < 1e-6 and math.abs(copy.G - 0.123) < 1e-6, true)
	eq(lon.output(roblox.Color3.fromRGB(255, 0, 10)), 'Color3.fromHex("ff000a")')
	local keypoint = roblox.NumberSequenceKeypoint
	local sequence = roblox.NumberSequence.new({ keypoint.new(0, 1, 0.5), keypoint.new(1, 2, 0) })
	eq(round(sequence).Keypoints[1].Envelope, 0.5)
end)

test("bug/lon-text-after-the-value", function()
	for _, text in { "10 + 5", "0x10", "1_000", "5-3", "{} {}", "5 =" } do
		throws(function()
			parse(text)
		end)
	end
	eq(parse("5 # five"), 5)
	eq(parse(" 5 \n"), 5)
end)

test("bug/lon-large-tables", function()
	local large = {}
	for i = 1, 2000 do
		large[`key{i}`] = i
	end
	deepEq(round(large), large)
	eq(#lon.output(large, true, true) < 9000, true)
end)

test("lon/errors-leave-no-state", function()
	local old = { [string.rep("k", 3000)] = { function() end } }
	pcall(lon.output, old, true, false)
	pcall(lon.output, old, true, true)
	local part = H.instance("Part", "Some")
	eq(lon.output({ p = part }, false, false), '{ p = old["p"], }')
	deepEq(round(old), old)
end)

test("bug/parser-names-with-digits", function()
	eq(query_parser("Position2D")[1].value.name, "Position2D")
	eq(query_parser("A1, #B2")[2].value.name, "B2")
end)

test("bug/parser-missing-comma-after-a-pair", function()
	for _, text in { "(A, B) C", "(A, B) !C", "A, (B, C) D", "A, $", "A, #", "!" } do
		throws(function()
			query_parser(text)
		end)
	end
	eq(#query_parser("(A, B), C"), 2)
end)

test("bug/entity-edits-what-it-lists", function()
	local world, id = register_world()
	local spaced, unnamed = named(world, "My Comp"), world:component()
	local e = world:entity()
	world:set(e, spaced, 1)
	world:set(e, unnamed, 2)
	local updates, replies = listen("inspect_entity_update"), listen("return_component")
	local inspect_id = inspect(id, e)
	frames(1)
	local changes = {}
	for _, message in updates do
		if message[2] == inspect_id then
			changes[message[3]] = "7"
			remotes.get_component:fire(to_server, inspect_id, message[3])
		end
	end
	frames(1)
	local values = {}
	for _, reply in replies do
		table.insert(values, reply[4])
	end
	table.sort(values)
	deepEq(values, { "1", "2" })
	remotes.update_entity:fire(to_server, inspect_id, changes)
	frames(1)
	eq(world:get(e, spaced), 7)
	eq(world:get(e, unnamed), 7)
	stop_inspect(inspect_id)
end)

test("bug/one-bad-message-does-not-stop-the-rest", function()
	local world, id = register_world()
	local value = named(world, "Value")
	local e = world:entity()
	world:set(e, value, 1)
	remotes.inspect_entity:fire(to_server, id, "text", 1)
	local q = query(id, "Value", "a", {})
	remotes.update_inspect_settings:fire(to_server, 1, 5)
	remotes.send_mouse_pointer:fire(to_server, id, 1, 2)
	local results = listen("inspect_entity_update")
	local inspect_id = inspect(id, e)
	frames(2)
	eq(results[#results][3], "Value")
	stop(q)
	stop_inspect(inspect_id)
	stop_inspect(1)
end)

test("bug/loop-isolates-systems", function()
	local world = jecs.world()
	local e = world:entity()
	local value = named(world, "Value")
	world:set(e, value, 1)
	local _, id = register_world({
		world = world,
		get_entity_from_part = function()
			error("user code")
		end,
	})
	H.raycast = { Instance = H.instance("Part", "P") }
	remotes.send_mouse_pointer:fire(to_server, id, Vector3.zero, Vector3.zero)
	local results = listen("inspect_entity_update")
	remotes.inspect_entity:fire(to_server, id, e, 4711)
	H.step(1 / 60)
	H.raycast = nil
	H.takeErrors()
	eq(#results > 0, true)
	stop_inspect(4711)
end)

test("bug/registry-request-and-close-in-one-frame", function()
	local world, id = register_world()
	world:set(world:entity(), named(world, "Value"), {}) -- tables are sent every frame
	local results = listen("update_query_result")
	local q = query(id, "Value")
	remotes.disconnect_query:fire(to_server, q)
	frames(1)
	table.clear(results)
	frames(2)
	eq(#results, 0)
end)

test("bug/registry-refresh-sends-everything", function()
	local world, id = register_world()
	world:set(world:entity(), named(world, "Value"), 1)
	local results = listen("update_query_result")
	local q = query(id, "Value")
	frames(2)
	table.clear(results)
	remotes.refresh_results:fire(to_server, q)
	frames(1)
	deepEq(columns_of(results, q)[2], { "Value", "1" })
	stop(q)
end)

test("bug/registry-window-pick-off", function()
	local world = jecs.world()
	local part = H.instance("Part", "Target")
	local e = world:entity()
	local _, id = register_world({ world = world, entities = { [part] = e } })
	H.raycast = { Instance = part }
	app("registry", props(id), function(window)
		local highlight = window:FindFirstChildWhichIsA("Highlight", true)
		local pick
		for _, child in window:GetDescendants() do
			if child:IsA("ImageLabel") and child.Image == "rbxassetid://10734898355" then
				pick = child.Parent
			end
		end
		H.fire(pick.Activated)
		frames(3)
		eq(highlight.Adornee, part)
		H.fire(pick.Activated)
		frames(3)
		eq(highlight.Adornee, nil)
	end)
	H.raycast = nil
end)

test("bug/registry-window-new-query-starts-at-page-1", function()
	local world, id = register_world()
	local value, other = named(world, "Value"), named(world, "Other")
	for i = 1, 100 do
		world:set(world:entity(), value, i)
	end
	world:set(world:entity(), other, 1)
	app("registry", props(id), function(window)
		local box = window:FindFirstChildWhichIsA("TextBox", true)
		local function search(text)
			box.Text = text
			H.fire(box.FocusLost, true)
			frames(40)
		end
		search("Value")
		click(window, "Next")
		click(window, "Next")
		frames(3)
		eq(has(window, "from: 41"), true)
		search("Other")
		eq(has(window, "from: 1\t"), true)
	end)
end)

test("bug/entity-window-late-reply", function()
	local world, id = register_world()
	local e = world:entity()
	table.clear(H.remoteLog)
	world:set(e, named(world, "A"), "from a")
	world:set(e, named(world, "B"), "from b")
	app("entity", props(id, { entity = e }), function(window)
		H.fire(window:FindFirstChild("B", true).Activated)
		frames(3)
		local box = window:FindFirstChild("Text Editor", true):FindFirstChildWhichIsA("TextBox", true)
		eq(box.Text, '"from b"')
		for _, entry in H.remoteLog do
			if entry.remote.Name == "return_entity_component" then
				remotes.return_component:fire({ host = me, to_vm = 0 }, entry.args[2], "A", '"from a"')
				H.fire(entry.remote.OnClientEvent, entry.args[1], entry.args[2], "A", '"from a"')
				break
			end
		end
		frames(1)
		eq(box.Text, '"from b"')
	end)
end)

test("bug/entity-window-cancelled-addition", function()
	local world, id = register_world()
	named(world, "Health")
	local e = world:entity()
	app("entity", props(id, { entity = e }), function(window)
		click(window, "Add Component")
		frames(2)
		window:FindFirstChild("Add Component", true):FindFirstChildWhichIsA("TextBox", true).Text = "Health"
		click(window, "Edit")
		frames(3)
		click(window, "Save Changes")
		frames(1)
		eq(has(window, "Health"), true)
		click(window, "Cancel changes")
		frames(1)
		eq(has(window, "Health"), false)
	end)
end)

test("bug/spawn-app-returns-its-closer", function()
	local close = spawn_app(apps.home, nil)
	frames(1)
	close()
	spawn_app(apps.home, nil)
	client.ui.unmount_all()
	eq(gui:FindFirstChild("Home"), nil)
end)

test("bug/horizontal-scroller-unused-columns", function()
	local scroller = client.get("client/components/virtualscroller_horizontal")
	local max_items = client.vide.source(1000)
	local destroy, frame = client.vide.root(function()
		return scroller({
			item = function(index)
				return client.vide.create("TextLabel")({
					Text = function()
						return tostring(index())
					end,
				})
			end,
			item_size = 10,
			max_items = max_items,
		})
	end)
	local function columns()
		local list = {}
		for _, child in frame:GetChildren() do
			if child:FindFirstChild("Item") then
				table.insert(list, child)
			end
		end
		return list
	end
	frame.AbsoluteSize = Vector2.new(400, 50)
	frame.AbsoluteSize = Vector2.new(200, 50)
	eq(#columns(), 28)
	max_items(2)
	local parked = 0
	for _, column in columns() do
		if column.Position.Y.Offset == -1000 then
			parked += 1
		end
	end
	eq(parked, 26)
	destroy()
end)

test("bug/scheduler-announces-systems-without-settings", function()
	local scheduler, id = register_scheduler()
	remotes.request_scheduler:fire(to_server, id)
	frames(1)
	local results = listen("scheduler_system_static_update")
	scheduler:register_system()
	frames(1)
	eq(#results, 1)
	remotes.disconnect_scheduler:fire(to_server, id)
	frames(1)
end)

test("bug/registry-two-windows-pick", function()
	local world, id = register_world()
	local _ = world
	local function pick(window)
		for _, child in window:GetDescendants() do
			if child:IsA("ImageLabel") and child.Image == "rbxassetid://10734898355" then
				H.fire(child.Parent.Activated)
			end
		end
		frames(1)
	end
	app("registry", props(id), function(one)
		pick(one)
		app("registry", props(id), function(two)
			pick(two)
		end)
		eq(next(game_.actions) ~= nil, true)
	end)
	eq(next(game_.actions), nil)
end)

test("bug/lon-keeps-no-values", function()
	local weak = setmetatable({}, { __mode = "v" })
	weak[1] = { a = { b = 1 } }
	lon.compile(lon.parse(lon.output(weak[1], true, false)), { old = weak[1] })
	H.collect()
	eq(weak[1], nil)
end)

known("fix/watch-records-nested-runs-once", "found by review: the hooks of the outer run were removed by a nested one", function()
	watched(function(world, scheduler, system, get)
		local tag = tagged(world, "Tag")
		local a, b, c = world:entity(), world:entity(), world:entity()
		scheduler:run(system, function()
			world:add(a, tag)
			scheduler:run(system, function()
				world:add(b, tag)
			end)
			world:add(c, tag)
		end)
		deepEq(get(1).entities, { a, b, c })
		local add = world.add
		pcall(scheduler.run, scheduler, system, function()
			error("boom")
		end)
		eq(world.add, add, "hooks are gone right after the error")
	end)
end)

known("fix/registry-refresh-after-a-delete", "found by review: a refresh forgot the rows the client still had", function()
	local world, id = register_world()
	local value = named(world, "Value")
	local a, b = world:entity(), world:entity()
	world:set(a, value, 1)
	world:set(b, value, 2)
	local results = listen("update_query_result")
	local q = query(id, "Value")
	frames(2)
	world:delete(b)
	remotes.refresh_results:fire(to_server, q)
	frames(2)
	deepEq(columns_of(results, q), { { "id", tostring(a) }, { "Value", "1" } })
	stop(q)
end)

known("fix/lon-protected-metatables", "found by review: the __metatable token was taken for the metatable", function()
	local object = setmetatable({ a = 1 }, {
		__index = function()
			return "from index"
		end,
		__metatable = {},
	})
	eq(lon.output(object, false, false), "old")
	eq(round(object), object)
	eq(getmetatable(parse("{a = 2}", object)), nil)
end)

known("fix/lon-previews-are-capped", "found by review: one long value passed the limit", function()
	eq(#lon.output({ a = string.rep("x", 25000) }, true, true) < 9000, true)
	eq(#lon.output({ a = string.rep("x", 25000) }, true, false) > 25000, true)
	eq(lon.output(string.rep("x", 10), true, true), '"xxxxxxxxxx"')
end)

known("bug/net-discovery-needs-a-permitted-side", "upstream bug: everybody can make the server and other clients work", function()
	local other, third = H.player("Other"), H.player("Third")
	local ping = H.services.ReplicatedStorage.JABBY_REMOTES.ping
	local function relayed(from, to)
		table.clear(H.remoteLog)
		H.fire(ping.OnServerEvent, from, { host = to, from_vm = 0 })
		return #H.remoteLog
	end
	eq(relayed(other, third), 0)
	eq(relayed(other, me), 1, "an answer to a player with permission")
	eq(relayed(me, other), 1)
	local seen = 0
	local connection = server.get("modules/remotes").ping:connect(function()
		seen += 1
	end)
	relayed(other, "server")
	eq(seen, 0)
	connection.disconnect()
	other:Destroy()
	third:Destroy()
end)

known("bug/ids-belong-to-their-player", "upstream bug: any permitted player can close or change what another one opened", function()
	local world, id = register_world()
	local value = named(world, "Value")
	local e = world:entity()
	world:set(e, value, {})
	local scheduler, scheduler_id = register_scheduler()
	local system = scheduler:register_system()
	local q, inspect_id = query(id, "Value"), inspect(id, e)
	next_watch += 1
	local watch = next_watch
	remotes.create_watch:fire(to_server, scheduler_id, system, watch)
	remotes.start_record_watch:fire(to_server, watch)
	frames(1)
	local other = H.player("Other")
	game_.allowed[other] = true
	local function fire(name, ...)
		H.fire(H.services.ReplicatedStorage.JABBY_REMOTES[name].OnServerEvent, other, { host = "server", from_vm = 0, to_vm = 0 }, ...)
	end
	fire("disconnect_query", q)
	fire("stop_inspect_entity", inspect_id)
	fire("delete_entity", inspect_id)
	fire("update_entity", inspect_id, { Value = "5" })
	fire("stop_watch", watch)
	fire("remove_watch", watch)
	fire("create_watch", scheduler_id, system, watch)
	fire("inspect_entity", id, e, inspect_id)
	fire("replicate_query", id, q, "Value")
	frames(1)
	other:Destroy()
	frames(1)
	deepEq(world:get(e, value), {})
	eq(#scheduler.system_watches[system], 1)
	eq(scheduler.system_watches[system][1].active, true)
	local results, updates = listen("update_query_result"), listen("inspect_entity_update")
	world:set(e, value, { a = 1 })
	frames(1)
	eq(#results > 0 and #updates > 0, true)
	stop(q)
	stop_inspect(inspect_id)
	remotes.remove_watch:fire(to_server, watch)
	frames(1)
end)

known("bug/entity-edits-pairs-it-lists", "upstream bug: names with spaces inside a pair are not quoted", function()
	local world, id = register_world()
	local relation, target = named(world, "Has space"), tagged(world, "Target")
	local e = world:entity()
	world:set(e, jecs.pair(relation, target), 4)
	local updates, replies = listen("inspect_entity_update"), listen("return_component")
	local inspect_id = inspect(id, e)
	remotes.get_component:fire(to_server, inspect_id, updates[1][3])
	remotes.update_entity:fire(to_server, inspect_id, { [updates[1][3]] = "5" })
	frames(1)
	eq(replies[1][4], "4")
	eq(world:get(e, jecs.pair(relation, target)), 5)
	stop_inspect(inspect_id)
end)

known("bug/lon-physics-parameters-are-kept", "upstream bug: filters and IgnoreWater are lost", function()
	local params = H.globals.RaycastParams.new()
	params.FilterDescendantsInstances = { 1 }
	local old = { params = params, n = 1 }
	local value = round(old)
	eq(value.params, params)
	eq(value.n, 1)
end)

known("bug/registry-window-late-packets", "upstream bug: an older packet can overwrite a newer cell", function()
	local columns, from = client.vide.source({}), client.vide.source(1)
	local obtain = client.get("client/apps/registry/systems/obtain_query_data")
	local sent = listen("request_query")
	local destroy, step = client.vide.root(function()
		return obtain({
			host = me,
			vm = client.jabby.vm_id,
			id = 1,
			columns = columns,
			query = client.vide.source("Value"),
			paused = client.vide.source(false),
			refresh = client.vide.source(false),
			total_entities = function() end,
			from = from,
			upto = from,
		})
	end)
	step()
	local q = sent[#sent][3]
	for _, packet in { { 5, "new" }, { 4, "old" }, { 6, "newest" } } do
		remotes.update_query_result:fire({ host = me, to_vm = client.jabby.vm_id }, q, packet[1], 1, 2, packet[2])
		step()
		eq(columns()[1][2] ~= "old", true)
	end
	eq(columns()[1][2], "newest")
	destroy()
	frames(1)
end)

H.finish("test/tests.json")
