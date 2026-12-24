local LrDialogs = import 'LrDialogs'
local Link = require 'Link'
LrDialogs.message('Adobe Link for Claude', 'Running. Claude can work in this catalog while Lightroom Classic is open.\n\nFolder: ' .. Link.dir(), 'info')
