local types = require(script.Parent.Parent.modules.types)
local watch = require(script.Parent.watch)

type SystemId = types.SystemId
type SystemSettingData = types.SystemSettingData
type SystemTag = types.SystemTag

type SystemData = types.SystemData
type ProcessingFrame = {
	started_at: number
}
type SystemFrame = types.SystemFrame

local MAX_BUFFER_SIZE = 50

local n = 0
local schedulers = {}

local clock = os.clock

local function create_scheduler()

	local count = 1
	local frames = 0

	local scheduler = {
		class_name = "Scheduler",
		name = "Scheduler",

		--- contains a map of valid system ids
		valid_system_ids = {} :: {[SystemId]: true},
		--- contains a list of static system data that is updated infrequently
		system_data = {} :: {[SystemId]: SystemData},
		--- list of system data that has updated
		system_data_updated = {} :: {[SystemId]: true},
		--- contains a buffer of the last couple frames of system data that is
		--- refreshed constantly
		system_frames = {} :: {[SystemId]: {SystemFrame}},
		--- stores the frames that have been updated
		system_frames_updated = {} :: {[SystemId]: {[SystemFrame]: true}},
		--- contains the current frame that a system is processing
		processing_frame = {} :: {[SystemId]: ProcessingFrame},
		--- contains a list of watches for each system
		system_watches = {} :: {[SystemId]: {{active: boolean, watch: types.SystemWatch}}}

	}

	--- the watches of systems that are running, or that errored
	local unfinished: {[SystemId]: () -> ()} = {}

	local function STOP_UNFINISHED(id: SystemId)
		local stop = unfinished[id]
		if not stop then return end
		unfinished[id] = nil
		stop()
	end

	local function ENABLE_WATCHES(id: SystemId)
		local watches = scheduler.system_watches[id]
		local cleanup = {}

		for i, system_watch in watches do
			if system_watch.active == false then continue end
			watch.step_watch(system_watch.watch)
			cleanup[i] = watch.track_watch(system_watch.watch)
		end

		return function()
			for _, stop in cleanup do
				stop()
			end
		end
	end

	local function ASSERT_SYSTEM_VALID(id: SystemId)
		if not scheduler.valid_system_ids[id] then
			error(`attempt to use unknown system with id #{id}`, 2)
		end
	end

	local all_frames, all_updated = scheduler.system_frames, scheduler.system_frames_updated

	local function ADD_FRAME(id: SystemId, s: number)
		local buffer = all_frames[id]
		if not buffer then return end -- the system removed itself

		local frame = { i = frames, s = s }
		frames += 1

		local updated = all_updated[id]
		updated[frame] = true
		local last_frame = buffer[MAX_BUFFER_SIZE]
		if last_frame then
			updated[last_frame] = nil
			buffer[MAX_BUFFER_SIZE] = nil
		end

		table.insert(buffer, 1, frame)
	end

	function scheduler:register_system(settings: types.SystemSettingData?)
		local id = count; count += 1
		scheduler.valid_system_ids[id] = true
		scheduler.system_data[id] = {
			name = "UNNAMED",
			phase = nil,
			layout_order = 0,
			paused = false
		}
		scheduler.system_frames[id] = {}
		scheduler.system_frames_updated[id] = {}
		scheduler.system_data_updated[id] = true
		
		if settings then
			scheduler:set_system_data(id, settings)
		end

		return id
	end

	function scheduler:set_system_data(id: SystemId, settings: types.SystemSettingData)
		ASSERT_SYSTEM_VALID(id)

		for key, value in settings do
			scheduler.system_data[id][key] = value
		end
		scheduler.system_data_updated[id] = true
	end

	function scheduler:get_system_data(id: SystemId)
		ASSERT_SYSTEM_VALID(id)
		return scheduler.system_data[id]
	end

	function scheduler:remove_system(id: SystemId)
		STOP_UNFINISHED(id)
		scheduler.valid_system_ids[id] = nil
		scheduler.system_data[id] = nil
		scheduler.system_frames[id] = nil
		scheduler.system_frames_updated[id] = nil
		scheduler.system_data_updated[id] = true
		scheduler.system_watches[id] = nil
	end

	function scheduler:_mark_system_frame_start(id: SystemId)
		ASSERT_SYSTEM_VALID(id)

		scheduler.processing_frame[id] = {
			started_at = os.clock()
		}
	end

	function scheduler:_mark_system_frame_end(id: SystemId, s: number?)
		ASSERT_SYSTEM_VALID(id)
		local now = os.clock()
		local pending_frame_data = scheduler.processing_frame[id]
		assert(pending_frame_data ~= nil, "no processing frame")
		scheduler.processing_frame[id] = nil
		ADD_FRAME(id, now - pending_frame_data.started_at)
	end

	function scheduler:append_extra_frame_data(id: SystemId, label: {})
		--todo
		error("todo")
	end

	local all_data, all_watches = scheduler.system_data, scheduler.system_watches

	function scheduler:run<T...>(id: SystemId, system: (T...) -> (), ...: T...)
		local system_data = all_data[id]
		if not system_data then ASSERT_SYSTEM_VALID(id) end
		if system_data.paused then return end

		-- the list is gone with its last watch
		local cleanup_watches
		if all_watches[id] then
			STOP_UNFINISHED(id)
			cleanup_watches = ENABLE_WATCHES(id)
			unfinished[id] = cleanup_watches
		end

		local started_at = clock()
		system(...)
		ADD_FRAME(id, clock() - started_at)

		if cleanup_watches then
			cleanup_watches()
			if unfinished[id] == cleanup_watches then unfinished[id] = nil end
		end
	end

	function scheduler:create_watch_for_system(id: SystemId)
		ASSERT_SYSTEM_VALID(id)

		local new_watch = watch.create_watch()
		local watch_data
		scheduler.system_watches[id] = scheduler.system_watches[id] or {} :: never

		local function untrack()
			local watches = scheduler.system_watches[id]
			local idx = watches and table.find(watches, watch_data)
			if not idx then return end
			table.remove(watches, idx)
			if #watches == 0 then
				STOP_UNFINISHED(id)
				scheduler.system_watches[id] = nil
			end
		end

		watch_data = {active = false, watch = new_watch, untrack = untrack}
		table.insert(scheduler.system_watches[id], watch_data)

		return watch_data
	end

	n += 1
	schedulers[n] = scheduler

	return scheduler

end

return {

	create = create_scheduler,
	schedulers = schedulers

}