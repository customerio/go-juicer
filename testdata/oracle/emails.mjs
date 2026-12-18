// Inlines real-world email HTML with juice, and writes one JSON object per line
// for TestDifferential to replay against Go. Sources:
//   --pack: the HTML body of every message in a synthetic-email-corpus messages
//     pack, real-world mail structure with invented content:
//     https://github.com/postalsys/synthetic-email-corpus (CC-BY 4.0).
//   --templates (repeatable): every .html file under an <owner>/<repo>@<sha>
//     directory, such as the open-source email template repos the Makefile
//     downloads.
//
//   node emails.mjs [--pack <file>.messages.zst] [--templates <dir>]... [--target juice-9] > emails.jsonl
//
// Pack layout after zstd: "SCPACK01", a 4 byte little endian index length, the
// JSON index { version, files: [{ name, offset, size }] }, then the files.
import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';
import PostalMime from 'postal-mime';

const arg = (name, def) => {
  const i = process.argv.indexOf(`--${name}`);
  return i < 0 ? def : process.argv[i + 1];
};
const pack = arg('pack');
const templates = process.argv.flatMap((a, i) => (a === '--templates' ? [process.argv[i + 1]] : []));
const target = arg('target', 'juice-12');
if (!pack && !templates.length) throw new Error('--pack or --templates is required');
const { default: juice } = await import(target === 'juice-9' ? 'juice-9' : 'juice');

let i = 0;
const emit = (name, html) => {
  const row = { name, i: i++, target: target === 'juice-9' ? target : '', html, options: {} };
  try {
    row.out = juice(html, {});
  } catch (err) {
    row.err = `${err.name}: ${err.message}`;
  }
  process.stdout.write(JSON.stringify(row) + '\n');
};

if (pack) {
  const buf = zlib.zstdDecompressSync(fs.readFileSync(pack));
  if (buf.toString('latin1', 0, 8) !== 'SCPACK01') throw new Error(`${pack} is not a messages pack`);
  const length = buf.readUInt32LE(8);
  const index = JSON.parse(buf.toString('utf-8', 12, 12 + length));
  const base = 12 + length;
  let skipped = 0;
  for (const { name, offset, size } of index.files) {
    if (!/^messages\/sc-\d+\.eml$/.test(name)) continue;
    const { html } = await PostalMime.parse(buf.subarray(base + offset, base + offset + size));
    // A lone surrogate can't round-trip through UTF-8 JSON to Go.
    if (!html || !html.isWellFormed()) {
      skipped++;
      continue;
    }
    emit(`${index.version}/${name}`, html);
  }
  process.stderr.write(`${index.version}: skipped ${skipped} messages without a usable HTML body\n`);
}

for (const dir of templates) {
  const repo = path.relative(path.dirname(path.dirname(dir)), dir);
  const files = fs.readdirSync(dir, { recursive: true }).filter((f) => /\.html?$/i.test(f)).sort();
  for (const f of files) emit(`${repo}/${f}`, fs.readFileSync(path.join(dir, f), 'utf-8'));
  process.stderr.write(`${repo}: ${files.length} templates\n`);
}
