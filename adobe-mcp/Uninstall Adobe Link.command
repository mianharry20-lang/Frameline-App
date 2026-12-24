#!/bin/bash
NODE="$(command -v node || echo /opt/homebrew/bin/node)"
rm -rf "$HOME/Library/Application Support/Adobe Link" "$HOME/Library/Application Support/Adobe/Lightroom/Modules/AdobeLink.lrplugin"
CFG="$HOME/Library/Application Support/Claude/claude_desktop_config.json"
[ -f "$CFG" ] && "$NODE" -e 'const fs=require("fs");const f=process.argv[1];const c=JSON.parse(fs.readFileSync(f,"utf8"));if(c.mcpServers)delete c.mcpServers["adobe-link"];fs.writeFileSync(f,JSON.stringify(c,null,2));' "$CFG"
command -v claude >/dev/null && claude mcp remove --scope user adobe-link >/dev/null 2>&1
echo "Adobe Link removed. Restart Lightroom Classic and Claude."
read -n 1 -s -r -p "Press any key to close."
