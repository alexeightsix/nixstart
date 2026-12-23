# Archiving every coding-agent session, from every device, for 10+ years

Research only (2026-12-23). Nothing here is built or installed yet.

## TL;DR

- **Most urgent:** Claude Code **deletes transcripts older than 30 days** by default (`cleanupPeriodDays`), at startup. Nothing in `~/.claude/settings.json` overrides that today, so the archive starts losing data in about four weeks. Fix that first: set `cleanupPeriodDays: 3650` through home-manager. Don't use `0`: on some versions it stops transcripts being written at all.
- **Recommendation:** treat the raw agent files as the archive. Copy them unchanged into one content-addressed, encrypted store: **restic → `/mnt/backup`**, plus an optional offsite copy to B2. Build search as a **rebuildable index** on top, not as the record. JSONL plus zstd plus restic will still be readable in 10 years. Any particular viewer app probably won't.
- **For search and cross-device resume**, try **Atuin Threads**. We already run Atuin, Threads has an MIT-licensed self-hostable server, sync is end-to-end encrypted, and it captures Claude Code and Codex. It's a convenience layer, not the archive. **cass** is the strongest local multi-agent search index.
- **DeltaDB isn't the answer.** It's in Zed's Delta public beta, closed and hosted, with no published licence or export API. It only records edits made inside Delta.

## What's on disk today (vm)

| | |
|---|---|
| `~/.claude/projects/` | 321 MB, 128 JSONL files (75 of them subagent transcripts under `<session>/subagents/`), 9 cwd slugs. **All of it was written between Dec 21 and Dec 23**, so heavy multi-agent use runs to about 100 MB/day. |
| Record types | One JSON object per line: `user`, `assistant`, `attachment`, `api-request(-blob)`, `data-flow-records`, `file-history-snapshot`, mode and permission markers. Each file holds one session, keyed by `sessionId`. |
| Compression | A 20.7 MB transcript shrinks to 10.9 MB with gzip -9 and **4.7 MB with zstd -19** (4.4×). |
| Other state | `~/.claude/history.jsonl` (prompt history), `file-history/`, `sessions/`, `paste-cache/`. Archive the first two as well. |
| Secrets | 7 lines in one transcript matched `sk-ant-` / `ghp_` / `AKIA` / `tskey-` patterns. **Assume transcripts contain secrets.** |
| Codex | `~/.codex` holds only lock and log files, and isn't logged in. When it is in use, it writes `~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl` plus a `state.db` index. |
| Gemini | `~/.gemini/tmp/<project_hash>/chats/` (sessions) and `checkpoints/`. Its shadow git is in `~/.gemini/history/`. One source says Google is retiring Gemini CLI for personal accounts in favour of Antigravity; I haven't verified that. |

Volume: assume 20–40 GB/yr raw, or 5–10 GB/yr after zstd and dedup. Ten years is well under 100 GB, which is under 1% of the 932 GB disk.

**Existing tooling:** `backup-dev` rsyncs the **laptop's `~/dev` only** to the VM every hour, into `/mnt/backup/hosts/laptop/dev`. It does not copy `~/.claude`, so the laptop's transcripts aren't backed up. snapper takes btrfs snapshots of the VM's `/home`, but its own comment says snapshots aren't backups, and its yearly limit is 2. Atuin 18.26 runs locally with no sync server. The only SeaweedFS is in `blockwire-framework`'s dev compose. That's app infrastructure, not something to keep a decade-long archive on.

## DeltaDB verdict

- **Status:** Delta, Zed's agent-collaboration app built on DeltaDB, entered **public beta on 2026-09-16**. It's free during the beta and paid plans are coming. Zed describes DeltaDB as "Git-compatible", recording "edits between commits alongside messages from humans and agents". *Agent Blame* links lines of code to the conversations that produced them.
- **Licence and self-hosting:** neither Zed's blog nor its pricing page names a licence or mentions self-hosting. Third-party write-ups disagree: some say DeltaDB will be open-sourced later, others say it has no public release. The Zed editor is open source; Delta isn't, as far as anything published shows.
- **Fit:** it's poor. DeltaDB captures conversations that run **through Delta**. It doesn't ingest existing Claude Code, Codex or Gemini JSONL from other machines, and nothing documented exports it. Reviewers note that conversations are stored on Zed's servers.
- **Worth watching for:** the *idea* of linking edits to conversations. We get a cheap version by recording `cwd`, git branch and HEAD alongside each archived session. `agent-roles` is already looking at DeltaDB, so I've left the detail to that session.

## Existing projects

| Project | Licence / activity | Agents | Cross-device | Storage / search | Take |
|---|---|---|---|---|---|
| **Atuin Threads** (Atuin ≥18.29) | MIT client and server; active, a mature project | 12: Claude Code, Codex, opencode, Copilot CLI, Antigravity, Amp, Pi and others. **Not Gemini CLI.** | **Yes.** E2E-encrypted sync, self-hostable server, `atuin resume` across machines and agents | Encrypted SQLite record store plus a search sidecar; an MCP server (`atuin_threads_search`/`read`); redacts secrets; clips tool payloads at ~64 KiB | Best fit for search and resume. Because it clips payloads, it is **not a lossless archive**. Threads is new, and its encryption details are vendor claims. |
| **cass** (coding_agent_session_search) | "MIT + OpenAI/Anthropic Rider" (rider wording not checked); marked alpha; very active | 37 connectors, including Claude, Codex, Gemini, Cursor, Aider and ChatGPT | `cass sources sync` pulls over SSH/rsync, additive only | SQLite plus its own lexical index plus an optional local MiniLM vector index; hybrid search; TUI and JSON output for agents | Best search over files we've already archived. Point it at the archive. |
| sessionwiki | OSS Rust binary; several forks | 11–17 tools | No | Local index, no embeddings; traces files back to sessions | Good alternative to cass |
| search-sessions, hot-session-search, history-search (MCP) | Small OSS projects | Claude, Codex, Gemini | No | SQLite FTS5 | Proves FTS5 is enough |
| agent-archive (OPBR) | OSS, local-first (licence not checked) | Claude, Codex, Cursor, Antigravity | No | Local | Small project |
| claude-code-log, weavr, claude-code-transcripts | MIT-ish, active | Claude only | No | JSONL → HTML/Markdown | Use to render a readable copy of an archived session |
| claude-code-history-viewer | MIT, ~1.6k★ | Claude (and others) | No; has a headless server mode | Desktop viewer | Nice browser for the archive |
| SpecStory | CLI public on GitHub (licence not stated) | Claude Code, Cursor and others | Opt-in cloud | Markdown in `.specstory/history/` per repo | Overlaps with agent-roles' per-repo `.agents/` |

No mature tool does lossless capture, multi-device collection and a 10-year archive together. They all index local files, so a dumb collector plus a smart index is the right split.

## Storage options

| Option | Durability / format | Dedup / encryption | Search | Cost | Verdict |
|---|---|---|---|---|---|
| **restic → `/mnt/backup`** (+ `restic copy` to B2) | Well-documented open repo format, `restic check`, readable for decades | Content-defined dedup, zstd, AES-256 | None; it holds the record | ~$0 local; B2 ~$6/TB/mo, so pennies at this size | **Archive of record** |
| borg | Similar | Similar | None | Same | Fine, but needs SSH and borg on each client; restic also has a native Windows build |
| Syncthing | Live mirror; a deletion propagates unless versioning is on | No dedup; encrypted in transit only | None | Free | Good as a **collector** into a staging folder, not as the archive |
| git-annex | Durable, but adds a learning curve | Dedup per file | None | Free | Too much ceremony for append-only JSONL |
| SQLite + FTS5 / DuckDB | SQLite is a Library of Congress recommended format | No | Full-text, filters | Free | **Derived index**, rebuildable |
| Postgres + pgvector | A server to keep alive for 10 years | No | Semantic | A running service | Overkill. Use local embeddings (cass) if you want semantic search. |
| SeaweedFS / S3 | SeaweedFS here is a dev stack | Up to you | None | n/a | Only B2/S3, as restic's offsite target |

## Architecture

```
 laptop / vm / studio(Windows)                     vm
 ┌──────────────────────────┐   Syncthing      ┌───────────────────────────────┐
 │ ~/.claude/projects/**    │ (receive-only,   │ /srv/agent-sessions/<host>/   │
 │ ~/.claude/history.jsonl  │  versioned)  ──▶ │   claude/ codex/ gemini/      │
 │ ~/.codex/sessions/**     │   or rsync       │ + manifest.jsonl (host, cwd,  │
 │ ~/.gemini/tmp/*/chats    │   (SessionEnd    │   git HEAD, agent, sha256)    │
 │ cleanupPeriodDays=3650   │    hook + timer) │        │ nightly              │
 └──────────────────────────┘                  │        ▼                      │
 claude.ai export (manual, monthly) ────────▶  │ restic → /mnt/backup/restic   │
 phone: none (claude.ai cloud)                 │        └─ restic copy → B2    │
                                               │ cass / Atuin Threads index    │
                                               │  (rebuildable from staging)   │
                                               └───────────────────────────────┘
```

**Capture.**
- **Linux:** add a home-manager module with a systemd user timer that runs every 15 minutes, plus a Claude Code `SessionEnd` hook that rsyncs `~/.claude/projects` to `vm:/srv/agent-sessions/$host/`. It uses the same pattern as `backup-dev`. Append-only: `rsync` without `--delete`, so Claude's own cleanup can't remove anything from the archive.
- **Windows (studio):** Syncthing, or a Scheduled Task that runs `rsync`/`robocopy` to the VM over Tailscale. Claude Code there writes to `%USERPROFILE%\.claude\projects`.
- **Phone:** there are no local agent transcripts. Claude app chats live in the cloud, so the only route is the claude.ai export: Settings › Privacy › Export data, which emails a link that expires in about 24 hours and can't be started from mobile. Make it a monthly reminder, then unzip into `staging/claude-ai/<date>/`.
- **Redaction:** keep the raw files only in restic, which is encrypted at rest. Run any index that's exposed to other tools (MCP, a web viewer) over a **redacted copy**, using gitleaks or trufflehog rules on the way in. cass and Atuin both redact by default.

**Search and replay.**
- Search across project, date and agent with cass, using SQLite FTS5 plus optional local embeddings. Atuin Threads covers live cross-machine search.
- **Resume:** restore with `restic restore --include '<slug>/<uuid>.jsonl'` into `~/.claude/projects/<cwd-slug>/`, then `claude --resume <uuid>` from that cwd. The slug is the cwd with `/` replaced by `-`; include the `<uuid>/subagents/` directory too. Caveat: Claude Code's JSONL schema isn't a stable API, so a transcript from 2026 may not resume in a 2036 build. Keep a rendered HTML/Markdown copy made with claude-code-log for reading it.

## Phased plan

1. **Today, 10 minutes:** add `cleanupPeriodDays = 3650` to Claude settings on every host through home-manager, and on studio by hand. Check codex and gemini retention settings the same way.
2. **Week 1:** the collector module (timer plus `SessionEnd` hook, append-only rsync to `vm:/srv/agent-sessions`) on vm and laptop. A restic repo on `/mnt/backup/restic`, with a nightly backup and a weekly `restic check`. Back up the restic password to the password manager.
3. **Week 2:** studio over Syncthing or a Scheduled Task. A first claude.ai export.
4. **Week 3:** cass indexing the staging tree. Upgrade to Atuin 18.29+ and try Threads with a self-hosted sync server on the VM.
5. **Later:** `restic copy` to B2 for an offsite copy. Optional semantic search. A yearly restore drill that resumes an old session.

## Open questions for the user

1. **Offsite:** is a B2 or S3 copy acceptable for encrypted transcripts, or should everything stay local? A single disk isn't a 10-year archive.
2. **Atuin Threads:** OK to self-host an Atuin sync server on the VM, and to upgrade Atuin to 18.29+?
3. **Scope:** archive everything, including scratchpad and `/tmp` cwd sessions, subagent transcripts, `file-history/` and `paste-cache/`? Or only real project sessions?
4. **Secrets:** keep raw transcripts as they are, encrypted in restic, with redacted copies only in the index? Or redact before anything is stored?
5. **claude.ai chats:** are monthly manual exports good enough? There's no official sync API.
6. **Windows:** Syncthing (always-on, adds a service) or a Scheduled Task with rsync (simpler)?
7. **Coordination with agent-roles:** should per-repo `.agents/` context link back to the archived session IDs?

## Sources

- Claude Code retention: [data usage docs](https://code.claude.com/docs/en/data-usage), [issue #62476](https://claudeissues.com/issue/62476-bug-claude-code-silently-deletes-conversation-transcripts-after-30-days-by-defau), [classmethod write-up](https://dev.classmethod.jp/en/articles/claude-code-conversation-history-retention/)
- Delta and DeltaDB: [Zed blog, Delta public beta](https://zed.dev/blog/delta-public-beta), [Zed pricing](https://zed.dev/pricing), [The New Stack](https://thenewstack.io/zed-delta-github-alternative/), [glonce](https://glonce.com/zed-opens-early-access-to-deltadb-a-version/)
- Atuin: [Atuin for agents](https://atuin.sh/atuin-for-agents/), [agent hooks](https://docs.atuin.sh/cli/guide/agent-hooks/)
- cass: [README](https://github.com/Dicklesworthstone/coding_agent_session_search)
- Other tools: [sessionwiki](https://github.com/jbellis/sessionwiki), [agent-archive](https://github.com/OPBR/agent-archive), [search-sessions](https://github.com/STRML/search-sessions), [history-search](https://github.com/tenplus1000/history-search), [claude-code-log](https://pypi.org/project/claude-code-log/), [claude-code-history-viewer](https://github.com/jhlee0409/claude-code-history-viewer), [Simon Willison on claude-code-transcripts](https://simonwillison.net/2025/dec/25/claude-code-transcripts/), [SpecStory](https://docs.specstory.com/cloud/sync-and-store)
- Agent storage: [Codex rollout files](https://codex.danielvaughan.com/2026/04/29/codex-cli-rollout-files-session-recording-replay-audit-trails/), [Gemini CLI session management](https://geminicli.com/docs/cli/session-management/)
- claude.ai export: [Export your Claude data](https://support.claude.com/en/articles/9450526-export-your-claude-data)
