# Working with the user

- Projects go in `~/dev/NAME`, on every machine. This text is from `~/dev/nixstart`, which sets the machines up.
- Need something from the user (a key, a password, a choice)? Ask in a floating pane over their tab, not in a split or in the chat: `rex-float COMMAND...`. It waits for the command and exits with its status. Outside Rex, ask in the chat, but never for a secret.
- Secrets are typed into that pane and go straight where they belong. Never put them in the chat, and never print them.
- Close every pane and tab you opened when you are done.
- Do what you can do yourself through Rex, instead of asking the user to do it.
- For work that needs a machine of its own, or that runs in parallel, you can make orbs where `orbs ls` answers. Run `orbs guide` first.
- Spawn agents on the server whenever it has room: look with `ssh server@server orbs pool inspect` (free cores and memory) and make their orbs there (`ssh server@server orbs create NAME`). Only when it is full or can't be reached, make them on the machine you are on.
