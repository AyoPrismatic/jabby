local vide = require(script.Parent.Parent.Parent.vide)
local loop = require(script.Parent.Parent.modules.loop)
local schedulers = require(script.Parent.Parent.server.scheduler).schedulers

--- a loop whose scheduler is forgotten when the app it was created in is closed
return function(...)
	local run, scheduler = loop(...)
	vide.cleanup(function()
		for i, other in schedulers do
			if other == scheduler then schedulers[i] = nil end
		end
	end)
	return run, scheduler
end :: typeof(loop)
