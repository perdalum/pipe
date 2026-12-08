# Lean, Mean, CLI Sidecar

A small native Mac editor for writing prose, editing code and running selected text through UNIX filters. Development takes place locally on Per’s Mac.

| Where | What belongs here |
| --- | --- |
| [Board draft](board/idea-pitch.md) | Proposals for Per to review before circulation. |
| [Project support](project-support/original-pitch.md) | Per’s original brief and supporting material. |
| [Software](software/) | Editor source in `Sources/`. Unit and integration tests in `Tests/`. |
| [UX/UI review](review/ux-ui/README.md) | Hands-on editing scenarios and observations from the running app. |
| [Working agreement](AGENTS.md) | Project roles, decision records and development conventions. |

The pitch awaits Per’s approval for circulation. The first board decision will open the root `DECISIONS.md`. Build and test commands will be added with the first runnable editor.

## Pipe

Pipe is a native macOS Services app for running selected text through a shell command. In Typora or Mail, select a passage and choose **Services → Pipe…**. Enter `grep dalum | wc -l`, press Return, and paste the count with ⌘V. On Per’s Mac the Service uses **⌃⌥⌘L**.

In the command field, ↑ recalls older commands and ↓ moves forward. Moving past the newest command restores the draft you were typing. You can edit a recalled command and press Return to run it on the current selection. Pipe keeps the 100 most recent distinct commands you submitted, including commands that failed, in its local preferences. Browsing and cancelling leave the saved history intact.

To search, press **⌘F** in Pipe and type a fragment such as `wc`. Pipe matches it anywhere in a saved command, ignoring case. The newest match appears first. Use ↓ and ↑ to browse matches, then Return to bring one into the command field. Edit it if needed and press Return again to run it. Escape backs out of search and restores the command you were typing.

Pipe runs commands in noninteractive `/bin/zsh -f` and reads your optional `~/.piperc` first. The selected text goes to standard input. On exit status zero, Pipe copies the command’s UTF-8 standard output, including any trailing newline. A nonzero exit shows the status and diagnostic in the prompt so you can edit and retry. Escape closes the prompt and cancels an active command. The source document is only edited if you paste into it. Undo for that paste belongs to the source app.

Choose **Preview** or press **⌘Return** to run the command on the selection and inspect the first ten lines below the field. The prompt stays open so you can edit the command and preview it again. Pipe limits the displayed sample to 16 KiB for very long lines. A preview executes the whole command, including any side effects. **Run and Copy** (Return) runs the current command again and copies its full output.

### Configure Pipe’s shell

Run `./software/install-piperc.zsh` once from a terminal with the PATH you want. It creates `~/.piperc` and preserves an existing copy. The file puts the captured directories ahead of the PATH inherited by Pipe and removes duplicates. Edit that list when your tool directories change. Pipe skips your personal `.zprofile`, `.zshrc`, and `.zshenv`.

Choose **Edit .piperc…** (⌘,) in the prompt to open the configuration in your Mac’s default plain-text editor. Pipe creates an empty file if needed. Your draft stays in the prompt. Save your changes and preview or run the command again to use them.

Define ordinary zsh aliases and functions in `~/.piperc`. The starter file includes `words` to count words and `upper` to convert text to uppercase. Both work in pipelines, such as `upper | sort`. Pipe rereads the file for every submitted command.

### Build and install

Use a Mac with Xcode 16 or later. Pipe targets macOS 14 or later and uses SwiftUI, AppKit and Foundation. Open `software/Pipe.xcodeproj` to edit the app. From the repository root, build and install a local copy with:

```sh
xcodebuild -project software/Pipe.xcodeproj -scheme Pipe -configuration Release \
  -derivedDataPath "$TMPDIR/PipeBuild" build
mkdir -p "$HOME/Applications"
ditto "$TMPDIR/PipeBuild/Build/Products/Release/Pipe.app" "$HOME/Applications/Pipe.app"
open "$HOME/Applications/Pipe.app"
```

Open **System Settings → Keyboard → Keyboard Shortcuts → Services** and assign **⌃⌥⌘L** to **Pipe…** under Text. If upgrading from the Automator prototype, clear the shortcut for **Count Lines Containing dalum** first. Invoke Pipe from a selection in an app that offers text Services.

### Test

```sh
swiftc -swift-version 6 software/Sources/ShellRunner.swift software/Tests/ShellRunnerTests.swift \
  -o "$TMPDIR/pipe-runner-tests"
"$TMPDIR/pipe-runner-tests"

swiftc -swift-version 6 software/Sources/CommandHistory.swift software/Tests/CommandHistoryTests.swift \
  -o "$TMPDIR/pipe-history-tests"
"$TMPDIR/pipe-history-tests"
```

On 7 December 2026 the runner tests passed on macOS 27.2.1. In a separate hands-on check, ⌃⌥⌘L opened Pipe with the command field focused in both Typora and Mail. The Typora count produced `2`. In Mail, a command that wrote partial output and exited with status 7 showed its diagnostic. Editing the command to `wc -w` and pressing Return produced `1` from the same selection. The clipboard checks included the spaces and newline printed by `wc`.

For a focus regression check, select a word in Typora, run `tr '[:lower:]' '[:upper:]'` with Return, and press ⌘V as soon as the prompt closes. The uppercase word should replace the selection, and ⌘Z should restore it. Repeat in a Mail draft using the **Run and Copy** button. Keep the mouse away from the editor between running the filter and pasting.

On 8 December 2026, the installed app ran `upper | rg -o '[A-Z]+' | words` on “blue moon rising” in Typora. Pasting produced `3`. This exercised a function and an alias from `~/.piperc` together with Homebrew’s `rg`.

On 8 December 2026, an offscreen AppKit check sent ⌘Return to Pipe’s panel. The panel expanded to show ten of thirteen lines. Adding `| tail -n 2` and previewing again showed the final two lines from the same input. A failing preview displayed its diagnostic, and the clipboard stayed intact throughout. ⌘, opened the existing configuration in TextEdit. The Mac was locked during this check, so the new shortcuts still need a hands-on pass from Typora or Mail.
