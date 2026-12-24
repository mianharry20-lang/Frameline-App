local LrTasks = import 'LrTasks'
local LrDialogs = import 'LrDialogs'
local Inbox = require 'Inbox'
LrTasks.startAsyncTask(function()
	local n = Inbox.process()
	if not n or n == 0 then LrDialogs.showBezel('Blickfang: nothing waiting to import') end
end)
