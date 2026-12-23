# Archiving every coding-agent session, from every device, in the cloud

Research and plan (2026-12-23). Nothing here is built or installed yet. The decisions are recorded below: B2, end-to-end encryption, Claude Code only, 10-year bucket retention.

## TL;DR

- **Retention first.** Claude Code deletes transcripts older than `cleanupPeriodDays` at startup; the default is 30 days. On the VM it's now 365. The laptop and studio still need the same setting. Don't use `0`: on some versions it stops transcripts being written.
- **Recommendation: an encrypted "flat database" in a Backblaze B2 bucket.** Each device turns each session into one **Parquet file**: one row per transcript line, with a few columns pulled out plus the **original JSON line kept verbatim**, so nothing is lost. The device encrypts the file client-side before upload (DuckDB's Parquet encryption) and uploads it to `b2://agent-sessions/host=…/agent=…/yyyy-mm/<session>.parquet`. Querying is DuckDB, the same SQL from any device. **B2 can't read the transcripts.** It costs **$0 for roughly the first year, then about $0.10–0.25/month.**
- **Why not a hosted SQL database?** Turso, D1, Neon and Supabase all work and give nicer server-side search. But they **can read every transcript**, they store raw text at 4× the size, and they cost about $5–30/month at this volume. D1 also hits its 10 GB per-database cap within a few months.
- **Atuin Threads** (free Atuin Cloud or self-hosted, E2E) can resume sessions across machines, but it clips tool payloads at ~64 KiB. **Decided: out of scope.**
- **Local copy (decided):** each device keeps an rclone mirror of the bucket, still encrypted.
- **DeltaDB:** no. See below.

## Volume and what's on disk

- `~/.claude/projects` on the VM holds 321 MB in 128 JSONL files, 75 of them subagent transcripts under `<session>/subagents/`. All of it was written between Dec 21 and Dec 23, about **100 MB/day raw** under heavy multi-agent use. Each file is one session: one JSON object per line, with types `user`, `assistant`, `attachment`, `api-request(-blob)`, `data-flow-records`, `file-history-snapshot` and mode markers.
- zstd shrinks it 4.4× (20.7 MB → 4.7 MB). So about **3 GB/month raw becomes about 0.75 GB/month**, or **~9 GB/year compressed** and ~36 GB/year raw. Treat that as an upper bound: lighter months will be much less.
- **Codex** writes `~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl`. It isn't logged in on the VM yet. **Gemini CLI** writes `~/.gemini/tmp/<hash>/chats/`. **claude.ai** web and app chats can only be exported by hand: Settings › Privacy › Export data emails a link that expires in about 24 hours, and the export can't be started from a phone.
- **Secrets leak.** 7 lines in one transcript matched `sk-ant-`, `ghp_`, `AKIA` or `tskey-` patterns. That's the main reason end-to-end encryption matters here.
- **Today:** `backup-dev` copies only the laptop's `~/dev`, not its `~/.claude`. snapper snapshots aren't backups. Atuin 18.26 runs locally only. The SeaweedFS in `blockwire-framework`'s dev compose is app infrastructure, not an archive target.

## Cloud options compared

Costs assume ~0.75 GB/month compressed (~9 GB/yr) or ~3 GB/month raw (~36 GB/yr), with list prices as of late 2026. Verify them before committing.

| Option | Free tier | ~Monthly cost, year 1 → year 3 | Durability | Lock-in / export | Can the provider read it? | Search | Device push |
|---|---|---|---|---|---|---|---|
| **Parquet on B2** (recommended) | 10 GB | $0 → ~$0.15 (27 GB × $6.95/TB). Egress free up to 3× stored. | 11 nines; **versions kept by default**; Object Lock available | None. Open format, S3 API, `rclone copy` anywhere. | **No**: Parquet encrypted client-side (AES-GCM, footer key) | DuckDB SQL plus `ILIKE`/regex; FTS through a local DuckDB/SQLite index built from it | Hook or timer → `duckdb` writes encrypted Parquet → `rclone copyto` |
| **Parquet on R2** | 10 GB-month | $0 → ~$0.30 ($0.015/GB; reports of a rise to ~$0.0185) | 11 nines; **no object versioning** (lifecycle and bucket locks only) | Same | **No**, with the same client-side encryption | Same; zero egress fees suit querying from anywhere | Same |
| restic → B2/R2 | as above | about the same as B2 | restic `check`; snapshots | restic repo format (open, documented) | **No** | **None.** You must restore before reading. | `restic backup` on a timer |
| Litestream: local SQLite → B2/R2 | bucket's | pennies | WAL replication; restore anywhere | Plain SQLite | **Yes**: v0.5 dropped age encryption; server-side encryption only | SQLite FTS5 on the device that owns the DB | **Single writer.** One DB per device, or everything funnels through the VM. |
| Turso (libSQL) | 5 GB (raw text fills it in about 6 weeks) | ~$5–25 on paid plans | Managed replicas | SQLite dump; Turso is joining Supabase, so the roadmap may change | **Yes** | FTS5, libSQL vector search | HTTP API from the uploader |
| Cloudflare D1 | 500 MB DB / 5 GB | $5 Workers plan + $0.75/GB over 5 GB ≈ $5 → $25+ | Managed, Time Travel | SQL export; **10 GB per-DB hard cap**, so you'd shard by month | **Yes** | FTS5 | A Worker or the REST API |
| Neon Postgres | 1 GB/project | $0.35/GB → ~$13 in year 1, ~$40 by year 3 (raw, before indexes) | Managed, PITR | `pg_dump` | **Yes** | `tsvector` FTS + pgvector | `psql`/HTTP from the uploader |
| Supabase Postgres | 500 MB | $25 Pro + $0.125/GB over 8 GB ≈ $28 → $37 | Managed, PITR | `pg_dump` | **Yes** | FTS + pgvector | REST/`psql` |
| MotherDuck | 10 GB (Lite) | $0, then a **$250/mo** Business tier | Managed | DuckDB export | **Yes** | DuckDB SQL | DuckDB client |
| Atuin Cloud (Threads) | free | $0 | Hosted (or self-host, MIT) | `atuin` export; clipped payloads | **No** (E2E, by vendor claim) | Built-in plus MCP | `atuin threads setup` hooks |

The hosted databases could store only the extracted message text rather than every raw line. That would cut their volume roughly 5–10× and bring Neon/Turso near their free tiers. But then they're an index, not the archive, and the provider still reads it.

**Why Parquet on B2:**
1. It's the only option that is *queryable as a database*, unreadable by the provider and costs nothing in practice, all at once.
2. Parquet is an open columnar format that DuckDB, Arrow, Spark and pandas all read. It compresses with zstd and holds the raw line, so it's lossless.
3. B2 keeps every object version by default. A bad re-upload or a bug in an uploader can't destroy history, and Object Lock can make it immutable.

**Immature parts, candidly:**
- DuckDB's Parquet encryption supports only a single footer key: no per-column keys yet.
- I found no worked example of `COPY … TO 's3://…' (ENCRYPTION_CONFIG …)` in one step. So the plan writes the file locally, then uploads it.
- Reading encrypted Parquet straight over S3 from DuckDB is likewise unverified. The fallback is an rclone mirror of the bucket on the VM (tens of GB) that queries run against locally. Test both in phase 1.
- End-to-end encryption means **no server-side search**. Search runs on a device that holds the key.

## Architecture

```
 every device (vm, laptop, studio/Windows)            Backblaze B2 bucket "agent-sessions"
 ┌───────────────────────────────────────────┐        (versions kept, optional Object Lock)
 │ Claude SessionEnd/Stop hook + 15-min timer │        host=vm/agent=claude/2026-12/<uuid>.parquet
 │  └─ archive-session <file>                │──────▶ host=laptop/agent=codex/…
 │      1. duckdb: read_json(lines) → table  │ rclone host=studio/agent=claude/…
 │         (host, agent, session_id, cwd,     │ copyto claude-ai/<export-date>.parquet
 │          git_branch, ts, type, role,       │                 │
 │          text, raw_json)                   │                 │ rclone sync (optional)
 │      2. COPY … (ENCRYPTION_CONFIG key)     │                 ▼
 │      3. upload, overwrite same key         │        /mnt/backup/agent-sessions (2nd copy)
 └───────────────────────────────────────────┘
 query from any device: duckdb + key → read_parquet('…/**/*.parquet', encryption_config=…)
 index on vm: cass / SQLite FTS5 over a decrypted cache (rebuildable)
```

- **One file per session**, overwritten whenever the session changes, because resumed sessions grow. Per-device prefixes mean devices never write the same object, so there's no locking. Subagent transcripts go in the same file with a `parent_session` column. A monthly compaction job can merge small files into `month.parquet` if listing gets slow.
- **Uploader:** about 60 lines of shell (bash on Linux, PowerShell on Windows) wrapping two static binaries that run everywhere: `duckdb` and `rclone`. Linux gets a home-manager module with a systemd user timer plus the hook, the same pattern as `backup-dev`. Windows gets a Scheduled Task plus the same Claude hook. The hook only *enqueues* the path; the timer uploads, so a slow network never blocks Claude.
- **Keys:** a single 256-bit Parquet key per archive, kept in the password manager. A B2 application key on each device is restricted to its own `host=<name>/` prefix, with write access and no delete. Lose the Parquet key and the archive is unreadable, so back it up twice.
- **Phone and claude.ai:** a monthly manual export, converted by the same tool into `claude-ai/<date>.parquet`.

## Search and replay

- **Search:** run `duckdb` against the bucket, or the local mirror, filtering by `host`, `agent`, `cwd`, date and `text ILIKE`. For ranked full-text or semantic search, run **cass** (or build a SQLite FTS5 index) on the VM over a decrypted local cache. It can always be rebuilt from the bucket.
- **Resume:** run `COPY (SELECT raw_json FROM … WHERE session_id = '<uuid>' ORDER BY line_no) TO '~/.claude/projects/<cwd-slug>/<uuid>.jsonl'` (the slug is the cwd with `/` replaced by `-`), then `claude --resume <uuid>` from that cwd. Codex is the same idea under `~/.codex/sessions/`. The JSONL schemas aren't stable APIs, so an old session may not resume in a much newer CLI. The `text` column is always readable regardless.
- **Atuin Threads** covers live "continue this on the laptop" without any of this.

## Existing projects (short)

| Project | Licence / state | Agents | Cloud / cross-device | Role here |
|---|---|---|---|---|
| Atuin Threads (≥18.29) | MIT; new feature in a mature tool | 12, including Claude and Codex; not Gemini | Yes: E2E sync, Atuin Cloud or self-hosted | Resume and quick search |
| cass | "MIT + OpenAI/Anthropic rider" (rider unread); alpha; very active | 37 connectors | SSH source sync only | Ranked and semantic search over the local cache |
| sessionwiki, search-sessions, history-search | OSS, small | Claude, Codex, Gemini | No | Alternatives to cass |
| claude-code-log, claude-code-history-viewer (MIT, ~1.6k★) | Active | Claude | No | Render or browse a restored session |
| SpecStory | CLI public (licence not stated) | Claude, Cursor | Opt-in cloud (provider-readable) | Overlaps with agent-roles' `.agents/` |

No existing tool does lossless, encrypted, multi-device cloud archiving. All of them index local files, which is why the plan pairs a thin uploader with these as readers.

## DeltaDB verdict

Delta, Zed's agent-collaboration app built on DeltaDB, has been in **public beta since 2026-09-16**. It's free during the beta, and paid plans are coming. Zed's blog and pricing page state **no licence, no self-hosting and no export API**, and conversations are reported to live on Zed's servers. It records only work done **inside Delta**, so it can't ingest Claude, Codex or Gemini transcripts from other machines. The useful idea, linking each edit to its conversation, we get cheaply from the `cwd`, `git_branch` and HEAD columns. `agent-roles` owns the deeper DeltaDB evaluation.

## Decisions (2026-12-23)

The nixstart PM settled the six open questions as follows.

| # | Question | Decision |
|---|---|---|
| 1 | Encryption vs. hosted search | **End-to-end encryption.** Search runs only on our own devices, with DuckDB. No hosted search. |
| 2 | Bucket provider | **Backblaze B2.** |
| 3 | Scope | **Claude Code sessions, including subagent transcripts, from every device.** Codex and Gemini are out of scope (user decision). |
| 4 | Atuin Threads | **Out of scope.** The existing Atuin setup stays as it is. |
| 5 | Local copy | **Keep a local mirror on each device**: an rclone copy of the bucket, still encrypted. |
| 6 | claude.ai chats | **A manual monthly export with a reminder.** No automation against claude.ai. |
| – | Archive retention | **10 years** in the bucket. At ~9 GB/yr that's under 100 GB, about $0.60/month at year 10. |

Notes:
- **Two retentions.** The 10 years applies to the **bucket**. Local Claude Code retention (`cleanupPeriodDays`) stays at **365 days**. Once a session is in the bucket, the local JSONL is only a working copy.
- **Retention conflict, flagged.** An earlier user message, relayed through test-92, called "10 years" a joke. The PM's decision restores 10 years in the bucket. That doesn't conflict with the 365-day local setting, and it costs pennies, but the user should confirm it.
- **Mirror size.** Each device's mirror grows by about 9 GB/yr. Every device holds the whole bucket, ciphertext only. A small-disk device could mirror just its own `host=` prefix.
- **Not adopted:** cass and Atuin. `agent=` stays in the path layout so other agents could be added later without migrating anything.

## Implementation plan

**Step 1. Spike: DuckDB encrypted Parquet over S3 to B2.** This is a throwaway script, not in the repo. It needs the user's B2 setup below.
1. Convert one real transcript plus its `subagents/` directory into a table: `host`, `agent`, `session_id`, `parent_session`, `cwd`, `git_branch`, `line_no`, `ts`, `type`, `role`, `text`, `raw_json`.
2. Run `PRAGMA add_parquet_key('archive', …)`, then `COPY … TO 's3://<bucket>/host=…/…parquet' (FORMAT parquet, COMPRESSION zstd, ENCRYPTION_CONFIG {footer_key: 'archive'})`, using a DuckDB `S3` secret pointed at B2's S3 endpoint. If the direct write fails, write the file locally and upload it with `rclone copyto`.
3. Run `read_parquet('s3://…/**/*.parquet', encryption_config = {footer_key: 'archive'})` over S3. If that fails, read from the local mirror instead.
4. Check:
   - B2's web UI or a plain `rclone cat` shows **unreadable** content.
   - The round trip is byte-identical: `raw_json` re-emitted in order matches the original file.
   - `claude --resume <uuid>` works on a session restored into `~/.claude/projects/<slug>/`.
   - Compressed size is close to the zstd estimate.
5. Write down the results: which path works (direct or via local), the key format DuckDB accepts, and the timings. Those decide the uploader design.

**Step 2. Uploader package** (`packages/agent-archive`, `writeShellApplication` with `duckdb` and `rclone`):
- `agent-archive enqueue <path>` for the hook.
- `agent-archive flush` uploads queued and changed sessions. It compares the size and mtime of each file against a local state file, then re-uploads the whole session file under the same key.
- `agent-archive backfill` uploads everything already on disk.
- `agent-archive query` opens DuckDB with the key and the secret loaded.
- `agent-archive restore <uuid>` writes the JSONL back into place for `claude --resume`.

**Step 3. Home-manager module** (`home/dev/agent-archive.nix`):
- A Claude Code `SessionEnd` hook that runs `enqueue`.
- A systemd user timer, every 15 minutes plus at login, that runs `flush`.
- A daily `rclone sync` of the bucket into `~/.local/share/agent-archive/mirror`.
- Secrets come from sops-nix (`system/core/secrets.nix`, `secrets/<host>.yaml`) as files with mode 0400.
- Turn it on for the VM and laptop.

**Step 4. Windows (studio host).** A PowerShell port of `enqueue`, `flush` and `mirror`, using `duckdb.exe` and `rclone.exe`. A Scheduled Task runs it every 15 minutes, plus the same `SessionEnd` hook in the Windows `~/.claude/settings.json`. Secrets go in the Windows Credential Manager, or in a file with an ACL restricted to the user.

**Step 5. Backfill and verify** on each device. Sessions in the bucket should equal sessions on disk.

**Step 6. Operations:**
- A monthly claude.ai export reminder. The user downloads the export; `agent-archive import-claude-ai <zip>` turns it into `claude-ai/<date>.parquet`.
- Monthly compaction of small files.
- A quarterly restore drill: resume one old session.
- A B2 lifecycle rule that keeps prior versions for 90 days. Optionally, Object Lock on the bucket.

**Also:** set `cleanupPeriodDays: 365` on the laptop and the Windows host, matching the VM.

### Setup the user must do (agents won't touch accounts or credentials)

1. **Create a B2 account** and enable B2 Cloud Storage. Optionally enable two-factor authentication.
2. **Create a private bucket**, e.g. `agent-sessions-<random>`, with "keep all versions" (the default). Decide whether to enable Object Lock: it can only be enabled at creation time.
3. **Create application keys:**
   - One **per device** (`vm`, `laptop`, `studio`), restricted to that bucket with read and write access. Ideally each is limited to its own `host=<name>/` prefix plus read access to the whole bucket for the mirror. If B2's prefix restriction can't combine those, use one read/write key per device and accept that.
   - One **admin key** for compaction and lifecycle. Keep it offline, in the password manager only.
   - Note each key's `keyID`, `applicationKey` and the bucket's S3 endpoint (`s3.<region>.backblazeb2.com`).
4. **Generate the archive encryption key.** It's a random **256-bit key**, not a passphrase; for example `openssl rand -hex 16` gives a 32-character key. The spike confirms the exact format DuckDB accepts. **Store it in the password manager in two places.** If it's lost, the archive is unreadable, and there's no recovery.
5. **Put the secrets on each device:**
   - NixOS hosts: add `agent-archive-b2-key-id`, `agent-archive-b2-key` and `agent-archive-parquet-key` to `secrets/<host>.yaml` with `sops`.
   - Windows: add them to the Credential Manager.
   An agent can then write the Nix wiring that reads them, without ever seeing the values.
6. **Give the agents the bucket name and endpoint** (not secret) to finish step 1.
7. **Set a monthly calendar reminder** for the claude.ai export: Settings › Privacy › Export data. The link expires in about 24 hours.

## Sources

- Claude Code retention: [data usage docs](https://code.claude.com/docs/en/data-usage), [issue #62476](https://claudeissues.com/issue/62476-bug-claude-code-silently-deletes-conversation-transcripts-after-30-days-by-defau)
- Object storage: [B2 pricing](https://www.backblaze.com/cloud-storage/pricing), [B2 lifecycle / versions](https://www.backblaze.com/docs/cloud-storage-lifecycle-rules), [B2 Object Lock](https://www.backblaze.com/docs/en/cloud-storage-object-lock), [R2 pricing calculator](https://r2-calculator.cloudflare.com/), [R2 price-rise report](https://www.networkworld.com/article/4259084/cloudflare-raises-r2-storage-rates-by-23-putting-cloud-budgets-under-pressure.html)
- Databases: [Turso pricing](https://turso.tech/pricing), [D1 limits](https://developers.cloudflare.com/d1/platform/limits), [D1 pricing](https://developers.cloudflare.com/d1/platform/pricing/index.md), [Neon plans](https://neon.com/docs/introduction/free-plan), [Neon vs Supabase](https://neon.com/guides/neon-launch-plan-vs-supabase-pro-plan), [MotherDuck pricing](https://motherduck.com/pricing/)
- DuckDB and Litestream: [DuckDB Parquet encryption](https://duckdb.org/docs/current/data/parquet/encryption.html), [DuckDB S3 API](https://www.duckdb.org/docs/current/core_extensions/httpfs/s3api), [Litestream S3-compatible](https://litestream.io/guides/s3-compatible/), [Litestream migration (age removed)](https://litestream.io/docs/migration/)
- Delta and DeltaDB: [Zed blog](https://zed.dev/blog/delta-public-beta), [Zed pricing](https://zed.dev/pricing), [The New Stack](https://thenewstack.io/zed-delta-github-alternative/)
- Tools: [Atuin for agents](https://atuin.sh/atuin-for-agents/), [cass](https://github.com/Dicklesworthstone/coding_agent_session_search), [sessionwiki](https://github.com/jbellis/sessionwiki), [search-sessions](https://github.com/STRML/search-sessions), [history-search](https://github.com/tenplus1000/history-search), [claude-code-log](https://pypi.org/project/claude-code-log/), [claude-code-history-viewer](https://github.com/jhlee0409/claude-code-history-viewer), [SpecStory](https://docs.specstory.com/cloud/sync-and-store)
- Agent storage and export: [Codex rollout files](https://codex.danielvaughan.com/2026/04/29/codex-cli-rollout-files-session-recording-replay-audit-trails/), [Gemini CLI sessions](https://geminicli.com/docs/cli/session-management/), [claude.ai export](https://support.claude.com/en/articles/9450526-export-your-claude-data)
