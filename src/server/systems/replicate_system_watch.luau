--[[

Handles the API for the system watch.
Users will be able to add watches to their systems to track changes.

Users will be able to learn about what actions a system performs on a jecs world
through this.

Hooked API's:

component()
entity()
remove()
clear()
delete()
add()
set()

]]

local Players = game:GetService("Players")

local jecs = require(script.Parent.Parent.Parent.Parent.jecs)
local hash_connector = require(script.Parent.Parent.Parent.modules.hash_connector)
local lon = require(script.Parent.Parent.Parent.modules.lon)
local queue = require(script.Parent.Parent.Parent.modules.queue)
local remotes = require(script.Parent.Parent.Parent.modules.remotes)
local reverse_connector = require(script.Parent.Parent.Parent.modules.reverse_connector)
local traffic_check = require(script.Parent.Parent.Parent.modules.traffic_check)
local types = require(script.Parent.Parent.Parent.modules.types)
local public = require(script.Parent.Parent.public)
local watch = require(script.Parent.Parent.watch)

local NIL = watch.NIL

local function get_name(world: any, id: any): any
	if jecs.IS_PAIR(id) then
		return `({get_name(world, jecs.pair_first(world, id))}, {get_name(world, jecs.pair_second(world, id))})`
	end
	return world:get(id, jecs.Name) or id
end

return function()

	local stored_watches = {}
	local owners = {}
	local sent_frames: {[number]: number} = {}
	local connected_watches = {}

	local function create_watch_for_id(
		scheduler: types.Scheduler,
		system: types.SystemId,
		watch_id: number
	)
		local watch = scheduler:create_watch_for_system(system)
		stored_watches[watch_id] = watch
	end

	local function send_watch_data_to(host: types.OutgoingConnector, watch_id: number, frame: number)
		local watch = stored_watches[watch_id]
		local data = watch and watch.watch.frames[frame]

		if not data then
			remotes.update_watch_data:fire(host, watch_id, frame, nil)
			return
		end

		local to_send = {
			types = data.types,
			entities = data.entities,
			component = table.clone(data.component),
			values = table.clone(data.values)
		}

		for idx, ctype in to_send.component do
			to_send.component[idx] = if ctype == NIL then ""
				else get_name(data.worlds[idx], ctype)
		end

		for idx, value in to_send.values do
			to_send.values[idx] = if value == NIL then "" else lon.output(value, false)
		end

		remotes.update_watch_data:fire(host, watch_id, frame, to_send :: any)
	end

	local function remove_watch_id(watch_id: number)
		if not stored_watches[watch_id] then return end
		stored_watches[watch_id].untrack()
		stored_watches[watch_id] = nil
		connected_watches[watch_id] = nil
		owners[watch_id] = nil
		sent_frames[watch_id] = nil
	end

	local function start_record_watch(watch_id: number)
		local watch = stored_watches[watch_id]
		if watch then watch.active = true end
	end

	local function stop_record_watch(watch_id: number)
		local watch = stored_watches[watch_id]
		if watch then watch.active = false end
	end

	local function connect_watch(host: types.OutgoingConnector, watch_id: number)
		local watch = stored_watches[watch_id]
		if not watch then return end

		connected_watches[watch_id] = connected_watches[watch_id] or {}
		connected_watches[watch_id][hash_connector(host)] = host

		for i, frame in watch.watch.frames do
			remotes.update_overview:fire(host, watch_id, i, #frame.types)
		end
	end

	local function disconnect_watch(host: types.OutgoingConnector, watch_id: number)
		if not connected_watches[watch_id] then return end
		connected_watches[watch_id][hash_connector(host)] = nil
	end

	local request_create_watch = queue(remotes.create_watch)	
	local request_remove_watch = queue(remotes.remove_watch)
	local request_watch_data = queue(remotes.request_watch_data)
	local request_recording = queue() -- starts and stops, in order
	remotes.start_record_watch:connect(function(from, watch_id)
		request_recording:add(from, watch_id, true)
	end)
	remotes.stop_watch:connect(function(from, watch_id)
		request_recording:add(from, watch_id, false)
	end)
	local request_connect_watch = queue(remotes.connect_watch)
	local request_disconnect_watch = queue(remotes.disconnect_watch)
	local player_removing = queue(Players.PlayerRemoving)
	-- local set_lon_enabled = queue(remotes.set_lon_enabled)

	--- watches belong to the player who created them
	local function allowed(from: types.IncomingConnector, watch_id: number)
		return traffic_check.check_no_wl(from.host) and (owners[watch_id] == nil or owners[watch_id] == from.host)
	end

	return function()

		for from, scheduler_id, system, watch_id in request_create_watch:iter() do
			if not allowed(from, watch_id) then continue end
			local scheduler = public[scheduler_id]

			if scheduler == nil or scheduler.class_name ~= "Scheduler" then continue end
			if not scheduler.valid_system_ids[system] then continue end
			
			remove_watch_id(watch_id)
			create_watch_for_id(scheduler, system, watch_id)
			owners[watch_id] = from.host
		end

		for from, watch_id, recording in request_recording:iter() do
			if not allowed(from, watch_id) then continue end
			if recording then start_record_watch(watch_id) else stop_record_watch(watch_id) end
		end

		for from, watch_id in request_remove_watch:iter() do
			if not allowed(from, watch_id) then continue end
			remove_watch_id(watch_id)
		end

		for from, watch_id, frame in request_watch_data:iter() do
			if not allowed(from, watch_id) then continue end
			send_watch_data_to(
				reverse_connector(from),
				watch_id,
				frame
			)
		end

		for from, watch_id in request_connect_watch:iter() do
			if not allowed(from, watch_id) then continue end
			connect_watch(reverse_connector(from), watch_id)
		end

		for from, watch_id in request_disconnect_watch:iter() do
			if not allowed(from, watch_id) then continue end
			disconnect_watch(from, watch_id)
		end

		for player in player_removing:iter() do
			for watch_id, owner in owners do
				if owner == player then remove_watch_id(watch_id) end
			end
		end

		for watch_id, hosts in connected_watches do
			local watch = stored_watches[watch_id].watch
			local last = watch.frame
			local first = math.min((sent_frames[watch_id] or last - 1) + 1, last)
			sent_frames[watch_id] = last

			for frame = first, last do
				local frame_data = watch.frames[frame]
				local changes = if frame_data then #frame_data.types else 0

				for _, host in hosts do
					remotes.update_overview:fire(host, watch_id, frame, changes)
				end
			end
		end

	end
end