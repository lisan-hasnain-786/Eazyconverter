// The server's own rules, tested with a stand-in for the Mac converter.
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { chmodSync, copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import path from "node:path";
import { after, before, test } from "node:test";
import { Client } from "@modelcontextprotocol/client";
import { StdioClientTransport } from "@modelcontextprotocol/client/stdio";

const here = import.meta.dirname;
const base = mkdtempSync(path.join(tmpdir(), "eazy-"));
const docs = path.join(base, "Documents");
const outside = path.join(base, "Private");
const entry = path.join(base, "server", "index.js");
let client;

const connect = async (...folders) => {
  const c = new Client({ name: "test", version: "1.0.0" });
  await c.connect(new StdioClientTransport({ command: process.execPath, args: [entry, ...folders] }));
  return c;
};
const call = async (tool, args = {}, c = client) => {
  const result = await c.callTool({ name: `eazyconverter_${tool}`, arguments: args });
  return { failed: result.isError === true, text: result.content[0].text };
};
const refused = async (tool, args, pattern) => {
  const { failed, text } = await call(tool, args);
  assert.ok(failed, `expected a refusal, got: ${text}`);
  if (pattern) assert.match(text, pattern);
  return text;
};

before(async () => {
  for (const folder of ["server", "Documents/Letters", "Documents/.hidden", "Documents/Thing.app", "Private"]) mkdirSync(path.join(base, folder), { recursive: true });
  copyFileSync(path.join(here, "../build/extension/server/index.js"), entry);
  // The server gives its converter almost no settings, so name the exact Node to run the stand-in with.
  copyFileSync(path.join(here, "fake-helper.mjs"), path.join(base, "server", "fake.mjs"));
  writeFileSync(path.join(base, "server", "eazyconverter-helper"), `#!/bin/sh\nexec "${process.execPath}" "${path.join(base, "server", "fake.mjs")}" "$@"\n`);
  // Left without its program mark on purpose: some unpackers lose it.
  chmodSync(path.join(base, "server", "eazyconverter-helper"), 0o644);
  const write = (file, words) => writeFileSync(path.join(base, file), words);
  write("Documents/plan.md", "SECRET words here");
  write("Documents/Letters/letter.docx", "x");
  write("Documents/Screenshot at 3.04\u202fPM.png", "x");
  write("Documents/empty.pdf", "");
  write("Documents/old.doc", "x");
  write("Documents/bad.docx", "BAD");
  write("Documents/crash.pdf", "CRASH");
  write("Documents/kill.pdf", "KILL");
  write("Documents/skip.md", "SKIP");
  write("Documents/long.txt", Array.from({ length: 9000 }, (_, i) => `word${i}`).join(" "));
  write("Documents/.env.txt", "SECRET");
  write("Documents/.hidden/a.txt", "SECRET");
  write("Documents/Thing.app/a.txt", "x");
  write("Private/diary.txt", "SECRET");
  symlinkSync(path.join(outside, "diary.txt"), path.join(docs, "link.txt"));
  symlinkSync(outside, path.join(docs, "linked"));
  client = await connect(docs);
});
after(async () => { await client.close(); rmSync(base, { recursive: true }); });

test("offers three tools, each clear about what it changes", async () => {
  const { tools } = await client.listTools();
  assert.deepEqual(tools.map(t => t.name), ["eazyconverter_list_documents", "eazyconverter_read_document", "eazyconverter_convert_document"]);
  assert.deepEqual(tools.map(t => t.annotations.readOnlyHint), [true, true, false]);
  assert.ok(tools.every(t => t.title && t.annotations.openWorldHint === false && t.annotations.destructiveHint === false));
});

test("answers apps that use the older way of connecting", async () => {
  const child = spawn(process.execPath, [entry, docs], { stdio: ["pipe", "pipe", "inherit"] });
  const send = message => child.stdin.write(JSON.stringify({ jsonrpc: "2.0", ...message }) + "\n");
  const replies = {};
  const done = new Promise(resolve => {
    let buffer = "";
    child.stdout.on("data", chunk => {
      buffer += chunk;
      const lines = buffer.split("\n");
      buffer = lines.pop();
      for (const line of lines) { const m = JSON.parse(line); replies[m.id] = m; }
      if (replies[2]) resolve();
    });
  });
  send({ id: 1, method: "initialize", params: { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "old", version: "1" } } });
  send({ method: "notifications/initialized" });
  send({ id: 2, method: "tools/list" });
  await done;
  child.kill();
  assert.equal(replies[1].result.protocolVersion, "2025-06-18");
  assert.equal(replies[2].result.tools.length, 3);
});

test("lists documents only, without hidden files, links or whole paths", async () => {
  const { text } = await call("list_documents", { limit: 200 });
  for (const name of ["Documents/plan.md", "Documents/Letters/letter.docx"]) assert.ok(text.includes(name), text);
  for (const name of [".env", ".hidden", "link", "Private", "old.doc", "Thing.app", base]) assert.ok(!text.includes(name), `${name} in ${text}`);
  assert.match((await call("list_documents", { name_contains: "LETTER" })).text, /^1 document\./);
  const page = (await call("list_documents", { limit: 2 })).text;
  assert.match(page, /offset=2/);
});

test("reads a document by any sensible name", async () => {
  for (const file of ["Documents/plan.md", "plan.md", path.join(docs, "plan.md"), "PLAN.md"]) {
    const { failed, text } = await call("read_document", { file });
    assert.ok(!failed && text.includes("SECRET words here"), `${file}: ${text}`);
  }
  // The narrow space in a screenshot's name often comes back as an ordinary one.
  assert.ok(!(await call("read_document", { file: "Documents/Screenshot at 3.04 PM.png" })).failed);
});

test("stays inside the chosen folder", async () => {
  for (const file of [
    path.join(outside, "diary.txt"), "../Private/diary.txt", "Documents/../../Private/diary.txt", "Documents/../Private/diary.txt",
    "Documents/link.txt", "Documents/linked/diary.txt", "Documents/.env.txt", "Documents/.hidden/a.txt", "/etc/hosts", "~/.ssh/id_rsa", "plan.md\0.txt"
  ]) {
    for (const [tool, extra] of [["read_document", {}], ["convert_document", { format: "docx" }]]) {
      const text = await refused(tool, { file, ...extra });
      assert.ok(!text.includes("SECRET"), text);
    }
  }
  for (const folder of [outside, "../Private", "Documents/linked", "/"]) {
    await refused("list_documents", { folder });
    await refused("convert_document", { file: "plan.md", format: "docx", folder });
  }
  for (const new_name of ["../Private/x", "/tmp/x", ".hidden", "a:b", "", " ", "x".repeat(300)]) {
    await refused("convert_document", { file: "plan.md", format: "docx", new_name });
  }
  assert.deepEqual(readdirSync(outside), ["diary.txt"]);
});

test("doesn't say whether a file outside exists", async () => {
  const real = await refused("read_document", { file: path.join(outside, "diary.txt") });
  const made = await refused("read_document", { file: path.join(outside, "nothing.txt") });
  assert.equal(real.replaceAll("diary", "nothing"), made);
});

test("never replaces a file, the original included", async () => {
  writeFileSync(path.join(docs, "plan.docx"), "mine");
  assert.match((await call("convert_document", { file: "plan.md", format: "docx" })).text, /^Saved Documents\/plan 2\.docx/);
  assert.match((await call("convert_document", { file: "plan.md", format: "md" })).text, /^Saved Documents\/plan 2\.md/);
  assert.equal(readFileSync(path.join(docs, "plan.docx"), "utf8"), "mine");
  assert.equal(readFileSync(path.join(docs, "plan.md"), "utf8"), "SECRET words here");
  assert.equal(readFileSync(path.join(docs, "plan 2.docx"), "utf8"), "new docx file\n\n");
  assert.match((await call("convert_document", { file: "plan.md", format: "pdf", new_name: "Final v1.2.pdf", folder: "Letters" })).text, /^Saved Documents\/Letters\/Final v1\.2\.pdf/);
  const both = await Promise.all([1, 2, 3].map(() => call("convert_document", { file: "plan.md", format: "html" })));
  assert.equal(new Set(both.map(r => r.text.split(",")[0])).size, 3);
});

test("converting sends none of the document's words", async () => {
  const { text } = await call("convert_document", { file: "plan.md", format: "docx" });
  assert.ok(!text.includes("SECRET"), text);
  assert.match(text, /2 headings, 2 list items, 1 table/);
  assert.match((await call("convert_document", { file: "skip.md", format: "docx" })).text, /heading 2 \(goes from level 1 to level 3\)/);
});

test("gives long documents in parts, with nothing lost between them", async () => {
  let offset = 0, words = "";
  for (let part = 0; part < 20; part++) {
    const { text } = await call("read_document", { file: "long.txt", offset });
    words += " " + text.split(/The document:|continued:/)[1].split("There's more")[0].trim();
    const next = text.match(/offset=(\d+)/);
    if (!next) break;
    offset = Number(next[1]);
  }
  assert.deepEqual(words.trim().split(/\s+/), readFileSync(path.join(docs, "long.txt"), "utf8").split(" "));
});

test("says what went wrong in plain words, and saves nothing", async () => {
  await refused("read_document", { file: "missing.pdf" }, /no file or folder called/);
  await refused("read_document", { file: "Letters" }, /is a folder/);
  await refused("convert_document", { file: "empty.pdf", format: "docx" }, /is empty/);
  await refused("convert_document", { file: "old.doc", format: "docx" }, /save a copy as Word/);
  await refused("convert_document", { file: "bad.docx", format: "pdf" }, /damaged/);
  await refused("convert_document", { file: "crash.pdf", format: "docx" }, /damaged/);
  await refused("convert_document", { file: "kill.pdf", format: "docx" }, /Open Anyway/);
  for (const name of ["empty.docx", "bad.pdf", "crash.docx", "kill.docx"]) assert.ok(!existsSync(path.join(docs, name)), name);
});

test("explains a folder that isn't chosen, or has gone", async () => {
  for (const [args, pattern] of [[[], /No folder has been chosen/], [["${user_config.folders}"], /No folder has been chosen/], [[path.join(base, "gone")], /can't be found/]]) {
    const c = await connect(...args);
    const { failed, text } = await call("list_documents", {}, c);
    await c.close();
    assert.ok(failed);
    assert.match(text, pattern);
  }
});

test("keeps other apps' files out when the whole home folder is chosen", { skip: !existsSync(path.join(homedir(), "Library")) }, async () => {
  const c = await connect(homedir());
  const { failed } = await call("list_documents", { folder: path.join(homedir(), "Library") }, c);
  await c.close();
  assert.ok(failed);
});
