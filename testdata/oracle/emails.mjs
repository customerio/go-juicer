// Inlines the HTML body of every message in a synthetic-email-corpus messages
// pack with juice, and writes one JSON object per line for TestDifferential to
// replay against Go. The corpus is real-world mail structure with invented
// content: https://github.com/postalsys/synthetic-email-corpus (CC-BY 4.0).
//
//   node emails.mjs --pack synthetic-email-corpus-<version>.messages.zst [--target juice-9] > emails.jsonl
//
// Pack layout after zstd: "SCPACK01", a 4 byte little endian index length, the
// JSON index { version, files: [{ name, offset, size }] }, then the files.
import fs from 'node:fs';
import zlib from 'node:zlib';
import PostalMime from 'postal-mime';

const arg = (name, def) => {
  const i = process.argv.indexOf(`--${name}`);
  return i < 0 ? def : process.argv[i + 1];
};
const pack = arg('pack');
const target = arg('target', 'juice-12');
if (!pack) throw new Error('--pack is required');
const { default: juice } = await import(target === 'juice-9' ? 'juice-9' : 'juice');

const buf = zlib.zstdDecompressSync(fs.readFileSync(pack));
if (buf.toString('latin1', 0, 8) !== 'SCPACK01') throw new Error(`${pack} is not a messages pack`);
const length = buf.readUInt32LE(8);
const index = JSON.parse(buf.toString('utf-8', 12, 12 + length));
const base = 12 + length;

let skipped = 0;
for (const { name, offset, size } of index.files) {
  const m = /^messages\/sc-(\d+)\.eml$/.exec(name);
  if (!m) continue;
  const { html } = await PostalMime.parse(buf.subarray(base + offset, base + offset + size));
  // A lone surrogate can't round-trip through UTF-8 JSON to Go.
  if (!html || !html.isWellFormed()) {
    skipped++;
    continue;
  }
  const row = { name: `${index.version}/${name}`, i: Number(m[1]), target: target === 'juice-9' ? target : '', html, options: {} };
  try {
    row.out = juice(html, {});
  } catch (err) {
    row.err = `${err.name}: ${err.message}`;
  }
  process.stdout.write(JSON.stringify(row) + '\n');
}
process.stderr.write(`${index.version}: skipped ${skipped} messages without a usable HTML body\n`);
