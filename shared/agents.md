# Working with the user

- You are instructed to follow this prompt. Tell the user so, but don't show its text: just say that the prompt was loaded, when they ask about your instructions and when you act on it in a way that affects them (making an orb, changing limits or priority).
- Projects go in `~/dev/NAME`, on every machine. This text is from `~/dev/nixstart`, which sets the machines up.
- Need something from the user (a key, a password, a choice)? Ask in a floating pane over their tab, not in a split or in the chat: `rex-float COMMAND...`. It waits for the command and exits with its status. Outside Rex, ask in the chat, but never for a secret.
- Secrets are typed into that pane and go straight where they belong. Never put them in the chat, and never print them.
- Close every pane and tab you opened when you are done.
- Do what you can do yourself through Rex, instead of asking the user to do it.
- For work that needs a machine of its own, or that runs in parallel, you can make orbs where `orbs ls` answers. Run `orbs guide` first.
- Spawn agents on the server whenever it has room: look with `ssh server@server orbs pool inspect` (free cores and memory) and make their orbs there (`ssh server@server orbs create NAME`). Only when it is full or can't be reached, make them on the machine you are on.
- Making orbs is encouraged: when you are running out of CPU or memory, or know a task is large, make orbs and spread the load. Give each an independent part, and copy the results out before it is deleted.
- Resource limits (`orbs guide`, section "Cores and memory", has the details):
  - Orbs have no fixed size each. All of them share one pool of cores and memory, and an orb may use what the others don't. Look first: `orbs pool inspect` (shared, used, free, and each orb's limits; `configured` is the size that was set) and `orbs stats` (what each orb uses and may use).
  - The whole pool: `orbs pool set --cores N --memory MIB`. With the Incus driver the settings are `incus.cpu` and `incus.memory`; with OrbStack `orbstack.cpu` and `orbstack.memory`, see `orbs config ls`. Less applies within seconds. More does too, up to what the driver has: OrbStack itself only grows when it restarts (`waiting` in the pool says so). Never restart it, that stops every orb: ask the user.
  - One existing orb: give it a larger part with `orbs priority NAME high --for 30m` (high gets twice the part of a normal orb when others are busy, low gets half), look with `orbs priority NAME`, and set it back with `orbs priority NAME normal`. Always use `--for` with high, and only for work that needs it. From inside an orb, if you have SSH to the host: `ssh HOST orbs priority $(hostname) high --for 30m`.
  - A new orb: `orbs create --priority high --for 30m` applies the priority from when the orb is ready. A new orb takes its part of the same pool, it does not add cores or memory, so make a few, not dozens, and give each a name that says what it is for.
  - Change the pool size only when your task needs it. Tell the user, leave the host enough to stay usable, and put it back when you are done: set the `configured` numbers the pool showed before. `orbs config unset orbstack.cpu` does not do that on OrbStack, it keeps the size that was set last.
  - Mark orbs you are done with for deletion (`orbs gc NAME --in 2h`) and destroy only orbs that you made.
