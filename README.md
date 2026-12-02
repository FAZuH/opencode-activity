# Opencode Activity

An inbox for [OpenCode (Rune)](https://opencode.ai). A button opens a popover with your sessions,
so you can see what needs you and answer it without leaving the tab you're in. It sits at the end
of the titlebar in the **Top tabs** layout and at the foot of the sidebar in side tabs and Inbox;
**⌘L** opens the inbox anywhere.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshot-dark.png">
  <img alt="The inbox open from the titlebar in the Top tabs layout, with Catch up, Working and Recent sessions, and a reply card answering a question beside it" src="docs/screenshot-light.png">
</picture>

## Where the button sits

The button is a normal Rune titlebar item, so Rune places it for the active layout:

- **Top tabs**: a pill at the trailing end of the titlebar.
- **Side tabs and Inbox**: a pill at the foot of the sidebar.
- **Narrow windows**: Rune keeps titlebar items in the titlebar, whatever the layout.

In every layout, **⌘L** opens and closes the inbox, and the popover opens beside the pill — in the
titlebar or at the sidebar foot. Run **Show or hide the inbox button** from the command palette to
hide the pill; the shortcut keeps working.

## What it shows

- **Catch up**: sessions waiting on you (a question or a permission), longest waiting first, then
  sessions that finished or failed since you last looked. A dot sits before the age: blue, or red
  for a failed run. The inbox icon gets a dot while anything needs catching up, and the button's
  label shows how many sessions are waiting and working.
- **Working**: running sessions, with a spinner and how long the run has gone.
- **Recent**: everything else, newest first.
- **Filter** at the bottom narrows the list as you type.

Archived and deleted sessions never show.

## Answering from the inbox

Hover a waiting session (or press **←** on it) and a reply card opens beside the list:

- **Questions** look like the composer's question dock: pick an answer, type your own, step
  through several questions, and send.
- **Permissions** show the request and its arguments, with **Deny**, **Always allow** and
  **Allow once**.

## Keyboard

| Where | Keys |
| --- | --- |
| Anywhere | **⌘L** opens and closes the inbox |
| Filter | Type to filter; **↓** / **↑** go to the first / last row |
| List | **↑ ↓ Home End** move, **Return** opens the session, **←** opens a waiting session's reply card |
| Reply card | **↑ ↓** move between answers, **Space** / **Return** pick, **Tab** reaches the text field and Send, **Escape** or **→** goes back to the row |

Rows, answers and the card are labelled for screen readers.

## Install

1. Clone the repo into Rune's plugin folder:

   ```sh
   git clone https://github.com/joelbqz/opencode-activity \
     "$HOME/Library/Application Support/rune-opencode/plugins/inbox-pill"
   ```

   Or clone it anywhere and symlink that folder to the path above.
2. Restart Rune and click **Enable** when it asks about the plugin. Rune asks again after every
   update, and only loads plugin changes on launch.
3. Use any layout; see [Where the button sits](#where-the-button-sits).

Requires Rune with plugin contract 1.15.

## Install with an agent

Paste this to your coding agent:

> Install the Opencode Activity plugin for OpenCode (Rune) from
> https://github.com/joelbqz/opencode-activity, following the "Install with an agent" steps in its
> README.

### Steps for agents

1. **Find Rune's data folder.** It's the folder that holds `opencode.sqlite`:

   | Platform | Folder |
   | --- | --- |
   | macOS | `~/Library/Application Support/rune-opencode` |
   | Windows | `%APPDATA%\rune-opencode` |
   | Linux | `$XDG_DATA_HOME/rune-opencode`, usually `~/.local/share/rune-opencode` |

   Stable and beta builds use `rune-opencode.stable` and `rune-opencode.beta` instead. If more
   than one exists, ask the user which Rune they run.
2. **Clone the repo into `plugins/inbox-pill` inside that folder.** The folder name must be the
   plugin's id, `inbox-pill`:

   ```sh
   DATA="$HOME/Library/Application Support/rune-opencode"   # the folder from step 1
   mkdir -p "$DATA/plugins"
   git clone https://github.com/joelbqz/opencode-activity "$DATA/plugins/inbox-pill"
   ```

   If `plugins/inbox-pill` already exists, check it's this repo (`git -C … remote -v`) and run
   `git -C "$DATA/plugins/inbox-pill" pull` instead.
3. **Check it.** `$DATA/plugins/inbox-pill/plugin.toml` should exist with `id = "inbox-pill"`.
4. **Hand over to the user.** An agent can't finish the install. Tell the user to:
   - quit Rune (⌘Q) and reopen it, since Rune only loads plugins at launch;
   - click **Enable** when Rune asks about Opencode Activity;
   - use any layout (see [Where the button sits](#where-the-button-sits)).

Don't edit files inside the installed folder: Rune asks the user to enable the plugin again after
any change to its files.

**Updating:** `git -C "$DATA/plugins/inbox-pill" pull`, then the user restarts Rune and clicks
**Enable** again.

**Uninstalling:** delete `$DATA/plugins/inbox-pill` and restart Rune.

## Files

| File | What it does |
| --- | --- |
| `init.luau` | Services, server reads (read marks, pending questions and permissions, live sessions), replies, the titlebar button, ⌘L, keyboard |
| `model.luau` | Sorts sessions into Catch up, Working and Recent |
| `view.luau` | The popover, the rows and the reply card |
| `hover.luau` | When the reply card shows and hides |
| `reply.luau` | Builds a question's answer as Rune's dock does |
| `locales/en.json` | Strings |
| `icons/` | The inbox, filter and spinner icons |
