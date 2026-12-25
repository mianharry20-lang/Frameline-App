-- Pickwise Link: photos picked in Pickwise arrive in Lightroom Classic with one click.
-- The files are added where they are (no copy, original quality), with Pickwise's pick flag and stars,
-- in a collection named after the Pickwise library.
return {
	LrSdkVersion = 12.0,
	LrSdkMinimumVersion = 6.0,
	LrToolkitIdentifier = 'com.shotbyharis.blickfang.lightroom',
	LrPluginName = 'Pickwise Link',
	LrPluginInfoUrl = 'https://github.com/mianharry20-lang/Frameline-App',
	LrInitPlugin = 'Init.lua',
	LrForceInitPlugin = true,
	LrShutdownPlugin = 'Shutdown.lua',
	LrLibraryMenuItems = {
		{ title = 'Import from Pickwise now', file = 'ImportNow.lua' },
	},
	LrExportMenuItems = {
		{ title = 'Import from Pickwise now', file = 'ImportNow.lua' },
	},
	VERSION = { major = 1, minor = 0, revision = 0, build = 1 },
}
