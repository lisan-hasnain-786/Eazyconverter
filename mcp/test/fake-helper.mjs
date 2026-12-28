// Stands in for the Mac converter, so the server's own rules can be tested on any computer.
import { readFileSync } from "node:fs";
const [command, name, format] = process.argv.slice(2);
const input = readFileSync(0, "utf8");
if (input.startsWith("CRASH")) process.exit(3);
if (input.startsWith("KILL")) process.kill(process.pid, "SIGKILL");
const structure = { headingLevels: input.startsWith("SKIP") ? [1, 3] : [1, 2], tables: 1, tablesWithoutHeaders: 0, listItems: 2 };
const answer = input.startsWith("BAD") ? { error: "This Word document appears to be damaged." }
  : command === "read"
    ? { title: name, language: "en", words: input.split(/\s+/).length, headings: [{ level: 1, text: "SECRET heading" }], structure, picturesLeftOut: 0, notes: [], markdown: input }
    : { words: 3, language: "en", source: structure, saved: structure, picturesLeftOut: 1, notes: [], losses: [] };
process.stdout.write(JSON.stringify(answer) + "\n" + (command === "convert" && !answer.error ? `new ${format} file\n\n` : ""));
