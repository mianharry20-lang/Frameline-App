-- Reads commands written by the Adobe Link MCP server and answers them.
-- Folder: ~/Library/Application Support/Adobe Link/lightroom-classic/{in,out}
-- A command is in/<id>.json: {"tool": "...", "args": {...}}; the answer goes to out/<id>.json.
local LrApplication = import 'LrApplication'
local LrFileUtils = import 'LrFileUtils'
local LrPathUtils = import 'LrPathUtils'
local LrExportSession = import 'LrExportSession'
local LrDate = import 'LrDate'
local LrTasks = import 'LrTasks'
local Json = require 'Json'

local M = {}

function M.dir()
	local home = LrPathUtils.getStandardFilePath('home')
	return LrPathUtils.child(home, 'Library/Application Support/Adobe Link/lightroom-classic')
end

local function readFile(p)
	local f = io.open(p, 'r'); if not f then return nil end
	local s = f:read('*a'); f:close(); return s
end
local function writeFile(p, s)
	local tmp = p .. '.part'
	local f = io.open(tmp, 'w'); if not f then return end
	f:write(s); f:close()
	LrFileUtils.move(tmp, p)
end

function M.heartbeat()
	local d = M.dir()
	LrFileUtils.createAllDirectories(LrPathUtils.child(d, 'in'))
	LrFileUtils.createAllDirectories(LrPathUtils.child(d, 'out'))
	writeFile(LrPathUtils.child(d, 'alive.json'), Json.encode({ app = 'Lightroom Classic', version = LrApplication.versionString(), time = LrDate.currentTime() }))
end

-- photos named by path, or the photos selected in Lightroom
local function photosFor(catalog, args)
	if args.paths and #args.paths > 0 then
		local out, missing = {}, {}
		for _, p in ipairs(args.paths) do
			local ph = catalog:findPhotoByPath(p)
			if ph then out[#out + 1] = ph else missing[#missing + 1] = p end
		end
		return out, missing
	end
	return catalog:getTargetPhotos(), {}
end

local function describe(ph)
	return {
		path = ph:getRawMetadata('path'),
		rating = ph:getRawMetadata('rating') or 0,
		pick = ph:getRawMetadata('pickStatus') or 0,
		label = ph:getRawMetadata('colorNameForLabel') or '',
		keywords = ph:getFormattedMetadata('keywordTags') or '',
		captured = ph:getFormattedMetadata('dateTimeOriginal') or '',
		camera = ph:getFormattedMetadata('cameraModel') or '',
		size = ph:getFormattedMetadata('dimensions') or '',
		virtualCopy = ph:getRawMetadata('isVirtualCopy') or false,
	}
end

local function findPreset(name)
	local low = name:lower()
	for _, folder in ipairs(LrApplication.developPresetFolders()) do
		for _, p in ipairs(folder:getDevelopPresets()) do
			if p:getName():lower() == low then return p end
		end
	end
	for _, folder in ipairs(LrApplication.developPresetFolders()) do
		for _, p in ipairs(folder:getDevelopPresets()) do
			if p:getName():lower():find(low, 1, true) then return p end
		end
	end
end

local tools = {}

function tools.catalog_info(catalog)
	local sel = catalog:getTargetPhotos()
	local src = {}
	for _, s in ipairs(catalog:getActiveSources()) do
		if type(s) == 'table' and s.getName then src[#src + 1] = s:getName() else src[#src + 1] = tostring(s) end
	end
	return { catalog = catalog:getPath(), photos = #catalog:getAllPhotos(), selected = #sel, sources = src, lightroom = LrApplication.versionString() }
end

function tools.get_selected_photos(catalog, args)
	local list = catalog:getTargetPhotos()
	local out = {}
	for i = 1, math.min(#list, args.limit or 200) do out[#out + 1] = describe(list[i]) end
	return { count = #list, photos = out }
end

function tools.import_photos(catalog, args)
	local added, missing, coll = 0, {}, nil
	catalog:withWriteAccessDo('Adobe Link: import', function()
		if args.collection and args.collection ~= '' then coll = catalog:createCollection(args.collection, nil, true) end
	end, { timeout = 30 })
	local batch = {}
	for i = 1, #args.paths, 40 do
		catalog:withWriteAccessDo('Adobe Link: import', function()
			for j = i, math.min(i + 39, #args.paths) do
				local p = args.paths[j]
				if LrFileUtils.exists(p) then
					local ph = catalog:findPhotoByPath(p) or catalog:addPhoto(p)
					if ph then batch[#batch + 1] = ph; added = added + 1 end
				else missing[#missing + 1] = p end
			end
		end, { timeout = 180 })
	end
	if coll and #batch > 0 then
		catalog:withWriteAccessDo('Adobe Link: collection', function() coll:addPhotos(batch) end, { timeout = 60 })
		catalog:setActiveSources({ coll })
	end
	return { added = added, missing = missing, collection = args.collection }
end

function tools.set_metadata(catalog, args)
	local photos, missing = photosFor(catalog, args)
	catalog:withWriteAccessDo('Adobe Link: metadata', function()
		local kws = {}
		for _, k in ipairs(args.keywords or {}) do kws[#kws + 1] = catalog:createKeyword(k, {}, true, nil, true) end
		for _, ph in ipairs(photos) do
			if args.rating then ph:setRawMetadata('rating', args.rating) end
			if args.pick then ph:setRawMetadata('pickStatus', args.pick) end
			if args.label then ph:setRawMetadata('colorNameForLabel', args.label) end
			if args.title then ph:setRawMetadata('title', args.title) end
			if args.caption then ph:setRawMetadata('caption', args.caption) end
			for _, kw in ipairs(kws) do ph:addKeyword(kw) end
		end
	end, { timeout = 60 })
	return { changed = #photos, missing = missing }
end

function tools.get_develop_settings(catalog, args)
	local photos = photosFor(catalog, args)
	if #photos == 0 then error('No photo selected') end
	local s = photos[1]:getDevelopSettings()
	local out = {}
	for k, v in pairs(s) do if type(v) ~= 'table' then out[k] = v end end
	return { path = photos[1]:getRawMetadata('path'), settings = out }
end

function tools.apply_develop_settings(catalog, args)
	local photos, missing = photosFor(catalog, args)
	catalog:withWriteAccessDo('Adobe Link: develop', function()
		for _, ph in ipairs(photos) do ph:applyDevelopSettings(args.settings, args.undo_name or 'Claude edit') end
	end, { timeout = 120 })
	return { changed = #photos, missing = missing }
end

function tools.auto_tone(catalog, args)
	local photos, missing = photosFor(catalog, args)
	catalog:withWriteAccessDo('Adobe Link: auto', function()
		local s = { AutoTone = true }
		if args.white_balance then s.WhiteBalance = 'Auto' end
		for _, ph in ipairs(photos) do ph:applyDevelopSettings(s, 'Auto') end
	end, { timeout = 120 })
	return { changed = #photos, missing = missing }
end

function tools.list_develop_presets()
	local out = {}
	for _, folder in ipairs(LrApplication.developPresetFolders()) do
		local names = {}
		for _, p in ipairs(folder:getDevelopPresets()) do names[#names + 1] = p:getName() end
		out[#out + 1] = { folder = folder:getName(), presets = names }
	end
	return { folders = out }
end

function tools.apply_develop_preset(catalog, args)
	local preset = findPreset(args.preset or '')
	if not preset then error('No develop preset called "' .. tostring(args.preset) .. '"') end
	local photos, missing = photosFor(catalog, args)
	catalog:withWriteAccessDo('Adobe Link: preset', function()
		for _, ph in ipairs(photos) do ph:applyDevelopPreset(preset) end
	end, { timeout = 120 })
	return { preset = preset:getName(), changed = #photos, missing = missing }
end

function tools.create_collection(catalog, args)
	local photos = photosFor(catalog, args)
	local coll
	catalog:withWriteAccessDo('Adobe Link: collection', function()
		coll = catalog:createCollection(args.name, nil, true)
		coll:addPhotos(photos)
	end, { timeout = 60 })
	return { collection = args.name, photos = #photos }
end

function tools.export_photos(catalog, args)
	local photos = photosFor(catalog, args)
	if #photos == 0 then error('No photos to export') end
	LrFileUtils.createAllDirectories(args.folder)
	local settings = {
		LR_export_destinationType = 'specificFolder',
		LR_export_destinationPathPrefix = args.folder,
		LR_export_useSubfolder = false,
		LR_collisionHandling = 'rename',
		LR_format = args.format or 'JPEG',
		LR_jpeg_quality = (args.quality or 90) / 100,
		LR_export_colorSpace = 'sRGB',
		LR_size_doConstrain = args.long_edge ~= nil,
		LR_size_resizeType = 'longEdge',
		LR_size_maxHeight = args.long_edge or 0,
		LR_size_maxWidth = args.long_edge or 0,
		LR_size_units = 'pixels',
		LR_minimizeEmbeddedMetadata = false,
	}
	local session = LrExportSession({ photosToExport = photos, exportSettings = settings })
	session:doExportOnCurrentTask()
	return { exported = #photos, folder = args.folder }
end

function M.process()
	local d = M.dir()
	local inDir, outDir = LrPathUtils.child(d, 'in'), LrPathUtils.child(d, 'out')
	M.beats = (M.beats or 0) + 1
	if M.beats % 10 == 1 or not LrFileUtils.exists(inDir) then M.heartbeat() end
	for file in LrFileUtils.files(inDir) do
		if LrPathUtils.extension(file) == 'json' then
			local id = LrPathUtils.removeExtension(LrPathUtils.leafName(file))
			local text = readFile(file)
			LrFileUtils.delete(file)
			local answer
			local ok, err = LrTasks.pcall(function()
				local cmd = Json.decode(text or '{}')
				local fn = tools[cmd.tool or '']
				if not fn then error('Unknown tool ' .. tostring(cmd.tool)) end
				answer = { ok = true, result = fn(LrApplication.activeCatalog(), cmd.args or {}) }
			end)
			if not ok then answer = { ok = false, error = tostring(err) } end
			writeFile(LrPathUtils.child(outDir, id .. '.json'), Json.encode(answer))
		end
	end
end

return M
