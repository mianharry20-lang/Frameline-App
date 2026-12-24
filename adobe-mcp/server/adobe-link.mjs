#!/usr/bin/env node
// Adobe Link: an MCP server that lets Claude work in Adobe Lightroom Classic, Photoshop and Lightroom on this Mac.
// No packages needed (plain Node 18+). Claude talks to it over stdio; it talks to
//  - Lightroom Classic through the "Adobe Link for Claude" plug-in (a small command folder),
//  - Photoshop through AppleScript ("do javascript", Photoshop's own scripting),
//  - Lightroom (cloud) by handing it photos to add (it has no scripting).
// Everything stays on this Mac. Claude runs on the customer's own Claude plan.
import { execFile } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import readline from 'node:readline';

const VERSION = '1.0.0';
const LRC = path.join(os.homedir(), 'Library/Application Support/Adobe Link/lightroom-classic');

// ───────── helpers
const text = (o) => ({ content: [{ type: 'text', text: typeof o === 'string' ? o : JSON.stringify(o, null, 2) }] });
const fail = (msg) => ({ content: [{ type: 'text', text: msg }], isError: true });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
function run(cmd, args, timeout = 120000) {
  return new Promise((resolve, reject) => {
    execFile(cmd, args, { timeout, maxBuffer: 20 << 20 }, (err, stdout, stderr) => {
      if (err) reject(new Error((stderr || err.message).toString().trim()));
      else resolve(stdout.toString().trim());
    });
  });
}

// ───────── Lightroom Classic (through the plug-in)
function lightroomClassicAlive() {
  try {
    const st = fs.statSync(path.join(LRC, 'alive.json'));
    return Date.now() - st.mtimeMs < 15000;
  } catch { return false; }
}
async function lrc(tool, args = {}, timeoutMs = 120000) {
  if (!lightroomClassicAlive()) {
    throw new Error('Lightroom Classic is not answering. Open Lightroom Classic and make sure the "Adobe Link for Claude" plug-in is enabled (File > Plug-in Manager). See INSTALL.md.');
  }
  const id = `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;
  const inDir = path.join(LRC, 'in'), outDir = path.join(LRC, 'out');
  fs.mkdirSync(inDir, { recursive: true }); fs.mkdirSync(outDir, { recursive: true });
  const part = path.join(inDir, id + '.part'), file = path.join(inDir, id + '.json');
  fs.writeFileSync(part, JSON.stringify({ tool, args }));
  fs.renameSync(part, file);
  const answer = path.join(outDir, id + '.json');
  const start = Date.now();
  while (Date.now() - start < timeoutMs) {
    if (fs.existsSync(answer)) {
      const a = JSON.parse(fs.readFileSync(answer, 'utf8'));
      fs.unlinkSync(answer);
      if (!a.ok) throw new Error('Lightroom Classic: ' + a.error);
      return a.result;
    }
    await sleep(150);
  }
  try { fs.unlinkSync(file); } catch {}
  throw new Error('Lightroom Classic did not answer in time (is a dialog open in Lightroom?).');
}

// ───────── Photoshop (AppleScript → ExtendScript)
async function photoshop(jsx) {
  if (process.platform !== 'darwin') throw new Error('Photoshop control needs macOS.');
  return run('osascript', ['-e', 'on run argv', '-e', 'tell application id "com.adobe.Photoshop" to do javascript (item 1 of argv)', '-e', 'end run', jsx], 300000);
}
const jsStr = (s) => JSON.stringify(String(s));

// ───────── Lightroom (cloud)
async function lightroomCloud(paths) {
  const apps = ['/Applications/Adobe Lightroom/Adobe Lightroom.app', '/Applications/Adobe Lightroom CC/Adobe Lightroom CC.app'];
  const app = apps.find((a) => fs.existsSync(a));
  if (!app) throw new Error('Adobe Lightroom (cloud) was not found in Applications.');
  await run('open', ['-a', app, ...paths]);
  return `${paths.length} photos handed to Lightroom: it shows its Add Photos window; click Add.`;
}

// ───────── tools
const paths = { type: 'array', items: { type: 'string' }, description: 'Full paths of photos in the catalog. Leave out to use the photos selected in Lightroom Classic.' };
const tools = [
  { name: 'adobe_status', description: 'Which Adobe apps Adobe Link can reach right now (Lightroom Classic plug-in, Photoshop, Lightroom).',
    inputSchema: { type: 'object', properties: {} },
    run: async () => {
      let ps = false;
      try { ps = (await run('osascript', ['-e', 'application id "com.adobe.Photoshop" is running'])) === 'true'; } catch {}
      return text({ lightroomClassic: lightroomClassicAlive() ? 'connected' : 'not running or plug-in off', photoshop: ps ? 'running' : 'not running',
        lightroom: ['/Applications/Adobe Lightroom/Adobe Lightroom.app'].some((a) => fs.existsSync(a)) ? 'installed (add photos only)' : 'not installed', version: VERSION });
    } },

  // Lightroom Classic
  { name: 'lrc_catalog_info', description: 'Lightroom Classic: the open catalog, number of photos, how many are selected and the current folder/collection.',
    inputSchema: { type: 'object', properties: {} }, run: async () => text(await lrc('catalog_info')) },
  { name: 'lrc_get_selected_photos', description: 'Lightroom Classic: the selected photos with path, rating, pick flag, label, keywords, camera and size.',
    inputSchema: { type: 'object', properties: { limit: { type: 'number' } } }, run: async (a) => text(await lrc('get_selected_photos', a)) },
  { name: 'lrc_import_photos', description: 'Lightroom Classic: add photo files to the catalog where they are (no copy, original quality), optionally into a collection.',
    inputSchema: { type: 'object', properties: { paths: { type: 'array', items: { type: 'string' } }, collection: { type: 'string' } }, required: ['paths'] },
    run: async (a) => text(await lrc('import_photos', a, 600000)) },
  { name: 'lrc_set_metadata', description: 'Lightroom Classic: set star rating (0-5), pick flag (1 pick, 0 none, -1 reject), colour label (red, yellow, green, blue, purple), title, caption or add keywords.',
    inputSchema: { type: 'object', properties: { paths, rating: { type: 'number' }, pick: { type: 'number' }, label: { type: 'string' }, title: { type: 'string' }, caption: { type: 'string' }, keywords: { type: 'array', items: { type: 'string' } } } },
    run: async (a) => text(await lrc('set_metadata', a)) },
  { name: 'lrc_get_develop_settings', description: 'Lightroom Classic: the develop settings of a photo (Exposure2012, Contrast2012, Temperature, HSL, ...).',
    inputSchema: { type: 'object', properties: { paths } }, run: async (a) => text(await lrc('get_develop_settings', a)) },
  { name: 'lrc_apply_develop_settings', description: 'Lightroom Classic: apply develop settings using Lightroom\'s own names, e.g. {"Exposure2012":0.5,"Contrast2012":10,"Highlights2012":-40,"Shadows2012":30,"Whites2012":10,"Blacks2012":-10,"Temperature":5600,"Tint":5,"Vibrance":15,"Saturation":0,"Clarity2012":10,"Texture":5,"Dehaze":5}. Undo works in Lightroom.',
    inputSchema: { type: 'object', properties: { paths, settings: { type: 'object' }, undo_name: { type: 'string' } }, required: ['settings'] },
    run: async (a) => text(await lrc('apply_develop_settings', a, 300000)) },
  { name: 'lrc_auto_tone', description: 'Lightroom Classic: Lightroom\'s own Auto (tone), optionally with Auto white balance.',
    inputSchema: { type: 'object', properties: { paths, white_balance: { type: 'boolean' } } }, run: async (a) => text(await lrc('auto_tone', a, 300000)) },
  { name: 'lrc_list_develop_presets', description: 'Lightroom Classic: the develop presets installed, by folder.',
    inputSchema: { type: 'object', properties: {} }, run: async () => text(await lrc('list_develop_presets')) },
  { name: 'lrc_apply_develop_preset', description: 'Lightroom Classic: apply a develop preset by name (exact or part of the name).',
    inputSchema: { type: 'object', properties: { paths, preset: { type: 'string' } }, required: ['preset'] }, run: async (a) => text(await lrc('apply_develop_preset', a, 300000)) },
  { name: 'lrc_create_collection', description: 'Lightroom Classic: make a collection from the selected photos (or the given paths).',
    inputSchema: { type: 'object', properties: { paths, name: { type: 'string' } }, required: ['name'] }, run: async (a) => text(await lrc('create_collection', a)) },
  { name: 'lrc_export_photos', description: 'Lightroom Classic: export photos with their edits to a folder (JPEG by default, sRGB).',
    inputSchema: { type: 'object', properties: { paths, folder: { type: 'string' }, format: { type: 'string', enum: ['JPEG', 'TIFF', 'DNG', 'ORIGINAL'] }, quality: { type: 'number' }, long_edge: { type: 'number' } }, required: ['folder'] },
    run: async (a) => text(await lrc('export_photos', a, 1800000)) },

  // Photoshop
  { name: 'ps_open', description: 'Photoshop: open image files.',
    inputSchema: { type: 'object', properties: { paths: { type: 'array', items: { type: 'string' } } }, required: ['paths'] },
    run: async (a) => text(await photoshop(a.paths.map((p) => `app.open(new File(${jsStr(p)}));`).join('\n') + '\n"opened " + app.documents.length + " document(s)"')) },
  { name: 'ps_document_info', description: 'Photoshop: the open documents and the active one\'s size, mode, resolution and layers.',
    inputSchema: { type: 'object', properties: {} },
    run: async () => text(await photoshop(`
      var o = []; for (var i = 0; i < app.documents.length; i++) o.push(app.documents[i].name);
      if (!app.documents.length) "No document open"; else {
        var d = app.activeDocument, L = [];
        for (var j = 0; j < d.layers.length; j++) L.push(d.layers[j].name + (d.layers[j].visible ? "" : " (hidden)"));
        "Open: " + o.join(", ") + "\\nActive: " + d.name + " " + d.width.as("px") + "x" + d.height.as("px") + " px, " + d.resolution + " ppi, " + d.mode + "\\nLayers: " + L.join(" | ");
      }`)) },
  { name: 'ps_run_script', description: 'Photoshop: run ExtendScript (JavaScript) in Photoshop, e.g. adjustments, actions (app.doAction("name","set")), resizing. The value of the last line is returned.',
    inputSchema: { type: 'object', properties: { script: { type: 'string' } }, required: ['script'] }, run: async (a) => text(await photoshop(a.script)) },
  { name: 'ps_play_action', description: 'Photoshop: play a recorded action from an action set.',
    inputSchema: { type: 'object', properties: { action: { type: 'string' }, set: { type: 'string' } }, required: ['action', 'set'] },
    run: async (a) => text(await photoshop(`app.doAction(${jsStr(a.action)}, ${jsStr(a.set)}); "played"`)) },
  { name: 'ps_save', description: 'Photoshop: save the active document as JPEG, PNG, TIFF or PSD to a path.',
    inputSchema: { type: 'object', properties: { path: { type: 'string' }, format: { type: 'string', enum: ['JPEG', 'PNG', 'TIFF', 'PSD'] }, quality: { type: 'number', description: 'JPEG 1-12' } }, required: ['path'] },
    run: async (a) => {
      const f = (a.format || 'JPEG').toUpperCase();
      const opt = { JPEG: `var o = new JPEGSaveOptions(); o.quality = ${Math.max(1, Math.min(12, a.quality || 11))};`, PNG: 'var o = new PNGSaveOptions();', TIFF: 'var o = new TiffSaveOptions();', PSD: 'var o = new PhotoshopSaveOptions();' }[f];
      return text(await photoshop(`${opt} app.activeDocument.saveAs(new File(${jsStr(a.path)}), o, true); "saved"`));
    } },

  // Lightroom (cloud)
  { name: 'lr_add_photos', description: 'Lightroom (cloud version, not Classic): hand it photo files to add. It shows its Add Photos window; the user clicks Add.',
    inputSchema: { type: 'object', properties: { paths: { type: 'array', items: { type: 'string' } } }, required: ['paths'] }, run: async (a) => text(await lightroomCloud(a.paths)) },
];

// ───────── MCP over stdio (newline-delimited JSON-RPC)
const send = (m) => process.stdout.write(JSON.stringify(m) + '\n');
const rl = readline.createInterface({ input: process.stdin });
rl.on('line', async (line) => {
  let msg;
  try { msg = JSON.parse(line); } catch { return; }
  const { id, method, params } = msg;
  if (id === undefined) return;                       // notifications need no answer
  try {
    if (method === 'initialize') {
      send({ jsonrpc: '2.0', id, result: { protocolVersion: params?.protocolVersion || '2025-06-18', capabilities: { tools: {} },
        serverInfo: { name: 'adobe-link', version: VERSION },
        instructions: 'Adobe Link controls Adobe Lightroom Classic (lrc_*), Photoshop (ps_*) and Lightroom cloud (lr_add_photos) on this Mac. Call adobe_status first. Without paths, Lightroom Classic tools work on the photos selected there.' } });
    } else if (method === 'tools/list') {
      send({ jsonrpc: '2.0', id, result: { tools: tools.map(({ name, description, inputSchema }) => ({ name, description, inputSchema })) } });
    } else if (method === 'tools/call') {
      const t = tools.find((x) => x.name === params?.name);
      if (!t) { send({ jsonrpc: '2.0', id, result: fail('Unknown tool ' + params?.name) }); return; }
      try { send({ jsonrpc: '2.0', id, result: await t.run(params.arguments || {}) }); }
      catch (e) { send({ jsonrpc: '2.0', id, result: fail(e.message) }); }
    } else if (method === 'ping') {
      send({ jsonrpc: '2.0', id, result: {} });
    } else {
      send({ jsonrpc: '2.0', id, error: { code: -32601, message: 'Method not found: ' + method } });
    }
  } catch (e) {
    send({ jsonrpc: '2.0', id, error: { code: -32603, message: e.message } });
  }
});
