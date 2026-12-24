-- Blickfang Link: photos picked in Blickfang arrive in Lightroom Classic with one click.
-- The files are added where they are (no copy, original quality), with Blickfang's pick flag and stars,
-- in a collection named after the Blickfang library.
return {
	LrSdkVersion = 12.0,
	LrSdkMinimumVersion = 6.0,
	LrToolkitIdentifier = 'com.shotbyharis.blickfang.lightroom',
	LrPluginName = 'Blickfang Link',
	LrPluginInfoUrl = 'https://github.com/mianharry20-lang/Frameline-App',
	LrInitPlugin = 'Init.lua',
	LrForceInitPlugin = true,
	LrShutdownPlugin = 'Shutdown.lua',
	LrLibraryMenuItems = {
		{ title = 'Import from Blickfang now', file = 'ImportNow.lua' },
	},
	LrExportMenuItems = {
		{ title = 'Import from Blickfang now', file = 'ImportNow.lua' },
	},
	VERSION = { major = 1, minor = 0, revision = 0, build = 1 },
}
