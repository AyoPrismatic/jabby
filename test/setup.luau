--!nocheck
-- One fake game for the spec and the benches: a server VM and a client VM with their own module
-- copies, joined by fake remotes. The client is H.localPlayer "Me". `options.src` picks another
-- copy of src.

local H = require("./harness")
local roblox = H.reflect()
local Vector2, Vector3, CFrame = roblox.Vector2, roblox.Vector3, roblox.CFrame

local mouse = { position = Vector2.new(100, 100) }
H.service("UserInputService", { "InputBegan", "InputChanged", "InputEnded" }, {
	GetMouseLocation = function()
		return mouse.position
	end,
	IsMouseButtonPressed = function()
		return false
	end,
	IsKeyDown = function()
		return false
	end,
}, { MouseIcon = "" })
H.service("GuiService", nil, {
	GetGuiInset = function()
		return Vector2.new(0, 36), Vector2.zero
	end,
}, { ReducedMotionEnabled = false })
local actions = {}
H.service("ContextActionService", nil, {
	BindAction = function(_, name, callback)
		actions[name] = callback
	end,
	UnbindAction = function(_, name)
		actions[name] = nil
	end,
})
H.service("CoreGui")

H.globals.debug = table.clone(H.globals.debug or debug)
for _, name in { "profilebegin", "profileend", "setmemorycategory", "resetmemorycategory" } do
	H.globals.debug[name] = function() end
end

local shared_table
H.service("SharedTableRegistry", nil, {
	GetSharedTable = function()
		return shared_table
	end,
})
H.globals.SharedTable = {
	increment = function(t, key, by) -- returns the value before the increment
		t[key] += by
		return t[key] - by
	end,
}

for class, _ in { GuiObject = true, LayerCollector = true } do
	H.classes[class] = H.classes[class]
		or { super = roblox.getReflectionDatabase():GetClass(class).Superclass, events = {}, props = {} }
	H.classes[class].props.AbsoluteSize = Vector2.new(400, 300)
	H.classes[class].props.AbsolutePosition = Vector2.new(10, 10)
end
H.classes.ScrollingFrame = {
	super = "GuiObject",
	events = {},
	props = { AbsoluteWindowSize = Vector2.new(400, 300), AbsoluteCanvasSize = Vector2.new(400, 900) },
}
function H.methods:GetGuiObjectsAtPosition()
	return {}
end

-- the world: H.raycast is what workspace:Raycast() returns
function H.methods:Raycast()
	return H.raycast
end
function H.methods:ViewportPointToRay()
	return { Origin = Vector3.zero, Direction = Vector3.new(0, 0, -1) }
end
H.globals.workspace = H.service("Workspace")
H.instance("Camera", "Camera", H.services.Workspace)
H.data[H.services.Workspace].props.CurrentCamera = H.services.Workspace.Camera

for _, class in { "OverlapParams", "RaycastParams" } do
	H.globals[class] = {
		new = function()
			local params = newproxy(true)
			local values = { CollisionGroup = "Default", MaxParts = 0, RespectCanCollide = false }
			getmetatable(params).__index, getmetatable(params).__newindex = values, values
			return H.setType(params, class)
		end,
	}
end

-- Each side has its own copy of a BindableEvent in the engine. Here the server connects first.
function H.methods:Fire(incoming, ...)
	local connection = self.Event.list[if incoming.host == "server" then 1 else 2]
	H.task.spawn(connection.fn, incoming, ...)
end

local me = H.player("Me")
H.localPlayer = me
H.services.Players.LocalPlayer = me
H.instance("PlayerGui", "PlayerGui", me)

local allowed = { [me] = true }
local count = 0

local function load(is_server, src)
	count += 1
	shared_table = {}
	H.env.server, H.env.client = is_server, not is_server
	local folder = H.instance("Folder", `{if is_server then "Server" else "Client"}{count}`, H.services.ReplicatedStorage)
	local packages = H.tree("Packages", "Packages", folder)
	local module = H.tree(src, "jabby", packages)
	local jabby = H.require(module)
	jabby.set_check_function(function(player)
		return allowed[player] == true
	end)
	return {
		jabby = jabby,
		module = module,
		packages = packages,
		jecs = H.require(packages.jecs),
		vide = H.require(packages.vide),
		get = function(path)
			local node = module
			for _, name in string.split(path, "/") do
				node = node[name]
			end
			return H.require(node)
		end,
	}
end

return function(options)
	options = options or {}
	local src = options.src or "src"
	local remotes = H.services.ReplicatedStorage:FindFirstChild("JABBY_REMOTES")
	if remotes then
		remotes.Parent = nil -- the last game keeps using it
	end
	local server = load(true, src)
	local client = load(false, src)
	client.ui = client.jabby.obtain_client()
	client.pebble = H.require(client.packages.pebble)
	client.vide.step(0) -- disconnects Vide's own Heartbeat connection
	client.vide.strict = options.strict == true
	H.env.server, H.env.client = true, true -- one clock drives both

	local function frames(n)
		for _ = 1, n or 1 do
			H.step(1 / 60)
			client.vide.step(1 / 60)
		end
	end
	return {
		H = H,
		server = server,
		client = client,
		frames = frames,
		me = me,
		allowed = allowed,
		mouse = mouse,
		actions = actions,
		gui = me.PlayerGui,
	}
end
