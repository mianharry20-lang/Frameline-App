local LrTasks = import 'LrTasks'
local Link = require 'Link'
_G.AdobeLinkRunning = true
LrTasks.startAsyncTask(function()
	Link.heartbeat()
	while _G.AdobeLinkRunning do
		LrTasks.pcall(Link.process)
		LrTasks.sleep(0.4)
	end
end)
