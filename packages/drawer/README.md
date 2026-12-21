# The drawer

Claude Code in a panel at the right edge of the screen, one key away.

![The drawer: a conversation with a code change, and live lists of pull requests, the plan, CI and servers](docs/img/drawer.webp)

- **Claude or OpenAI's models**, and you can switch in the middle of a chat: the next one is told what was said.
- **Many chats at once**, in tabs and tmux-style splits, each with its own Claude, folder and model.
- **Chats that lead other chats.** When Claude starts chats to share out the work, they are listed under it, with their state beside it, and <kbd>Ctrl</kbd> <kbd>B</kbd> <kbd>]</kbd> steps through them.
- **A real Neovim prompt**, or a plain text box if you prefer. Paste images, mention files with `@`, run shell commands with `!`.
- **Live lists beside the chat.** Claude keeps its plan there, and whatever else you ask for: pull requests, CI, failing tests, servers.
- **Code review in the chat.** See every change Claude made, and click a line to ask about it.
- **Answer questions in place.** When a reply asks you things, a card gives each one its own row, with buttons, the recommended answer and a field, sent back as one message.
- **Voice.** Talk to Claude and have replies read to you. It runs on your computer and is free.
- **Scriptable.** Everything you can click, `drawer ctl` can do.

## Start

| Press | To |
|---|---|
| <kbd>Super</kbd> <kbd>A</kbd> | show or hide the drawer |
| <kbd>Ctrl</kbd> <kbd>Enter</kbd> | send |
| <kbd>Ctrl</kbd> <kbd>N</kbd> | start a new chat |
| <kbd>F1</kbd> | open the documentation |

## Documentation

Press <kbd>F1</kbd>, or click **?** at the top of the drawer: every feature, every shortcut, and every command. The page is [docs/index.html](docs/index.html).

In a terminal, `drawer api` lists the commands.

Working on the drawer itself? Read [SPEC.md](SPEC.md).
