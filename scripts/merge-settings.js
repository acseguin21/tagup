// Run with: osascript -l JavaScript merge-settings.js <settings.json> <add|remove> [command] [matcher]
// Prints the merged settings JSON to stdout. Never writes the file itself.
ObjC.import('Foundation');

function run(argv) {
  const [path, action, command, matcher] = argv;
  const MARKS = ['claude-touchid-gate', 'claude-checkpoint', 'tagup'];

  let settings = {};
  const fm = $.NSFileManager.defaultManager;
  if (fm.fileExistsAtPath(path)) {
    const raw = $.NSString.stringWithContentsOfFileEncodingError(path, $.NSUTF8StringEncoding, null);
    const text = ObjC.unwrap(raw) || '';
    if (text.trim()) settings = JSON.parse(text); // throws on bad JSON: we stop rather than clobber
  }

  settings.hooks = settings.hooks || {};
  const pre = (settings.hooks.PreToolUse || [])
    .map(entry => Object.assign({}, entry, {
      hooks: (entry.hooks || []).filter(h => !MARKS.some(m => (h.command || '').includes(m))),
    }))
    .filter(entry => entry.hooks.length > 0);

  if (action === 'add') {
    pre.push({
      matcher: matcher,
      hooks: [{ type: 'command', command: command, timeout: 120, onFailure: 'block' }],
    });
  }

  if (pre.length) settings.hooks.PreToolUse = pre;
  else delete settings.hooks.PreToolUse;
  if (Object.keys(settings.hooks).length === 0) delete settings.hooks;

  return JSON.stringify(settings, null, 2);
}
