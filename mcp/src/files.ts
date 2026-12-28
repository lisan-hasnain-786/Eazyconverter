import type { Stats } from "node:fs";
import { constants } from "node:fs";
import { open, readdir, realpath, stat, unlink } from "node:fs/promises";
import { homedir } from "node:os";
import path from "node:path";

/** A problem to tell the person about, in words that say what to do next. */
export class Problem extends Error {}

/** Every file type eazyConverter opens, with a name for it. */
export const KINDS: Record<string, string> = {
  pdf: "PDF", docx: "Word", html: "Web page", htm: "Web page", txt: "Plain text",
  md: "Markdown", markdown: "Markdown", rtf: "Rich text",
  png: "Picture", jpg: "Picture", jpeg: "Picture", heic: "Picture", tif: "Picture",
  tiff: "Picture", gif: "Picture", bmp: "Picture", webp: "Picture"
};

const MAX_FILE_BYTES = 200 * 1024 * 1024;
const MAX_ENTRIES_SCANNED = 20_000;

/** A folder the person chose. Claude sees its label, not the whole path. */
export interface Folder { label: string; root: string }

export interface FoundFile { file: string; shown: string }
export interface ListedFile { name: string; kind: string; bytes: number; modified: Date }

const extensionOf = (name: string) => path.extname(name).slice(1).toLowerCase();

/** Screenshots have a narrow space in their names, which often comes back as an ordinary one. */
const loose = (name: string) => name.normalize("NFC").replace(/\s/gu, " ").toLowerCase();

const inside = (root: string, file: string) => {
  const rest = path.relative(root, file);
  return rest === "" || (rest !== ".." && !rest.startsWith(".." + path.sep) && !path.isAbsolute(rest));
};

/** Hidden files, and other apps' files in the Library folder, stay out even when a chosen folder holds them. */
function isPrivate(root: string, file: string): boolean {
  const library = path.join(homedir(), "Library");
  if (!inside(library, root) && inside(library, file)) return true;
  return path.relative(root, file).split(path.sep).some(part => part.startsWith("."));
}

function explain(error: unknown, shown: string): Problem {
  const code = (error as NodeJS.ErrnoException).code;
  if (error instanceof Problem) return error;
  if (code === "EPERM" || code === "EACCES") {
    return new Problem(`macOS isn't letting Claude into "${shown}". In System Settings, go to Privacy & Security, then Files & Folders, and turn the folder on for Claude.`);
  }
  if (code === "ENOENT" || code === "ENOTDIR") {
    return new Problem(`There's no file or folder called "${shown}" in the folders you chose. Use eazyconverter_list_documents to see what's there.`);
  }
  if (code === "ENOSPC") return new Problem("The disk is full, so the new file wasn't saved.");
  return new Problem(`Couldn't use "${shown}" (${code ?? "unknown problem"}).`);
}

export class Folders {
  /** @param chosen the folders from the extension's settings */
  constructor(private readonly chosen: string[]) {}

  /** Worked out on every call, so an external disk can come and go. */
  async all(): Promise<Folder[]> {
    // Claude leaves the placeholder as it is when nothing has been chosen.
    const wanted = this.chosen.filter(folder => folder && !folder.includes("${"));
    if (wanted.length === 0) {
      throw new Problem("No folder has been chosen yet. In the Claude app's Settings, open Extensions, then eazyConverter, and choose a folder.");
    }
    const roots: string[] = [];
    for (const folder of wanted) {
      const root = await realpath(folder).catch(() => undefined);
      if (root && !roots.includes(root)) roots.push(root);
    }
    if (roots.length === 0) {
      throw new Problem("The chosen folder can't be found. It may have been moved or renamed, or its disk isn't connected. Choose it again in the extension's settings.");
    }
    return roots.map(root => {
      const label = path.basename(root) || root;
      const unique = roots.filter(other => path.basename(other) === path.basename(root)).length === 1;
      return { label: unique ? label : root, root };
    });
  }

  private show(folder: Folder, file: string): string {
    return path.join(folder.label, path.relative(folder.root, file));
  }

  /** Finds a file or folder by the name Claude gives, and refuses anything outside the chosen folders. */
  private async locate(given: string): Promise<{ folder: Folder; file: string; info: Stats }> {
    if (given.includes("\0")) throw new Problem("That isn't a file name.");
    const folders = await this.all();
    const typed = given.startsWith("~/") ? path.join(homedir(), given.slice(2)) : given;

    const candidates: string[] = [];
    if (path.isAbsolute(typed)) candidates.push(typed);
    else {
      for (const { label, root } of folders) {
        if (typed === label || typed.startsWith(label + "/")) candidates.push(path.join(root, typed.slice(label.length)));
      }
      for (const { root } of folders) candidates.push(path.join(root, typed));
    }

    let refused: unknown = Object.assign(new Error(), { code: "ENOENT" });
    for (const candidate of candidates) {
      // Check the words first, so nothing outside is looked up, then the real place, so a link can't lead out.
      const real = await this.exact(candidate, folders).catch(error => { refused = error; return undefined; });
      if (!real) continue;
      const folder = folders.find(({ root }) => inside(root, real));
      if (!folder || isPrivate(folder.root, real)) { refused = this.outside(given, folders); continue; }
      try {
        return { folder, file: real, info: await stat(real) };
      } catch (error) { refused = error; }
    }
    throw explain(refused, given);
  }

  private outside(given: string, folders: Folder[]): Problem {
    return new Problem(`"${given}" isn't in a folder you chose, so it can't be used. The chosen folders are: ${folders.map(f => f.label).join(", ")}. To add another, open the extension's settings in the Claude app.`);
  }

  private async exact(candidate: string, folders: Folder[]): Promise<string | undefined> {
    const full = path.resolve(candidate);
    // The person may have typed a path that goes through a link, such as /tmp, so compare real parents too.
    const parent = await realpath(path.dirname(full)).catch(() => path.dirname(full));
    const known = [full, path.join(parent, path.basename(full))];
    if (!known.some(place => folders.some(({ root }) => inside(root, place)))) throw this.outside(candidate, folders);
    try {
      return await realpath(full);
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error;
      if (!folders.some(({ root }) => inside(root, parent))) throw error;
      const matches = (await readdir(parent)).filter(name => loose(name) === loose(path.basename(full)));
      if (matches.length !== 1) throw error;
      return realpath(path.join(parent, matches[0]));
    }
  }

  /** A document that eazyConverter can open. */
  async document(given: string): Promise<FoundFile> {
    const { folder, file, info } = await this.locate(given);
    const shown = this.show(folder, file);
    if (info.isDirectory()) throw new Problem(`"${shown}" is a folder. Give the name of a document in it.`);
    if (!info.isFile()) throw new Problem(`"${shown}" isn't a document.`);
    if (!(extensionOf(file) in KINDS)) {
      throw new Problem(`eazyConverter can't open "${shown}". It opens PDF, Word (.docx), web pages, text, Markdown, RTF and pictures. For other types, such as .doc or .pages, save a copy as Word (.docx) first.`);
    }
    if (info.size > MAX_FILE_BYTES) throw new Problem(`"${shown}" is larger than 200 MB, which is too big to open here.`);
    if (info.size === 0) throw new Problem(`"${shown}" is empty.`);
    return { file, shown };
  }

  async read(found: FoundFile): Promise<Buffer> {
    try {
      const handle = await open(found.file, constants.O_RDONLY);
      try { return await handle.readFile(); } finally { await handle.close(); }
    } catch (error) { throw explain(error, found.shown); }
  }

  /** Newest first. Links are skipped, so a link can't lead out of the folder. */
  async list(within?: string, nameContains?: string): Promise<{ files: ListedFile[]; complete: boolean }> {
    let starts: { folder: Folder; directory: string }[];
    if (within) {
      const { folder, file, info } = await this.locate(within);
      if (!info.isDirectory()) throw new Problem(`"${within}" is a file, not a folder.`);
      starts = [{ folder, directory: file }];
    } else {
      starts = (await this.all()).map(folder => ({ folder, directory: folder.root }));
    }

    const files = new Map<string, ListedFile>();
    const search = nameContains ? loose(nameContains) : "";
    let scanned = 0;
    let refused: unknown;
    let opened = 0;
    for (const { folder, directory } of starts) {
      const waiting = [directory];
      while (waiting.length > 0 && scanned < MAX_ENTRIES_SCANNED) {
        const current = waiting.shift()!;
        const entries = await readdir(current, { withFileTypes: true }).catch(error => { refused = explain(error, this.show(folder, current)); return undefined; });
        if (!entries) continue;
        opened++;
        for (const entry of entries) {
          if (++scanned > MAX_ENTRIES_SCANNED) break;
          const file = path.join(current, entry.name);
          if (isPrivate(folder.root, file)) continue;
          // A folder with an ending is usually an app or a package, not a place for documents.
          if (entry.isDirectory()) { if (!/\.[a-z]{3,}$/i.test(entry.name)) waiting.push(file); continue; }
          const kind = KINDS[extensionOf(entry.name)];
          if (!entry.isFile() || !kind || !loose(entry.name).includes(search)) continue;
          const info = await stat(file).catch(() => undefined);
          if (info) files.set(file, { name: this.show(folder, file), kind, bytes: info.size, modified: info.mtime });
        }
      }
    }
    if (opened === 0 && refused) throw refused;
    return {
      files: [...files.values()].sort((a, b) => b.modified.getTime() - a.modified.getTime()),
      complete: scanned <= MAX_ENTRIES_SCANNED
    };
  }

  /** Works out where a new file goes, before any converting is done. */
  async destination(source: FoundFile, name?: string, folderName?: string): Promise<{ folder: Folder; directory: string; base: string }> {
    let directory = path.dirname(source.file);
    let folder = (await this.all()).find(({ root }) => inside(root, source.file))!;
    if (folderName) {
      const place = await this.locate(folderName);
      if (!place.info.isDirectory()) throw new Problem(`"${folderName}" is a file, not a folder.`);
      directory = place.file;
      folder = place.folder;
    }
    let base = (name ?? path.basename(source.file, path.extname(source.file))).trim();
    // "report.docx" and "report" both mean the same new file. The format decides the ending.
    if (name && extensionOf(base) in KINDS) base = base.slice(0, -path.extname(base).length);
    if (!base || base.startsWith(".") || /[/:\\\0-\x1f]/.test(base) || Buffer.byteLength(base) > 200) {
      throw new Problem("The new file's name can't be empty, start with a full stop, be very long, or contain a slash or colon.");
    }
    return { folder, directory, base };
  }

  /** Saves a new file. An existing file is never replaced: the new one gets a number instead. */
  async save(place: { folder: Folder; directory: string; base: string }, extension: string, data: Buffer): Promise<string> {
    for (let copy = 1; copy <= 1000; copy++) {
      const file = path.join(place.directory, `${place.base}${copy > 1 ? ` ${copy}` : ""}.${extension}`);
      const shown = this.show(place.folder, file);
      let handle;
      try {
        handle = await open(file, "wx");
      } catch (error) {
        if ((error as NodeJS.ErrnoException).code === "EEXIST") continue;
        throw explain(error, shown);
      }
      try {
        await handle.writeFile(data);
        await handle.close();
        return shown;
      } catch (error) {
        await handle.close().catch(() => {});
        await unlink(file).catch(() => {});
        throw explain(error, shown);
      }
    }
    throw new Problem("There are already a thousand files with that name. Choose another name.");
  }
}
