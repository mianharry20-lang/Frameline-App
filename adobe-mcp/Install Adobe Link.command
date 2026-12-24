#!/bin/bash
# Adobe Link installer: double-click in Finder. Installs the MCP server and the Lightroom Classic plug-in,
# and connects Adobe Link to the Claude app (and Claude Code, if installed) on this Mac.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
DEST="$HOME/Library/Application Support/Adobe Link"
MODULES="$HOME/Library/Application Support/Adobe/Lightroom/Modules"
echo "== Adobe Link for Claude =="

NODE="$(command -v node || true)"
for p in /opt/homebrew/bin/node /usr/local/bin/node; do [ -z "$NODE" ] && [ -x "$p" ] && NODE="$p"; done
if [ -z "$NODE" ]; then
  echo "Node.js is needed (free). Opening nodejs.org: install the LTS version, then double-click this file again."
  open "https://nodejs.org/en/download"
  read -n 1 -s -r -p "Press any key to close."; exit 1
fi
echo "Node.js: $NODE ($("$NODE" --version))"

mkdir -p "$DEST" "$MODULES"
cp "$HERE/server/adobe-link.mjs" "$DEST/adobe-link.mjs"
rm -rf "$MODULES/AdobeLink.lrplugin"
cp -R "$HERE/AdobeLink.lrplugin" "$MODULES/AdobeLink.lrplugin"
xattr -dr com.apple.quarantine "$DEST" "$MODULES/AdobeLink.lrplugin" 2>/dev/null || true
echo "Installed the server and the Lightroom Classic plug-in."

# Claude app (desktop): add "adobe-link" to claude_desktop_config.json, keeping everything else
CFG="$HOME/Library/Application Support/Claude/claude_desktop_config.json"
mkdir -p "$(dirname "$CFG")"
"$NODE" -e '
const fs = require("fs"); const [cfg, node, server] = process.argv.slice(1);
let c = {}; try { c = JSON.parse(fs.readFileSync(cfg, "utf8")); } catch {}
if (fs.existsSync(cfg)) fs.copyFileSync(cfg, cfg + ".before-adobe-link");
c.mcpServers = c.mcpServers || {};
c.mcpServers["adobe-link"] = { command: node, args: [server] };
fs.writeFileSync(cfg, JSON.stringify(c, null, 2));
' "$CFG" "$NODE" "$DEST/adobe-link.mjs"
echo "Connected to the Claude app."

# Claude Code (optional)
CLAUDE="$(command -v claude || true)"
for p in /opt/homebrew/bin/claude /usr/local/bin/claude "$HOME/.claude/local/claude" "$HOME/.local/bin/claude"; do [ -z "$CLAUDE" ] && [ -x "$p" ] && CLAUDE="$p"; done
if [ -n "$CLAUDE" ]; then
  "$CLAUDE" mcp remove --scope user adobe-link >/dev/null 2>&1 || true
  "$CLAUDE" mcp add --scope user adobe-link -- "$NODE" "$DEST/adobe-link.mjs" && echo "Connected to Claude Code."
fi

echo
echo "Done. Next:"
echo " 1. Quit and reopen Lightroom Classic (the plug-in starts by itself; check File > Plug-in Manager)."
echo " 2. Quit Claude (Cmd+Q) and open it again. In a chat, Adobe Link is under + > Connectors."
echo " 3. Photoshop: the first time Claude uses it, macOS asks to allow control of Photoshop: click OK."
read -n 1 -s -r -p "Press any key to close."
