local vide = require(script.Parent.Parent.Parent.vide)
local queue = require(script.Parent.Parent.modules.queue)

--- a queue that stops listening when the app it was created in is closed
return function(signal)
	local self = queue(signal)
	vide.cleanup(function()
		self:disconnect()
	end)
	return self
end :: typeof(queue)
