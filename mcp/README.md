# eazyConverter for Claude

This extension lets Claude read and convert documents on your Mac with eazyConverter's own converter. You ask in a chat, for example:

- "Turn report.pdf into an accessible Word file."
- "Which documents in my folder are about the garden?"
- "Read me the headings in handbook.docx, then the part on opening hours."

You don't need the eazyConverter app for it to work. It needs macOS 14 or later and the Claude app for Mac. It doesn't work in Claude on the web or on a phone, because the files are on your Mac.

## Install it

1. Download the extension. On the "Claude extension" run's page on GitHub, go to the Artifacts heading and choose "eazyConverter for Claude". If you get a zip file, open it to get `eazyconverter.mcpb`.
2. In the Claude app, open Settings with Command-Comma. Choose Desktop app, then the Manage button for Extensions. In older versions, choose Extensions.
3. Choose Advanced settings, then Install Extension, and pick `eazyconverter.mcpb`.
4. Follow the prompts to install it.
5. Under "Folders Claude can use", choose a folder. A folder made just for this is safest.
6. Make sure the extension is turned on, then ask Claude, "What documents can you see in eazyConverter?"

If the folder is in Documents, Desktop or Downloads, macOS may ask whether Claude can open files there. Choose Allow.

### If macOS blocks it

The extension isn't signed with an Apple Developer ID yet. If macOS says it can't verify `eazyconverter-helper`, choose Done. Open System Settings, then Privacy & Security, and choose Open Anyway near the bottom. Then ask Claude again.

## What it can and can't do

| Claude can | Claude can't |
| --- | --- |
| See the names, sizes and dates of documents in the folders you chose | See any other folder, hidden files, or links that lead somewhere else |
| Read those documents when you ask | Change, replace, move or delete a file |
| Save a converted copy in those folders | Save anywhere else |

If a name is taken, the new file gets a number, such as "report 2.docx".

## What leaves your Mac

The converting, text recognition and picture descriptions all happen on your Mac. The converter has no internet access: it shuts itself off from the network, and from your files, before it opens a document.

What the extension tells Claude becomes part of your chat, so it goes to Anthropic like anything you type:

- **Listing:** file names, sizes and dates.
- **Converting:** the file's name, how many words, headings, lists and tables it has, its language, and any heading levels it skips. None of the document's words.
- **Reading:** the document's words. Ask Claude only to convert a file if you don't want that.

## Check what you get

After converting, the extension opens the new file again and counts its headings, lists and tables. For a PDF it counts the tags. Claude tells you if anything was lost.

Headings in PDFs, scans, RTF files and pictures are worked out from how the text looks, so check them. Tables in a PDF, a scan or an RTF file come across as ordinary text. Pictures inside documents aren't carried over.

## Tools

| Tool | What it does |
| --- | --- |
| `eazyconverter_list_documents` | Lists documents, newest first |
| `eazyconverter_read_document` | Gives a document as Markdown, in parts if it's long |
| `eazyconverter_convert_document` | Saves a copy as `docx`, `pdf`, `html`, `txt` or `md` |

## Build and test it

You need a Mac with Xcode, and Node 20 or later.

```
cd mcp
./build.sh
npm test
npm run test:mac
```

`build.sh` makes `build/eazyconverter.mcpb`. `npm test` checks the rules about folders and names. `npm run test:mac` unpacks the finished extension and uses it on the documents in `test/documents`.

- `helper/main.swift` is the converter. It's compiled with the app's own `Import`, `Export`, `Model` and `Util` code, so a fix in the app reaches the extension too.
- `src/` is the server Claude talks to. It uses the official MCP SDK, and it alone touches files.
- To sign the converter, set `MACOS_SIGNING_IDENTITY` to a Developer ID before you run `build.sh`.
