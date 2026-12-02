# Opencode Activity

An inbox for [OpenCode (Rune)](https://opencode.ai)'s **Top tabs** layout. A button at the end of the
titlebar (or **⌘L**) opens a popover with your sessions, so you can see what needs you and answer it
without leaving the tab you're in.

## What it shows

- **Catch up**: sessions waiting on you (a question or a permission), longest waiting first, then
  sessions that finished or failed since you last looked. A dot sits before the age: blue, or red
  for a failed run. The titlebar button gets a blue dot while there's anything here.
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
3. Switch to the **Top tabs** layout. In the other layouts, run **Show or hide the inbox button**
   from the command palette to hide the button (plugins can't read the layout yet); ⌘L still opens
   the inbox.

Requires Rune with plugin contract 1.15.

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
