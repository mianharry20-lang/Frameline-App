-- Adobe Link: lets Claude (through the Adobe Link MCP server) work in Lightroom Classic on this Mac.
return {
	LrSdkVersion = 12.0,
	LrSdkMinimumVersion = 6.0,
	LrToolkitIdentifier = 'com.shotbyharis.adobelink',
	LrPluginName = 'Adobe Link for Claude',
	LrInitPlugin = 'Init.lua',
	LrForceInitPlugin = true,
	LrShutdownPlugin = 'Shutdown.lua',
	LrLibraryMenuItems = { { title = 'Adobe Link: status', file = 'Status.lua' } },
	VERSION = { major = 1, minor = 0, revision = 0, build = 1 },
}
