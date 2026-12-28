// Installs the finished extension the way the Claude app does, then uses it on real documents.
// Run ./build.sh first. The documents were made by python-docx, LibreOffice and pandoc, not by eazyConverter.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { copyFileSync, mkdtempSync, mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import path from "node:path";
import { after, before, test } from "node:test";
import { unpackExtension } from "@anthropic-ai/mcpb";
import { Client } from "@modelcontextprotocol/client";
import { StdioClientTransport } from "@modelcontextprotocol/client/stdio";

const here = import.meta.dirname;
// In the home folder, because that's where people's files are and where the converter is locked out.
const base = mkdtempSync(path.join(homedir(), "eazyconverter test "));
const installed = path.join(base, "extension");
const docs = path.join(base, "Documents");
let client;

const call = async (tool, args = {}) => {
  const result = await client.callTool({ name: `eazyconverter_${tool}`, arguments: args }, { timeout: 300_000 });
  console.log(`\n${tool} ${JSON.stringify(args)}\n${result.content[0].text}`);
  return { failed: result.isError === true, text: result.content[0].text };
};
const convert = async (file, format) => {
  const { failed, text } = await call("convert_document", { file, format });
  assert.ok(!failed, text);
  return { text, saved: path.join(base, text.match(/^Saved (.+?\.[a-z]+), a /)[1]) };
};

before(async () => {
  assert.ok(await unpackExtension({ mcpbPath: path.join(here, "../build/eazyconverter.mcpb"), outputDir: installed, silent: true }));
  mkdirSync(docs);
  for (const name of readdirSync(path.join(here, "documents"))) copyFileSync(path.join(here, "documents", name), path.join(docs, name));
  const { server } = JSON.parse(readFileSync(path.join(installed, "manifest.json"), "utf8"));
  const args = server.mcp_config.args.map(arg => arg.replace("${__dirname}", installed).replace("${user_config.folders}", docs));
  client = new Client({ name: "test", version: "1.0.0" });
  await client.connect(new StdioClientTransport({ command: process.execPath, args }));
});
after(async () => { await client?.close(); rmSync(base, { recursive: true, force: true }); });

test("the converter can't reach the network or the person's files", () => {
  const answer = execFileSync(path.join(installed, "server/eazyconverter-helper"), ["selfcheck"], { encoding: "utf8" });
  assert.deepEqual(JSON.parse(answer), { networkBlocked: true, readingFilesBlocked: true, writingFilesBlocked: true });
});

test("the converter runs on Apple silicon and Intel Macs", () => {
  const kinds = execFileSync("lipo", ["-archs", path.join(installed, "server/eazyconverter-helper")], { encoding: "utf8" });
  assert.deepEqual(kinds.trim().split(" ").sort(), ["arm64", "x86_64"]);
});

test("lists the documents", async () => {
  const { text } = await call("list_documents");
  for (const name of readdirSync(docs)) assert.ok(text.includes(`Documents/${name}`), text);
});

test("reads a Word document with its structure", async () => {
  const { text } = await call("read_document", { file: "handbook.docx" });
  for (const line of ["# Community garden handbook", "## Opening hours", "### What to bring", "| Day | Opens | Closes |", "1. Fill in the form", "- Gloves", "  - Sunscreen in summer"]) {
    assert.ok(text.split("\n").includes(line), `missing: ${line}`);
  }
  assert.match(text, /1 picture in the file isn't carried over/);
});

test("reads PDFs, scans, pictures, RTF and web pages", async () => {
  for (const name of ["handbook.pdf", "scan.pdf", "photo.png", "handbook.rtf", "handbook.html"]) {
    const { failed, text } = await call("read_document", { file: name });
    assert.ok(!failed, text);
    // Text recognition finds the words. Which lines are headings is a guess, so that isn't promised for pictures.
    assert.match(text, /^(scan|photo)/.test(name) ? /Community garden handbook/ : /^# Community garden handbook/m, name);
    assert.ok(!text.includes("DOCTYPE"), text);
    assert.match(text, /^3\. Collect your key/m, name);
  }
});

test("keeps the whole structure from Word to each format", async () => {
  for (const format of ["docx", "pdf", "html", "md"]) {
    const { text } = await convert("handbook.docx", format);
    assert.match(text, /all of its structure is there \(5 headings, 6 list items, 1 table\)/, format);
  }
  const { text, saved } = await convert("handbook.docx", "txt");
  assert.match(text, /Plain text can't hold real structure/);
  assert.match(readFileSync(saved, "utf8"), /Collect your key/);
});

test("turns a PDF and a scan into Word files with real headings and lists", async () => {
  for (const name of ["handbook.pdf", "scan.pdf"]) {
    const { text, saved } = await convert(name, "docx");
    assert.match(text, /everything the converter worked out from the original is there/);
    assert.match(text, /worked out from text size/);
    const xml = execFileSync("unzip", ["-p", saved, "word/document.xml"], { encoding: "utf8" });
    if (name === "handbook.pdf") assert.match(xml, /<w:pStyle w:val="Heading1"\/><\/w:pPr><w:r><w:t[^>]*>Community garden handbook/);
    assert.match(xml, /<w:numPr>/, name);
  }
});

test("leaves the originals exactly as they were", () => {
  for (const name of readdirSync(path.join(here, "documents"))) {
    assert.deepEqual(readFileSync(path.join(docs, name)), readFileSync(path.join(here, "documents", name)), name);
  }
});

test("refuses empty, blank and damaged files, saves nothing, and keeps working", async () => {
  const whole = readFileSync(path.join(docs, "handbook.docx"));
  const bad = {
    "empty.pdf": "", "blank.txt": "\n\n  \n", "fake.docx": "This is only text.", "fake.pdf": "This is only text.", "fake.png": "This is only text.",
    "cut.docx": whole.subarray(0, whole.length / 2),
    "scrambled.docx": Buffer.from(whole.map((byte, i) => i > 200 && i < whole.length - 3000 && i % 7 === 0 ? byte ^ 0x5a : byte))
  };
  for (const [name, data] of Object.entries(bad)) writeFileSync(path.join(docs, name), data);
  const count = readdirSync(docs).length;
  for (const name of Object.keys(bad)) {
    const { failed, text } = await call("convert_document", { file: name, format: "html" });
    assert.ok(failed, `${name}: ${text}`);
  }
  assert.equal(readdirSync(docs).length, count);
  assert.ok(!(await call("read_document", { file: "handbook.docx" })).failed);
});
