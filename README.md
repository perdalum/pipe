<img src="docs/images/pipe-icon.png" alt="Pipe app icon, a curved briar pipe on an ivory background" width="128" height="128">

# Pipe

![Pipe running shell commands on text selected in Microsoft Word](docs/images/Pipe-demo-small.gif)

Pipe runs shell commands on selected text in Mac apps. You can also open a quick command from Finder or another app to look something up.

After assigning the filter shortcut in **Shortcuts…**, select text in an editor, press **⌃⌥⌘L**, enter `sort | uniq`, and press Return. Paste the sorted, distinct lines with **⌘V**.

This is created by me as director and GPT-6.2 Astra as coder.

[Build and install](#build-and-install) · [Shell configuration](#configure-pipes-shell) · [Changelog](ChangeLog) · [MIT License](LICENSE)

| Shortcut | Command | Example |
| --- | --- | --- |
| **⌃⌥⌘L** (suggested) | **Pipe…** | Select three lines in Typora or Mail, enter `grep dalum \| wc -l`, and press Return. The selection supplies standard input. Paste the count with ⌘V. |
| **⌃⌥⌘I** (suggested) | **Pipe: Insert Command Output…** | Place the caret in editable text, enter `date -I`, and press Return. The command gets empty standard input. The editor inserts the date at the caret and keeps the general clipboard available for your next paste. |
| **⌃⌥⌘R** | **Execute selected command** | Select the literal text `date -I` and press the shortcut. Pipe immediately executes the selection with empty standard input and copies successful output to the clipboard. The command stays in the source document. See [Known app incompatibilities](#known-app-incompatibilities). |
| **⌃⌥⌘Space** | **Quick Command** | From Finder, press the shortcut, type `date`, and press Return. The result appears in Pipe. Escape closes the prompt. |

For a selected command you want to inspect or edit first, press **⌃⌥⌘L**, then **⌘U** for **Use Selection as Command**. Pipe fills the command field with the selected text and switches to empty standard input. You can edit, preview, or press Return to run and copy. If execution fails, Pipe shows the command and its diagnostic in an editable prompt for retry. The clipboard keeps its previous contents.

### Known app incompatibilities

| App | Affected command | What to expect |
| --- | --- | --- |
| WriteRoom 4.0.2 | **Pipe…** (⌃⌥⌘L) | The prompt stays closed even when you select text and choose **Pipe…** from the Services menu. **Insert Command Output** (⌃⌥⌘I) and **Execute selected command** (⌃⌥⌘R) still work. |
| Microsoft Word | **Execute selected command** (⌃⌥⌘R) | The direct shortcut can fail in the document body. The **Pipe…** selection filter works, as shown in the demo above. To run a selected command through that prompt, press **⌃⌥⌘L**, then **⌘U**, then **Return**. |

In WriteRoom, the failure occurs when the editor hands the selection to macOS Services. With three words selected, WriteRoom invoked a test Service but supplied an empty Services pasteboard with no data types. TextEdit sent the same three words as plain text in the same test. Pipe needs that text as standard input to open the filter prompt. Insertion takes no input, and direct execution reads the selection through Accessibility.

To count words in WriteRoom, select the passage and press **⌘C**. Open **Quick Command** (**⌃⌥⌘Space**), enter `pbpaste | wc -w`, and press **Return** to see the count. Press **⌘Return** to copy the count if you need it.

### Customize the global shortcuts

Open **Shortcuts…** in any Pipe prompt. Click **Edit…** beside an action, choose the modifiers and key, and click **Save**. Pipe reads your existing assignments and detects conflicts with other Pipe commands and assigned Services.

Filter and insertion use the source app’s Services support. Pipe updates their macOS shortcut assignments when you save. Execute and Quick Command register their shortcuts while Pipe is running.

### Quick Command

Double-click **Pipe.app** in Finder to open Quick Command. If a prompt is already open, Finder brings that prompt and its draft forward. You can also press **⌃⌥⌘Space** even when the frontmost app has no text field. Type `date`, `pwd`, or a command from your `~/.piperc` and press **Return** to see its output in the prompt. Each run gets empty standard input. Pipe shows the complete UTF-8 output. Drag an edge or corner of the Pipe window to show more rows or columns, or scroll through the result. **⌘Return** (or **Copy Result**) copies the entire result and closes Pipe, returning you to the app where you opened it. This copies the last visible result even if you have edited the command since running it. Plain Return runs the command again. You can edit and run again, recall a command with ↑, or press Escape to close. Quick Command works without Accessibility access.

### Execute a selected command

Select a command such as `date -I` and press **Control–Option–Command–R**. Pipe asks the frontmost app for its selected text through macOS Accessibility. One Accessibility grant covers all apps whose focused view supplies selected text. After half a second, a small “Running…” message appears if the command is still running. Once Pipe has copied the result, “Copied to clipboard” appears for two seconds. You can press ⌘V in the source app while the message is visible. When a text control reports an empty selection, the shortcut does nothing. The default uses the physical R position. Pipe shows the corresponding key for your keyboard layout in its shortcut settings.

If Pipe reports that it cannot read the selection, the view may still expose it through Services. In those views, choose **Services → Pipe: Execute Selected Command**. This menu command is a restricted macOS Service, so macOS can ask you to confirm with **Run Service**.

### Insert command output

Insertion uses the editor’s native text replacement. An existing editable selection is replaced, and the editor handles Undo. Empty insertion output leaves the document intact. Returning text requires the editor to wait while Pipe’s prompt is open. Escape cancels the insertion, and the prompt expires after about 15 minutes. A read-only message can supply selected text to the two clipboard Services. To insert into Mail, use a compose window.

### Work in the command prompt

In the command field or Quick Command, type `cat ./` and press **Tab** to see the files and folders next to the saved document. A single match completes immediately. You can also complete `../`, a bare filename such as `cat rep`, a nested path such as `cat notes/dr`, and paths beginning with `~/` or `/`. Relative completion uses Pipe’s starting folder ($HOME in Quick Command or when no document folder is available). A `cd` in your command or `~/.piperc` affects execution only. For example, `cp ~/Dow` becomes `cp ~/Downloads/` when Downloads is the only match. With a partial filename and several matches, Tab fills their common prefix. Press Tab again to see the names below the field, then type more of the name to narrow the match. Pipe escapes spaces and shell punctuation as it inserts them. Outside a supported path, Tab moves focus as usual.

In the command field, ↑ recalls older commands and ↓ moves forward. Moving past the newest command restores the draft you were typing. You can edit a recalled command and press Return to run it on the current selection. Pipe keeps the 100 most recent distinct commands you submitted, including commands that failed, in its local preferences. Browsing and cancelling leave the saved history intact.

To search, press **⌘F** in Pipe and type a fragment such as `wc`. Pipe matches it anywhere in a saved command, ignoring case. The newest match appears first. Use ↓ and ↑ to browse matches, then Return to bring one into the command field. Edit it if needed and press Return again to run it. Escape backs out of search and restores the command you were typing.

When you filter a selection, execute selected text, or insert at the caret, Pipe asks the source app for the document’s file URL using its existing Accessibility access. For a saved file, relative paths start in its containing folder. For example, with `~/Notes/draft.md` open, `pwd` prints your Notes folder. If the app supplies no accessible local file (such as an unsaved document or an ordinary Mail message), Pipe starts in `$HOME`. If Pipe needs Accessibility permission, the selection and insertion prompts tell you. Enable the installed Pipe in **System Settings → Privacy & Security → Accessibility**, then invoke the Service again from the document. Quick Command also starts in `$HOME`. Pipe then starts noninteractive `/bin/zsh -f` and reads your optional `~/.piperc`, so an explicit `cd` there still takes precedence.

By default, Pipe removes exactly one trailing LF or CRLF before displaying, copying, or inserting successful output. Internal line breaks, trailing spaces, and any earlier line endings are preserved. A nonzero exit leaves partial output uncommitted and shows the status and diagnostic in the prompt so you can edit and retry. Escape closes the prompt and cancels an active command.

Choose **Preview** or press **⌘Return** to run the command with the current input and inspect the complete output below the field. Drag a window edge to give the preview more room. The prompt stays open so you can edit the command and preview it again. A preview executes the whole command, including any side effects. Return runs the current command again and delivers the result using **Run and Copy** or **Run and Insert**.

### Configure Pipe’s shell

Run `./software/install-piperc.zsh` once from a terminal with the PATH you want. It creates `~/.piperc` and preserves an existing copy. The file puts the captured directories ahead of the PATH inherited by Pipe and removes duplicates. Edit that list when your tool directories change. Pipe skips your personal `.zprofile`, `.zshrc`, and `.zshenv`.

Choose **Edit .piperc…** (⌘,) in the prompt to open the configuration in your Mac’s default plain-text editor. Pipe creates an empty file if needed. Your draft stays in the prompt. Save your changes and preview or run the command again to use them.

To keep the final newline, add this line to `~/.piperc` and save:

```zsh
PIPE_PRESERVE_TRAILING_NEWLINE=1
```

Set it to `0` or remove the line to resume trimming. The setting applies to the next run or preview. Full runs preserve the complete UTF-8 output in this mode. In Quick Command, **⌘Return** copies the complete result with its original line endings.

Define ordinary zsh aliases and functions in `~/.piperc`. The starter file includes `words` to count words and `upper` to convert text to uppercase. Both work in pipelines, such as `upper | sort`. Pipe rereads the file for every submitted command.

### Build and install

Use a Mac with Xcode 16 or later. Pipe targets macOS 14 or later and uses SwiftUI, AppKit and Foundation. Open `software/Pipe.xcodeproj` to edit the app. From the repository root, build and install a local copy with:

```sh
xcodebuild -project software/Pipe.xcodeproj -scheme Pipe -configuration Release \
  -derivedDataPath "$TMPDIR/PipeBuild" build
mkdir -p "$HOME/Applications"
ditto "$TMPDIR/PipeBuild/Build/Products/Release/Pipe.app" "$HOME/Applications/Pipe.app"
```

Double-click the installed **Pipe.app** in Finder and choose **Shortcuts…** to assign the filter and insert Services. If upgrading from the Automator prototype, clear its old count shortcut if it conflicts.

### Enable Pipe at login

At login, Pipe starts quietly so its shortcuts are available. With Pipe quit, run the following command once. It opens the installed copy, registers it as a macOS login item, and requests Accessibility access. The earlier setup flag `--setup-typora-shortcut` is also accepted.

```sh
open "$HOME/Applications/Pipe.app" --args --setup-shortcut
```

In **System Settings → Privacy & Security → Accessibility**, enable **Pipe** once for your account. Pipe reads the current selection when you press the shortcut. In **System Settings → General → Login Items & Extensions**, you can enable or disable **Pipe** at login. A locally rebuilt copy can need fresh approval. If macOS keeps asking, remove the old Pipe entry with **−**, click **+**, and use **⇧⌘G** to select the copy you run (on this Mac, `/Applications/Pipe.app`). Enable that copy and relaunch Pipe.

### Test

```sh
swiftc -swift-version 6 software/Sources/PathCompletion.swift software/Tests/PathCompletionTests.swift \
  -o "$TMPDIR/pipe-path-tests"
"$TMPDIR/pipe-path-tests"

swiftc -swift-version 6 software/Sources/{SelectedCommandText,ShellRunner}.swift software/Tests/ShellRunnerTests.swift \
  -o "$TMPDIR/pipe-runner-tests"
"$TMPDIR/pipe-runner-tests"

swiftc -swift-version 6 software/Sources/CommandHistory.swift software/Tests/CommandHistoryTests.swift \
  -o "$TMPDIR/pipe-history-tests"
"$TMPDIR/pipe-history-tests"

swiftc -swift-version 5 software/Sources/ExecutionStatusPanel.swift software/Tests/ExecutionStatusTests.swift \
  -o "$TMPDIR/pipe-status-tests"
"$TMPDIR/pipe-status-tests"

swiftc -swift-version 5 software/Sources/{ExecuteSelectionShortcut,ServiceShortcutEditor,ShortcutSettings}.swift \
  software/Tests/ServiceShortcutTests.swift -o "$TMPDIR/pipe-shortcut-tests"
"$TMPDIR/pipe-shortcut-tests"

swiftc -swift-version 5 software/Sources/{CommandHistory,CommandPrompt,ConfigurationEditor,ExecuteSelectionShortcut,ServiceShortcutEditor,ShellRunner,ShortcutSettings}.swift \
  software/Tests/QuickCommandTests.swift -o "$TMPDIR/pipe-quick-tests"
"$TMPDIR/pipe-quick-tests"
```

For the 1.0.0 release, the shell tests also covered `pwd -P` from a different launch directory and an explicit `cd` in `~/.piperc`. In Finder, reopening Pipe preserved a Quick Command draft, Return displayed its output, and ⌘Return copied it. In Typora, ⌃⌥⌘L filtered selected text and ⌃⌥⌘I inserted output that one Undo removed. In a read-only Mail message, ⌃⌥⌘L followed by ⌘U loaded the selected command, and Return copied its result.

On 7 December 2026 the runner tests passed on macOS 27.2.1. In a separate hands-on check, ⌃⌥⌘L opened Pipe with the command field focused in both Typora and Mail. The Typora count produced `2`. In Mail, a command that wrote partial output and exited with status 7 showed its diagnostic. Editing the command to `wc -w` and pressing Return produced `1` from the same selection. The clipboard checks included the spaces and newline printed by `wc`.

For a focus regression check, select a word in Typora, run `tr '[:lower:]' '[:upper:]'` with Return, and press ⌘V as soon as the prompt closes. The uppercase word should replace the selection, and ⌘Z should restore it. Repeat in a Mail draft using the **Run and Copy** button. Keep the mouse away from the editor between running the filter and pasting.

On 8 December 2026, the installed app ran `upper | rg -o '[A-Z]+' | words` on “blue moon rising” in Typora. Pasting produced `3`. This exercised a function and an alias from `~/.piperc` together with Homebrew’s `rg`.

On 8 December 2026, an offscreen AppKit check sent ⌘Return to Pipe’s panel. The panel expanded to show ten of thirteen lines. Adding `| tail -n 2` and previewing again showed the final two lines from the same input. A failing preview displayed its diagnostic, and the clipboard stayed intact throughout. ⌘, opened the existing configuration in TextEdit. The Mac was locked during this check, so the new shortcuts still need a hands-on pass from Typora or Mail.

On 8 December 2026, in the earlier Services-only build, selecting `printf 'pipe-%s' 146946AB` and pressing **⌃⌥⌘R** opened the macOS confirmation for **Pipe: Execute Selected Command**. After **Run Service**, the command remained selected and ⌘V pasted exactly `pipe-146946AB`. The insertion shortcut **⌃⌥⌘I** also inserted the result of `date -I` at the caret, and one Undo removed it.

On 8 December 2026, with the earlier Typora-specific shortcut enabled, selecting `printf 'pipe-%s' 3890D531` in Typora and pressing **⌃⌥⌘R** ran the command without a confirmation dialog. **⌘V** pasted exactly `pipe-3890D531`. The test restored the previous clipboard and Pipe command history.

During the cross-app shortcut checks on 8 December 2026, TextEdit supplied a selected command and the clipboard contained its expected output. With just a caret, pressing the shortcut preserved the clipboard. After granting the newly built Pipe Accessibility access, the installed app also copied exactly `pipe-7E4D8CC6` from the command `printf 'pipe-%s' 7E4D8CC6` selected in a read-only Mail message.

On 8 December 2026, temporary changes to both Services shortcuts took effect in the same open TextEdit document. From Finder’s file list, ⌃⌥⌘Space opened Quick Command, Return displayed the output of `date`, and the clipboard change count stayed the same.
