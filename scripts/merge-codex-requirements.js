// Run with: osascript -l JavaScript merge-codex-requirements.js <requirements.toml> <add|remove> [command]
// Prints the new requirements.toml to stdout (osascript adds the final newline;
// a file with nothing left prints a single empty line). Never writes the file itself.
//
// tagup's part lives between two marker comments, so it can be replaced or
// removed without parsing the rest of the file. Codex reads managed hooks from
// [hooks] and the pinned feature flag from [features] in this file. TOML allows
// each table only once, so if the file already has either table, this stops
// and asks for a hand merge instead of writing a file Codex would reject.
ObjC.import('Foundation');

const BEGIN = '# >>> tagup: Touch ID approval (managed by tagup install.sh; edits here are replaced) >>>';
const END = '# <<< tagup <<<';

function run(argv) {
  const [path, action, command] = argv;

  let text = '';
  const fm = $.NSFileManager.defaultManager;
  if (fm.fileExistsAtPath(path)) {
    const raw = $.NSString.stringWithContentsOfFileEncodingError(path, $.NSUTF8StringEncoding, null);
    if (raw.isNil()) throw new Error(`can't read ${path}`);
    text = ObjC.unwrap(raw) || '';
  }

  // Drop any earlier tagup block. A start marker with no end marker means the
  // file was edited by hand: stop rather than guess where the block ends.
  const lines = text.split('\n');
  const start = lines.indexOf(BEGIN);
  const stop = lines.indexOf(END);
  if ((start === -1) !== (stop === -1) || stop < start) {
    throw new Error(`${path} has a damaged tagup block (one marker without the other). Fix it by hand.`);
  }
  let rest = start === -1 ? lines : lines.slice(0, start).concat(lines.slice(stop + 1));
  // Trim blank lines left at the end.
  while (rest.length && rest[rest.length - 1].trim() === '') rest.pop();

  if (action === 'remove') {
    return rest.join('\n');
  }
  if (action !== 'add' || !command) throw new Error('usage: <file> add <command> | <file> remove');

  // Tables or dotted keys tagup would need to add to. Only outside the block,
  // so a re-install over tagup's own block always works.
  const clash = rest.filter(l => {
    const t = l.trim();
    return /^\[\[?\s*(features|hooks)\s*[.\]]/.test(t) || /^(features|hooks)\s*\./.test(t);
  });
  if (clash.length) {
    throw new Error(`${path} already has its own [features] or [hooks] settings (${clash[0].trim()}), `
      + 'so tagup can\'t add its own without a conflict. Add the hook by hand: see docs/codex.md.');
  }

  const q = s => '"' + s.replace(/\\/g, '\\\\').replace(/"/g, '\\"') + '"';
  const dir = command.replace(/ hook.*$/, '').replace(/\/[^/]*$/, '');  // the binary's folder
  const block = [
    BEGIN,
    '[features]',
    'hooks = true',
    '',
    '[hooks]',
    `managed_dir = ${q(dir)}`,
    '',
    '[[hooks.PreToolUse]]',
    'matcher = ".*"',
    '',
    '[[hooks.PreToolUse.hooks]]',
    'type = "command"',
    `command = ${q(command)}`,
    'timeout = 120',
    'statusMessage = "tagup: checking"',
    END,
  ];
  return (rest.length ? rest.join('\n') + '\n\n' : '') + block.join('\n');
}
