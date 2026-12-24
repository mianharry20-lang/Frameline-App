-- Runs when Lightroom starts (or the plug-in is enabled): looks for photos sent by Blickfang every 1.5 s.
local LrTasks = import 'LrTasks'
local Inbox = require 'Inbox'

_G.BlickfangLinkRunning = true
LrTasks.startAsyncTask(function()
	while _G.BlickfangLinkRunning do
		LrTasks.pcall(Inbox.process)
		LrTasks.sleep(1.5)
	end
end)
