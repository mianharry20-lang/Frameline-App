-- Reads the lists Blickfang writes to ~/Library/Application Support/Blickfang/Lightroom Inbox and adds the photos
-- to the open catalog. Each list: a "collection<TAB>name" line, then one "path<TAB>flag<TAB>stars" line per photo
-- (flag 1 = pick, 0 = none, -1 = reject).
local LrApplication = import 'LrApplication'
local LrFileUtils = import 'LrFileUtils'
local LrPathUtils = import 'LrPathUtils'
local LrDialogs = import 'LrDialogs'

local M = {}

local function inboxDir()
	local home = LrPathUtils.getStandardFilePath('home')
	return LrPathUtils.child(home, 'Library/Application Support/Blickfang/Lightroom Inbox')
end

local function readLines(path)
	local t = {}
	local f = io.open(path, 'r')
	if not f then return t end
	for line in f:lines() do t[#t + 1] = line end
	f:close()
	return t
end

local function importList(file)
	local lines = readLines(file)
	LrFileUtils.delete(file)
	local collName = 'Blickfang picks'
	local items = {}
	for _, line in ipairs(lines) do
		local name = line:match('^collection\t(.+)$')
		if name then
			collName = name
		else
			local p, flag, stars = line:match('^(.-)\t(%-?%d+)\t(%d+)$')
			if p and p ~= '' then items[#items + 1] = { path = p, flag = tonumber(flag) or 0, stars = tonumber(stars) or 0 } end
		end
	end
	if #items == 0 then return 0 end

	local catalog = LrApplication.activeCatalog()
	local collection
	catalog:withWriteAccessDo('Blickfang collection', function()
		collection = catalog:createCollection(collName, nil, true)
	end, { timeout = 30 })

	local added, missing = 0, 0
	for i = 1, #items, 250 do
		if #items > 250 then LrDialogs.showBezel(string.format('Blickfang: adding %d–%d of %d…', i, math.min(i + 249, #items), #items), 2) end
		catalog:withWriteAccessDo('Import from Blickfang', function()
			local batch = {}
			for j = i, math.min(i + 249, #items) do
				local it = items[j]
				if LrFileUtils.exists(it.path) then
					local photo = catalog:findPhotoByPath(it.path)
					if not photo then photo = catalog:addPhoto(it.path) end
					if photo then
						if it.flag ~= 0 then photo:setRawMetadata('pickStatus', it.flag) end
						if it.stars > 0 then photo:setRawMetadata('rating', it.stars) end
						batch[#batch + 1] = photo
						added = added + 1
					end
				else
					missing = missing + 1
				end
			end
			if collection and #batch > 0 then collection:addPhotos(batch) end
		end, { timeout = 180 })
	end
	if collection then catalog:setActiveSources({ collection }) end
	local msg = string.format('Blickfang: %d photo%s added to “%s”', added, added == 1 and '' or 's', collName)
	if missing > 0 then msg = msg .. string.format(' (%d not found: drive not connected?)', missing) end
	LrDialogs.showBezel(msg, 4)
	return added
end

function M.process()
	local dir = inboxDir()
	if not LrFileUtils.exists(dir) then return 0 end
	local total = 0
	for file in LrFileUtils.files(dir) do
		if LrPathUtils.extension(file) == 'txt' then
			total = total + (importList(file) or 0)
		end
	end
	return total
end

return M
