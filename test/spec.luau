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
local function listen(name)
	local list = {}
	local connection = remotes[name]:connect(function(...)
		table.insert(list, table.pack(...))
	end)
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
	for _, text in { "", "{", "{1", "\"a", "{a = }", "@", "5 =" } do
		eq(pcall(parse, text) and text ~= "5 =", false, text)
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

known("bug/registry-last-row", "upstream bug: the rows 2 to 26 are filled, 1 to 25 are sent", function()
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

known("bug/registry-smaller-page", "upstream bug: rows of the larger page stay", function()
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

known("bug/registry-validates-both-sides", "upstream bug: a valid left side skips the check of the right side", function()
	local world, id = register_world()
	named(world, "Child")
	local results = listen("validate_result")
	remotes.validate_query:fire(to_server, id, "(Child, Nope)")
	frames(1)
	deepEq({ results[1][5], results[1][6] }, { false, "unknown component called Nope" })
end)

known("bug/registry-query-without-values", "upstream bug: world:query() without ids errors every frame", function()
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

known("bug/registry-large-tables-fit-the-remote", "upstream bug: the length is never counted, the unreliable remote drops over 900 bytes", function()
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

known("bug/registry-huge-page", "upstream bug: the loop runs to the requested row, however large", function()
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

known("bug/registry-deleted-pair-target", "upstream bug: a misplaced parenthesis only checks the second half of a pair", function()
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

known("bug/entity-edit-an-unsaved-change", "upstream bug: the reply carries the id, the client looks up the name", function()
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

known("bug/entity-unknown-component", "upstream bug: the component is read before it is checked", function()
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

known("bug/entity-unknown-inspector", "upstream bug: a late message for a closed window indexes nil, and the queue repeats it forever", function()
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

known("bug/watch-delete-and-clear", "upstream bug: the placeholder for `no component` is read as an id", function()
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

known("bug/watch-unhooks-after-an-error", "upstream bug: a throwing system keeps its hooks on the world", function()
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

known("bug/watch-unknown-ids", "upstream bug: messages for unknown schedulers or watches error, and the queue repeats them forever", function()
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

known("bug/net-bad-targets-leave-nothing", "upstream bug: the target is used as a table key before it is checked", function()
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

known("bug/net-departed-players", "upstream bug: queries, inspectors, schedulers and watches of players who left run forever", function()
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
	eq(scheduler.system_watches[system][1], nil, "watch")
end)

known("bug/home-updates-once-per-client", "upstream bug: duplicates are compared by table, and the loop returns at the first one", function()
	for _ = 1, 3 do
		remotes.bind_to_server_core:fire(to_server)
	end
	frames(1)
	local results = listen("update_server_data")
	register_world()
	frames(1)
	eq(#results, 1)
end)

known("bug/closed-windows-stop-listening", "upstream bug: every closed window keeps collecting all messages", function()
	local _, id = register_world()
	local _, scheduler_id = register_scheduler()
	app("home", nil, function() end)
	app("registry", props(id), function() end)
	app("entity", props(id, { entity = 1 }), function() end)
	app("scheduler", props(scheduler_id), function() end)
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

known("bug/pick-highlights-the-registered-part", "upstream bug: the part moves one parent too far", function()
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

known("bug/lon-strings-survive", "upstream bug: the backslash itself is unescaped, not the character after it", function()
	for _, value in { 'a"b', "a\nb", "a\\b", "\t", "a\\", "line\r\nline", "\0", "'" } do
		eq(round(value), value)
	end
	eq(query_parser([["a\"b"]])[1].value.name, 'a"b')
end)

known("bug/lon-nested-calls", "upstream bug: all calls share one argument table", function()
	local a, b = Vector3.new(1, 2, 3), Vector3.new(4, 5, 6)
	client.get("modules/lon")
	local value = parse("{Vector3.new(1, 2, 3), NumberRange.new(1, 2)}")
	eq(value[1], a)
	local region = parse("CFrame.fromMatrix(Vector3.new(1, 2, 3), Vector3.new(1, 0, 0), Vector3.new(0, 1, 0), Vector3.new(0, 0, 1))")
	eq(region.Position, a)
	local _ = b
end)

known("bug/lon-numbers", "upstream bug: exponents with a sign can't be read, inf and nan remove the component", function()
	for _, value in { 1e-5, 1e100, -2.5e-7, math.huge, -math.huge } do
		eq(round(value), value)
	end
	local nan = round(0 / 0)
	eq(type(nan) == "number" and nan ~= nan, true)
end)

known("bug/lon-cframe-and-brickcolor", "upstream bug: the output has no closing bracket or no quotes", function()
	local cframe = CFrame.new(1, 2, 3) * CFrame.Angles(0.5, 1, 0)
	local text = lon.output(cframe, true, false)
	local value = parse(text)
	eq((value.Position - cframe.Position).Magnitude < 1e-3 and (value.XVector - cframe.XVector).Magnitude < 1e-3, true, text)
	eq(round(CFrame.new(1, 2, 3)), CFrame.new(1, 2, 3))
	eq(round(roblox.BrickColor.new("Really red")), roblox.BrickColor.new("Really red"))
end)

known("bug/lon-a-typo-does-not-remove", "upstream bug: an unknown name is nil, and nil removes the component", function()
	throws(function()
		parse("flase")
	end, "flase")
	eq(parse("{a = nil}").a, nil)
	eq(parse("old"), nil)
end)

known("bug/lon-shared-and-cyclic-tables", "upstream bug: only a direct child can point back, and to the wrong table", function()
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

known("bug/parser-unfinished-relationship", "upstream bug: (A, B without a closing bracket is read as B", function()
	throws(function()
		query_parser("(A, B")
	end)
end)

known("bug/scheduler-search-with-a-broken-pattern", "upstream bug: a malformed pattern errors in every row", function()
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

known("bug/scheduler-systems-that-never-ran", "upstream bug: 0 / 0, the sizes and texts are NaN", function()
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

known("bug/scheduler-removed-system", "upstream bug: rows of a removed system index nil", function()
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

known("bug/scheduler-duplicate-frames", "upstream bug: a frame that arrives twice is added twice", function()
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

known("bug/registry-window-bad-page-numbers", "upstream bug: 0 rows or page -3 are accepted", function()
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

known("bug/entity-window-new-component-shows", "upstream bug: the component list isn't notified", function()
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

known("bug/entity-window-deletes-once", "upstream bug: the delete message is sent every frame", function()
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

known("bug/queue-keeps-messages", "upstream bug: messages added while iterating are cleared, nil arguments cut the rest off", function()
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

known("bug/convert-units-tiny", "upstream bug: below 1e-12 there is no prefix", function()
	local convert = client.get("modules/convert_units")
	eq(convert("s", 0.0015), "1.5ms")
	eq(convert("s", 0), "0 s")
	eq(type(convert("s", 1e-20)), "string")
	eq(type(convert("s", 1e20)), "string")
end)

H.finish("test/tests.json")
