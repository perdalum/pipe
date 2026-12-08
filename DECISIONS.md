# Pipe decisions

## 2026-12-08 · Insert command output at the caret

Per wanted to type a command such as `date -I` and insert the result in the document. The board considered a second, output-only macOS Service, changing the existing selection Service to handle both cases, and a global shortcut that uses Accessibility to find the caret. For general commands, the UNIX seat also considered copying the output for manual paste.

| Seat | Vote and reason |
| --- | --- |
| Senior developer | Add an output-only Service. It preserves the selection filter’s contract and lets the source editor apply and undo the insertion. |
| Apple product advocate | Add the native insertion Service. The existing filter keeps its shortcut, and a second menu command makes the destination explicit. |
| Veteran UNIX hacker | Support native insertion for the inline date. For a general command prompt, prefer copy and manual paste unless the synchronous service can be tested for timeout, cancellation and failure. |
| UX/UI aesthete | Add a separately named insertion Service and shortcut. Its **Run and Insert** button tells the writer where Return will put the output. Preserve exact stdout for general commands. |

All four seats participated in two independent assessments. One agent covered the senior developer and UNIX seats. A second agent covered the Apple product and UX seats.

**Outcome.** Keep ⌃⌥⌘L for the selection filter and use ⌃⌥⌘I for insertion. The shared prompt runs insertion commands with empty standard input. The output-only Service waits for the command, returns text to the source editor on success, and cancels before the Service timeout. For Per’s inline date example, insertion removes one trailing LF or CRLF. This departs from the UX seat’s preference for exact stdout. Clipboard output retains the original line ending.

Revisit if Typora or Mail compose fails to insert at the caret, normal editing regularly exceeds the timeout, or dropping one line break disrupts a recurring command.

## 2026-12-08 · Execute selected command text directly

Per asked for a shortcut to execute selected text as a command immediately. The existing filter prompt and its **Use Selection as Command** option also serve people who want to inspect or edit the command first.

**Per’s decision.** Add **Pipe: Execute Selected Command** with its own shortcut. Per initially suggested ⌃⌥⌘Return. Typora interpreted it as a newline in the test document. Per asked to verify ⌃⌥⌘R, which executed the selected command in Typora and copied its output after macOS confirmation. Use ⌃⌥⌘R on this Mac. The command receives empty standard input. Success copies stdout and preserves the source text. Failure opens the command and diagnostic in the prompt for editing and retry. The native Service is marked restricted so macOS can ask permission to execute selected text. Per requested this workflow directly. No board vote was taken on it.

Revisit if the shortcut conflicts with a frequently used editor command or Per needs a different output destination.

## 2026-12-08 · Handle the execute shortcut directly in Typora

The native **Pipe: Execute Selected Command** Service could require **Run Service** confirmation each time Per ran selected command text. Per requested direct execution specifically for Typora.

**Per’s decision.** While Typora is in front, let Pipe handle ⌃⌥⌘R on the physical R key and read the selected text with the user’s Accessibility permission. Register Pipe as a macOS login item so the shortcut is available before Per opens a Pipe prompt. The native restricted Service keeps the same shortcut in other participating apps and remains available from Typora’s Services menu. This decision covers the execute shortcut. Selection filtering and caret insertion still use their original Services.

The earlier Services-only approach remains available to people who prefer macOS confirmation. Per chose the Typora-specific behavior directly. No board vote was taken.

Revisit if Typora stops exposing its current selection through Accessibility or the physical key conflicts with a frequently used Typora command.

## 2026-12-08 · Use the execute shortcut across apps

Per asked to use the same direct execution gesture in Typora, Mail, TextEdit, and other compatible apps without enabling each app separately.

**Per’s decision.** Extend the Typora shortcut to the frontmost app. When Per presses ⌃⌥⌘R, Pipe reads the focused control’s selected text using its existing Accessibility permission. With no selection, the shortcut does nothing. The restricted **Pipe: Execute Selected Command** remains a menu option for views that provide text through Services. Filtering and insertion continue to use ⌃⌥⌘L and ⌃⌥⌘I through Services. Per made this decision directly. No board vote was taken.

Revisit if a frequently used app exposes its selection only through Services, or the shortcut conflicts with another common command on Per’s Mac.

## 2026-12-08 · Remove one trailing newline from Pipe results

Per chose to apply the insertion rule to every output mode, including the displayed sample in Quick Command. Removing exactly one LF or CRLF makes a date or count paste inline while preserving intentionally repeated line endings. This supersedes the earlier decision to copy exact stdout. Revisit if pasting complete newline-terminated records becomes a frequent workflow.

## 2026-12-08 · Finder launch and working directory for 1.0

Per chose Quick Command as the window to open from Finder. Opening Pipe again brings the current prompt forward so a draft survives. Login and Service launches keep their own behavior. Each command starts in the home directory before reading `~/.piperc`, where an explicit `cd` can override it. Revisit if Pipe gains a workflow that supplies a specific working directory.
