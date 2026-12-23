# Archiving every coding-agent session, from every device, in the cloud

Research only (2026-12-23, revised the same day). Nothing here is built or installed yet. Sized for a horizon of a few years.

## TL;DR

- **Retention first.** Claude Code deletes transcripts older than `cleanupPeriodDays` at startup; the default is 30 days. On the VM it's now 365. The laptop and studio still need the same setting. Don't use `0`: on some versions it stops transcripts being written.
- **Recommendation: an encrypted "flat database" in a Backblaze B2 bucket.** Each device turns each session into one **Parquet file**: one row per transcript line, with a few columns pulled out plus the **original JSON line kept verbatim**, so nothing is lost. The device encrypts the file client-side before upload (DuckDB's Parquet encryption) and uploads it to `b2://agent-sessions/host=…/agent=…/yyyy-mm/<session>.parquet`. Querying is DuckDB, the same SQL from any device. **B2 can't read the transcripts.** It costs **$0 for roughly the first year, then about $0.10–0.25/month.**
- **Why not a hosted SQL database?** Turso, D1, Neon and Supabase all work and give nicer server-side search. But they **can read every transcript**, they store raw text at 4× the size, and they cost about $5–30/month at this volume. D1 also hits its 10 GB per-database cap within a few months.
- **Atuin Threads**, using the free Atuin Cloud or a self-hosted server, is a good *complement* for cross-machine resume and quick search. It's end-to-end encrypted, but it clips tool payloads at about 64 KiB and has no Gemini support, so it can't be the archive.
- **The local `/mnt/backup` copy is optional**: an rclone mirror of the bucket, already encrypted.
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

## Phased plan

1. **Now:** set `cleanupPeriodDays: 365` on the laptop and studio (the VM is done). Create the B2 bucket, a Parquet key and per-host app keys. **Spike:** convert one transcript to encrypted Parquet, upload it, then query it and restore it with `claude --resume`. That settles the unverified DuckDB-over-S3 encryption question.
2. **Week 1:** the uploader module plus `SessionEnd` hook and timer on the VM and laptop, and a backfill of existing transcripts.
3. **Week 2:** the Windows Scheduled Task on studio, Codex/Gemini adapters, and the first claude.ai export.
4. **Week 3:** a decrypted cache on the VM with cass on top. Optional: an `rclone sync` to `/mnt/backup`. Try Atuin Threads after upgrading Atuin to 18.29+.
5. **Ongoing:** monthly compaction, a quarterly restore drill, and a monthly claude.ai export reminder.

## Decisions for the user

1. **End-to-end encryption vs. server-side search.** With E2E (recommended), search runs on a device holding the key. Without it, Neon or Supabase give hosted FTS and pgvector for ~$15–40/month, and the provider can read transcripts that contain secrets.
2. **B2 or R2?** B2 is cheaper and keeps versions; R2 has zero egress and Cloudflare tooling. I recommend B2.
3. **Scope:** subagent transcripts, scratchpad and `/tmp` sessions, `api-request` blobs (the bulk of the bytes), `file-history`?
4. **Atuin Threads** as a complement: Atuin Cloud (free, E2E) or a self-hosted server on the VM?
5. **Keep the local `/mnt/backup` mirror?** It's cheap and already encrypted.
6. **claude.ai:** are monthly manual exports good enough?

## Sources

- Claude Code retention: [data usage docs](https://code.claude.com/docs/en/data-usage), [issue #62476](https://claudeissues.com/issue/62476-bug-claude-code-silently-deletes-conversation-transcripts-after-30-days-by-defau)
- Object storage: [B2 pricing](https://www.backblaze.com/cloud-storage/pricing), [B2 lifecycle / versions](https://www.backblaze.com/docs/cloud-storage-lifecycle-rules), [B2 Object Lock](https://www.backblaze.com/docs/en/cloud-storage-object-lock), [R2 pricing calculator](https://r2-calculator.cloudflare.com/), [R2 price-rise report](https://www.networkworld.com/article/4259084/cloudflare-raises-r2-storage-rates-by-23-putting-cloud-budgets-under-pressure.html)
- Databases: [Turso pricing](https://turso.tech/pricing), [D1 limits](https://developers.cloudflare.com/d1/platform/limits), [D1 pricing](https://developers.cloudflare.com/d1/platform/pricing/index.md), [Neon plans](https://neon.com/docs/introduction/free-plan), [Neon vs Supabase](https://neon.com/guides/neon-launch-plan-vs-supabase-pro-plan), [MotherDuck pricing](https://motherduck.com/pricing/)
- DuckDB and Litestream: [DuckDB Parquet encryption](https://duckdb.org/docs/current/data/parquet/encryption.html), [DuckDB S3 API](https://www.duckdb.org/docs/current/core_extensions/httpfs/s3api), [Litestream S3-compatible](https://litestream.io/guides/s3-compatible/), [Litestream migration (age removed)](https://litestream.io/docs/migration/)
- Delta and DeltaDB: [Zed blog](https://zed.dev/blog/delta-public-beta), [Zed pricing](https://zed.dev/pricing), [The New Stack](https://thenewstack.io/zed-delta-github-alternative/)
- Tools: [Atuin for agents](https://atuin.sh/atuin-for-agents/), [cass](https://github.com/Dicklesworthstone/coding_agent_session_search), [sessionwiki](https://github.com/jbellis/sessionwiki), [search-sessions](https://github.com/STRML/search-sessions), [history-search](https://github.com/tenplus1000/history-search), [claude-code-log](https://pypi.org/project/claude-code-log/), [claude-code-history-viewer](https://github.com/jhlee0409/claude-code-history-viewer), [SpecStory](https://docs.specstory.com/cloud/sync-and-store)
- Agent storage and export: [Codex rollout files](https://codex.danielvaughan.com/2026/04/29/codex-cli-rollout-files-session-recording-replay-audit-trails/), [Gemini CLI sessions](https://geminicli.com/docs/cli/session-management/), [claude.ai export](https://support.claude.com/en/articles/9450526-export-your-claude-data)
