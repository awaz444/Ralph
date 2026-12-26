<img src="Assets/ralph.svg" width="86" alt="Ralph wearing toast">

# Ralph

Ralph is my Mac app for deciding what to work on next. It puts Linear tickets, GitHub reviews and my own tasks on one screen.

A deadline can move a task up. A blocker sends it to the bottom. I can change how much each project counts, or pin something and get on with it. The ranking runs locally.

## The tickets I forgot to close

When a PR merges and the ticket is still open, Ralph puts it at the top of Today. The same list catches tickets that haven’t changed in a week. Open **Stale tickets** to change the cutoff, check the PR, or put off the reminder for seven days.

I use **Check with ChatGPT** when I can’t remember what shipped. Ralph looks up linked PRs and checks the current code on GitHub. For tickets without links, add the project’s repositories under **GitHub repositories**. A review gives you a short answer and links to the lines it used. **Likely done** floats to the top.

The check uses your Codex sign-in. It sends ticket text, PR titles, file paths and selected code to ChatGPT. Your GitHub token needs read access to code and pull requests. Ralph checks up to 200 recently updated PRs per repository plus linked PRs. It can miss older work or changes outside GitHub.

**Mark Done** asks for confirmation and checks the live Linear ticket again. It stops if the ticket changed or someone else took it. Moving a Linear ticket requires a key with write access.

## Chat

Ask “Which stale tickets have a merged PR?” Then try “Move APP-27 to In Review.” Ralph shows the project, ticket, current status and destination. Click **Move to In Review** to apply it or **Skip** to leave it alone. Ralph checks the live ticket and the team’s workflow before writing. You can review up to five moves at once and mark local tasks Done.

Chat uses your Codex sign-in. Each send includes the last 12 messages and summaries of the open tasks in your ranked queue, including stale flags and linked PR numbers. Ralph keeps this conversation in memory until you clear it, lock the desk or quit. Turning off the ChatGPT snapshot disables chat.

## Words

Open **Words** and try describing someone after a sleepless week. Would you say *gaunt* or *haggard*? Each word comes with two examples and a short conversation to finish from memory. Press **⌘R** for another word. **Basic** includes *gaunt* and *indisposed*. **Advanced** starts with *equivocate*. [Both sets](docs/WORDS.md) have 80 words and work offline.

## Try it

Tested on Apple silicon. Requires macOS 14 or later and Swift 6.

```sh
git clone https://github.com/awaz444/Ralph.git
cd Ralph
bash scripts/swift.sh build
.build/debug/Ralph --demo
```

The demo uses sample data and disables live connections. To run the tests, use `bash scripts/swift.sh test`.

## Use it with your own work

Run `bash scripts/package.sh` with CMake and Python 3 installed, then open `dist/Ralph.app`. The first build downloads and compiles whisper.cpp and bundles the speech models. The app is signed locally. macOS may ask for permissions again after a rebuild.

- **⌘T** adds a local task. In Settings you can connect Linear and GitHub separately.
- **⌘J** asks ChatGPT for a pick, a few reasons and an order for work in progress. Sign in to Codex with ChatGPT to use it. The answer changes the order on screen and leaves your tickets alone.
- **⌥Space** opens the quick bar. Hold it to dictate. Meeting transcription also runs on the Mac.

Linear gets a boost at night and local tasks get it during the day. Pick **All** on Today to turn off that boost. You can set different weights for individual Linear projects in Settings.

Ralph uses Plus Jakarta Sans. For the original pixel headings, install [Pixeled by OmegaPC777](https://fontstruct.com/fontstructions/show/1298421/pixeled-5) locally. Its [license](https://fontstruct.com/fontstructions/license/1298421/pixeled-5) doesn’t allow us to include the font file here.

## Where the data goes

Ralph keeps its files in `~/Library/Application Support/Ralph/`. The PIN locks the window. It doesn’t encrypt those files. Service tokens are stored in a separate plaintext file readable by your macOS account.

When you press ⌘J, Codex receives a snapshot with task titles, IDs, links, priorities, shift details and pull requests. It excludes private notes, ticket descriptions, recordings and transcripts. You can inspect the queue under `agent/` or disable snapshots in Settings.

If you turn on folder sync, Ralph shares the queue, recommendations, prompts and meeting text through that folder. Recordings stay on the Mac. If you enable Codex skills in Prompts, Ralph writes shortcut templates to `~/.codex/skills/`.
