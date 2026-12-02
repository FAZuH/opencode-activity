# Opencode Activity

An inbox for [OpenCode (Rune)](https://opencode.ai)'s **Top tabs** layout. A button at the end of the
titlebar (or **⌘L**) opens a popover with your sessions, so you can see what needs you and answer it
without leaving the tab you're in.

## Top tabs only

This plugin is meant for Rune's **Top tabs** layout, and only that one:

- **The other layouts already have it.** Side tabs and Inbox keep your sessions in a sidebar, and
  the Inbox layout sorts them by what needs you. Top tabs has no sidebar, so this plugin brings
  that list into the titlebar. In the other layouts it would only repeat the sidebar.
- **It's built around the Top tabs titlebar.** The button sits at the end of the tab strip and
  keeps its room there, and the popover opens below it. Other layouts lay out the titlebar
  differently, so the button may not line up there.
- **It can't hide itself.** Rune doesn't tell plugins which layout is active, so the button can't
  disappear on its own. If you switch to another layout, run **Show or hide the inbox button**
  from the command palette.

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
3. Use the **Top tabs** layout (see [Top tabs only](#top-tabs-only)).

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
