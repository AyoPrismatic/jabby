--!nocheck
-- A/B bench, medians: BASE=<directory with another copy of src> vs src. From the repo root after
-- `wally install`: `BASE=<dir> lune run test/benches/review_bench [case filter]`. Both copies use
-- the same dependencies. Instances and remotes are fakes, so shares are those of the Luau side.

local process = require("@lune/process")
local setup = require("../setup")

local function load(src)
	local post = require("../harness").services.RunService.PostSimulation
	local before = #post.list
	local self = setup({ src = src })
	self.public = self.server.get("server/public")
	self.remotes = self.client.get("modules/remotes")
	self.lon = self.server.get("modules/lon")
	-- the bench drives the loops itself, the first connection is the server's
	local loops = {}
	for i = #post.list, before + 1, -1 do
		table.insert(loops, 1, post.list[i].fn)
		post.list[i]:Disconnect()
	end
	self.server_frame = function()
		loops[1](1 / 60)
	end
	self.client_frame = function()
		local heartbeat = self.H.data[self.H.services.RunService].events.Heartbeat
		if heartbeat then
			self.H.fire(heartbeat, 1 / 60)
		end
	end
	self.to_server = { host = "server", to_vm = self.server.jabby.vm_id }
	self.props = function(id, extra)
		local out = { host = "server", vm = self.server.jabby.vm_id, id = id }
		for key, value in extra or {} do
			out[key] = value
		end
		return out
	end
	return self
end
local base, now = load(process.env.BASE or "src"), load("src")
local H = now.H
local function none() end

local function world_with(impl, entities, value)
	local jabby, jecs = impl.server.jabby, impl.server.jecs
	local world = jecs.world()
	local component = world:component()
	world:set(component, jecs.Name, "Value")
	local first
	for i = 1, entities do
		local e = world:entity()
		first = first or e
		world:set(e, component, value(i))
	end
	jabby.register({ name = "w", applet = jabby.applets.world, configuration = { world = world } })
	return world, #impl.public, first, component
end
local function scheduler_with(impl, systems)
	local jabby = impl.server.jabby
	local scheduler = jabby.scheduler.create()
	local ids = {}
	for i = 1, systems do
		ids[i] = scheduler:register_system({ name = `system {i}`, phase = `phase {i % 5}` })
	end
	jabby.register({ name = "s", applet = jabby.applets.scheduler, configuration = { scheduler = scheduler } })
	return scheduler, #impl.public, ids
end

H.bench(base, now, {
	{
		"scheduler:run x20000",
		function(impl)
			local scheduler, _, ids = scheduler_with(impl, 20)
			return { scheduler = scheduler, ids = ids }
		end,
		function(_, state)
			for _ = 1, 1000 do
				for _, id in state.ids do
					state.scheduler:run(id, none, 1, 2)
				end
			end
		end,
	},
	{
		"server loop without clients, 1000 frames",
		none,
		function(impl)
			for _ = 1, 1000 do
				impl.server_frame()
			end
		end,
	},
	{
		"query over 5000 entities, 30 frames",
		function(impl)
			local _, id = world_with(impl, 5000, function(i)
				return i
			end)
			impl.remotes.request_query:fire(impl.to_server, id, 77, "Value")
			impl.server_frame()
		end,
		function(impl)
			for _ = 1, 30 do
				impl.server_frame()
			end
			impl.remotes.disconnect_query:fire(impl.to_server, 77)
			impl.server_frame()
		end,
	},
	{
		"inspect an entity with a table of 100, 200 frames",
		function(impl)
			local _, id, e = world_with(impl, 1, function()
				local list = {}
				for i = 1, 100 do
					list[`key{i}`] = i
				end
				return list
			end)
			impl.remotes.inspect_entity:fire(impl.to_server, id, e, 78)
			impl.server_frame()
		end,
		function(impl)
			for _ = 1, 200 do
				impl.server_frame()
			end
			impl.remotes.stop_inspect_entity:fire(impl.to_server, 78)
			impl.server_frame()
		end,
	},
	{
		"scheduler window, 50 systems, 30 frames",
		function(impl)
			local scheduler, id, ids = scheduler_with(impl, 50)
			local close = impl.client.ui.spawn_app(impl.client.ui.apps.scheduler, impl.props(id))
			for _ = 1, 3 do
				impl.server_frame()
				impl.client_frame()
			end
			return { scheduler = scheduler, ids = ids, close = close }
		end,
		function(impl, state)
			for _ = 1, 30 do
				for _, id in state.ids do
					state.scheduler:run(id, none)
				end
				impl.server_frame()
				impl.client_frame()
			end
			state.close()
			impl.server_frame()
		end,
	},
	{
		"system window, frame with 300 changes after 1000 frames",
		none,
		function(impl)
			local vide = impl.client.vide
			local per_frame, changes = {}, { types = {}, entities = {}, component = {}, values = {} }
			for i = 1, 1000 do
				per_frame[i] = i % 7
			end
			for i = 1, 300 do
				for _, column in changes do
					column[i] = `x{i}`
				end
			end
			local per_frame_data, shown = vide.source(per_frame), vide.source(changes)
			local destroy, window = vide.root(function()
				return impl.client.get("client/apps/system/watch_tracker")({
					host = "server",
					recording = vide.source(false),
					watching_frame = vide.source(1),
					per_frame_data = per_frame_data,
					changes = shown,
				})
			end)
			for _, child in window:GetDescendants() do
				if child.ClassName == "ScrollingFrame" then
					child.AbsoluteSize = require("@lune/roblox").Vector2.new(400, 320)
				end
			end
			for i = 1, 5 do
				per_frame[1000 + i] = i
				per_frame_data(per_frame)
				shown(changes)
			end
			destroy()
		end,
	},
	{
		"registry window, 20 rows, 30 frames of changes",
		function(impl)
			local world, id, _, component = world_with(impl, 100, function(i)
				return i
			end)
			local close = impl.client.ui.spawn_app(impl.client.ui.apps.registry, impl.props(id))
			local window = impl.gui:GetChildren()[#impl.gui:GetChildren()]
			local box = window:FindFirstChildWhichIsA("TextBox", true)
			box.Text = "Value"
			H.fire(box.FocusLost, true)
			for _ = 1, 3 do
				impl.client_frame()
				impl.server_frame()
			end
			return { world = world, component = component, close = close }
		end,
		function(impl, state)
			for i = 1, 30 do
				for e in state.world:query(state.component):iter() do
					state.world:set(e, state.component, i)
				end
				impl.server_frame()
				impl.client_frame()
			end
			state.close()
			impl.server_frame()
		end,
	},
	{
		"lon: write and read a table of 300",
		function()
			local t = {}
			for i = 1, 100 do
				t[i] = { name = `name {i}`, n = i / 3, ok = true }
			end
			return t
		end,
		function(impl, t)
			local text = impl.lon.output(t, true, false)
			impl.lon.compile(impl.lon.parse(string.sub(text, 1, 0) .. "{a = 1, b = {1, 2, 3}, c = \"text\"}"), { tag = none })
		end,
	},
}, 11)
