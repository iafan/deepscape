# URL history: all-in-memory ranking

Status: **Known trade-off, acceptable at current scale · no change proposed yet** · Last updated: 2026-09-12

## Background

The address bar's predictive suggestions are ranked **entirely client-side, in memory** —
SQLite is used only as durable storage, never for querying on the typing hot path.

- At launch, `URLHistoryStore.loadCache()` runs a single unfiltered
  `SELECT url, title, added_at, last_visited, hit_count FROM visits;` (no `WHERE`, no
  `ORDER BY`) and loads **every** row into an in-memory dictionary
  `cache: [String: URLHistoryEntry]`.
- On **every keystroke**, `suggestions(for:limit:)` calls
  `URLHistoryRanker.rank(Array(cache.values), query:, limit:)`. That pure Swift function does
  all the work: match classification, `weight × log(hitCount + 1)` scoring, the sort, and the
  `limit` cap — over the full set of entries, each time.
- SQLite only ever sees: the one `SELECT` at load, an `INSERT … ON CONFLICT … UPDATE` on the
  periodic flush (dirty rows only), and an immediate `DELETE` when an entry is removed.

## Why it's built this way

Deliberate (see the `URLHistoryStore.swift` header): the cache is the single source of truth
so the URL bar can query **synchronously** on every keystroke without touching disk, and
ranking lives in **one pure function** (`URLHistoryRanker`) shared by the real store and the
`SampleURLHistoryProvider` preview stub — so ranking is identical everywhere and unit-testable
without a database.

## The inefficiency

Both cost and memory scale with total history size, not with what the query could actually
match:

- **Memory**: the entire `visits` table is resident for the app's lifetime.
- **CPU per keystroke**: `rank` allocates `Array(cache.values)`, then substring-matches and
  scores every entry, on the main thread, on each character typed.

At browser-history scale (thousands, low tens of thousands of rows) this is negligible. It
only becomes a problem at a scale Deepscape is unlikely to reach — hundreds of thousands of
entries — where the resident cache and the per-keystroke full scan would both start to hurt.

## If it ever needs fixing

Push a cheap **candidate prefilter** into SQL and rank only the survivors, keeping
`URLHistoryRanker` as the scorer:

- Add indexes and a `WHERE url LIKE ? OR title LIKE ?` (or a proper FTS table) to fetch a
  bounded candidate set per query, instead of holding and scanning everything.
- Rank that candidate set with the existing pure function (so ranking stays identical and
  testable) — the function doesn't care whether its input is the whole table or a shortlist.
- This trades the synchronous-on-every-keystroke guarantee for a query; a small in-memory
  LRU of recent results, or debouncing, would soften that.

No change is proposed now — this document exists so the trade-off is a recorded decision, not
a surprise.
