import { spawn } from "node:child_process";
import { chmod } from "node:fs/promises";
import { release } from "node:os";
import path from "node:path";
import { Problem } from "./files.ts";

export interface Structure {
  headingLevels: number[];
  tables: number;
  tablesWithoutHeaders: number;
  listItems: number;
}

export interface ReadAnswer {
  title: string;
  language: string;
  words: number;
  headings: { level: number; text: string }[];
  structure: Structure;
  picturesLeftOut: number;
  notes: string[];
  markdown: string;
}

export interface ConvertAnswer {
  words: number;
  language: string;
  source: Structure;
  saved: Structure;
  picturesLeftOut: number;
  notes: string[];
  losses: string[];
}

const HELPER = path.join(__dirname, "eazyconverter-helper");
const TIME_LIMIT_MS = 10 * 60 * 1000;

const BLOCKED = "macOS stopped eazyConverter's converter from starting, because it isn't from an identified developer. In System Settings, go to Privacy & Security. Near the bottom it says eazyconverter-helper was blocked. Choose Open Anyway, then try again.";

/**
 * Runs the converter on one document. It gets the bytes and the file's name, never its place on the Mac,
 * and a new process each time, so a damaged file can't affect anything else.
 */
export async function run<T>(args: string[], input: Buffer, signal: AbortSignal): Promise<{ answer: T; file: Buffer }> {
  // macOS 14 is Darwin 23.
  if (process.platform === "darwin" && Number(release().split(".")[0]) < 23) {
    throw new Problem("eazyConverter needs macOS 14 or later.");
  }
  // Some ways of unpacking the extension lose the mark that says this file is a program.
  await chmod(HELPER, 0o755).catch(() => {});

  const output = await new Promise<Buffer>((resolve, reject) => {
    const child = spawn(HELPER, args, { stdio: ["pipe", "pipe", "ignore"], env: { HOME: process.env.HOME, TMPDIR: process.env.TMPDIR, LANG: process.env.LANG } });
    const chunks: Buffer[] = [];
    let stopped: string | undefined;
    const stop = (why: string) => { stopped = why; child.kill("SIGKILL"); };
    const timer = setTimeout(() => stop("This document took longer than ten minutes, so the converter gave up. Try splitting it into smaller files."), TIME_LIMIT_MS);
    const cancel = () => stop("Stopped.");
    signal.addEventListener("abort", cancel, { once: true });
    if (signal.aborted) cancel();

    child.stdout.on("data", chunk => chunks.push(chunk));
    // If the converter stops early, writing to it fails. Its exit says why, so ignore this one.
    child.stdin.on("error", () => {});
    child.stdin.end(input);
    child.on("error", error => {
      clearTimeout(timer);
      signal.removeEventListener("abort", cancel);
      const code = (error as NodeJS.ErrnoException).code;
      reject(new Problem(code === "EPERM" || code === "EACCES" ? BLOCKED
        : "The converter is missing from this extension. Remove eazyConverter from Claude's extensions and install it again."));
    });
    child.on("close", (status, killedBy) => {
      clearTimeout(timer);
      signal.removeEventListener("abort", cancel);
      if (stopped) return reject(new Problem(stopped));
      if (chunks.length > 0) return resolve(Buffer.concat(chunks));
      // macOS kills a program it won't allow before it can say anything.
      if (killedBy === "SIGKILL") return reject(new Problem(BLOCKED));
      reject(new Problem("eazyConverter couldn't read this file. It may be damaged."));
    });
  });

  const end = output.indexOf(10);
  let answer: T & { error?: string };
  try {
    answer = JSON.parse(output.subarray(0, end < 0 ? output.length : end).toString("utf8"));
  } catch {
    throw new Problem("eazyConverter couldn't finish this file. It may be damaged.");
  }
  if (answer.error) throw new Problem(answer.error);
  return { answer, file: end < 0 ? Buffer.alloc(0) : output.subarray(end + 1) };
}
