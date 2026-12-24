# Adobe Link for Claude

Adobe Link lets Claude work in **Adobe Lightroom Classic**, **Photoshop** and **Lightroom** on your Mac. You type what you want in Claude, for example "give the selected photos a warm wedding look" or "put 5 stars on the picks and export them to my Desktop", and Claude does it in your Adobe app.

- Everything runs on your Mac. Your photos are not uploaded anywhere by Adobe Link.
- Claude runs on **your own Claude account** (Free, Pro or Max) or your own Claude Code login. Adobe Link has no Claude account or key of its own.
- You need macOS, your Adobe apps, the Claude app (claude.ai/download) or Claude Code, and Node.js (free, nodejs.org).

## Install (about 3 minutes)

1. Unzip `Adobe-Link.zip`.
2. If Node.js is not installed yet, install the **LTS** version from https://nodejs.org.
3. Right-click **Install Adobe Link.command** and choose **Open**, then click **Open** again. A Terminal window shows the steps.
   - It copies the Lightroom Classic plug-in into `~/Library/Application Support/Adobe/Lightroom/Modules`.
   - It connects Adobe Link to the Claude app, and to Claude Code if you have it. Your other Claude settings stay as they are; a backup is saved as `claude_desktop_config.json.before-adobe-link`.
4. **Quit and reopen Lightroom Classic.** Check under **File › Plug-in Manager** that **Adobe Link for Claude** is listed and **Enabled**.
5. **Quit Claude (⌘Q) and open it again.** In a new chat, click **+ › Connectors**: **adobe-link** is in the list. Turn it on.
6. In Claude, type **"Adobe Link status"**. Claude shows which apps it can reach.

### Photoshop

The first time Claude uses Photoshop, macOS asks whether the Claude app (or Terminal) may control Photoshop. Click **OK**. If you clicked "Don't Allow", turn it on again in **System Settings › Privacy & Security › Automation**.

### Lightroom (the cloud version)

Lightroom (not Classic) has no plug-in system. Claude can hand it photos to add (its Add Photos window opens and you click **Add**). Editing inside Lightroom cloud is not possible from outside; use Lightroom Classic or Photoshop for that.

### Other Claude apps

Any app that supports MCP servers can use Adobe Link. Add a server with:

- command: the full path of `node` (Terminal: `which node`)
- argument: `~/Library/Application Support/Adobe Link/adobe-link.mjs` (written out in full)

For Claude Code by hand: `claude mcp add --scope user adobe-link -- "$(which node)" "$HOME/Library/Application Support/Adobe Link/adobe-link.mjs"`

## What Claude can do

| App | What |
|---|---|
| Lightroom Classic | read the catalog and the selected photos; import files where they are (no copy) into a collection; stars, pick/reject, colour labels, title, caption, keywords; read and set develop settings (exposure, contrast, highlights, shadows, whites, blacks, white balance, HSL, clarity, texture, dehaze and more); Lightroom's own Auto; list and apply your develop presets; make collections; export to a folder |
| Photoshop | open files; document and layer info; play your actions; run Photoshop scripts; save as JPEG, PNG, TIFF or PSD |
| Lightroom | add photos |

Without file paths, the Lightroom Classic tools work on the photos you have **selected** in Lightroom Classic. Every change in Lightroom Classic can be undone there with ⌘Z.

## Examples

- "Which photos are selected in Lightroom? Rate the sharp ones 4 stars."
- "Apply my preset 'Wedding Warm' to the selected photos, then Auto tone them."
- "Make the selected photos a bit brighter, lift the shadows and cool the white balance."
- "Make a collection 'Album picks' of the selected photos and export them as JPEG, 2048 px, to ~/Desktop/Album."
- "Open these two files in Photoshop and play my action 'Skin soft' from the set 'Retouch'."

## Problems

- **"Lightroom Classic is not answering"**: Lightroom Classic must be open, the plug-in enabled (File › Plug-in Manager), and no dialog open in Lightroom.
- **adobe-link is not in Claude's Connectors**: quit Claude with ⌘Q (not only the window) and open it again. Check that Node.js is installed: Terminal `node --version`.
- **Photoshop does nothing**: allow automation (see Photoshop above).
- **Remove everything**: right-click **Uninstall Adobe Link.command** › Open.

---

## Roman Urdu mein

Adobe Link se Claude aap ke Mac par Lightroom Classic, Photoshop aur Lightroom mein kaam kar sakta hai. Claude aap ke apne Claude account par chalta hai, kisi aur ke account par nahi.

1. `Adobe-Link.zip` unzip karein.
2. Node.js na ho to nodejs.org se **LTS** install karein.
3. **Install Adobe Link.command** par right-click karein, **Open**, phir dobara **Open**.
4. Lightroom Classic band kar ke dobara kholein. **File › Plug-in Manager** mein "Adobe Link for Claude" **Enabled** ho.
5. Claude ko ⌘Q se band kar ke dobara kholein. Naye chat mein **+ › Connectors** mein **adobe-link** on karein.
6. Claude mein likhein: "Adobe Link status".

Photoshop pehli baar poochay ke control ki ijazat dein, to **OK** dabayein.
