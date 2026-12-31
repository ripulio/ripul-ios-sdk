# CMS operations and record editing on iOS

Create one `CmsApiOperationRunner.Host` when an authenticated service session
starts and set it on `CmsClientConfig.operationHost`. Reuse that host for its
pages. Create a fresh host on account or environment change. The host owns the
trusted origin, authentication, expiry, transport and private receipt reader.
Keep credentials out of `session`, which is visible to site operations. The
transport receives a relative path with escaped segments, a query dictionary
and an optional JSON body. Throw `Failure.refused` only for a definite refusal.

The site supplies `functions`, `apiOperations` and `recordEditSessions`.
Both the visitor and designer loaders bind these definitions. A row form with
`action.form.editSessionSlug` gets its identity, lookup arguments and initial
fields from `bindRow`. A lookup argument can change independently of an immutable
key. Omit the legacy record source and form load. The normal form validates
input, waits for the child editor to commit and debounces watched changes.
Each receipt patches the draft and server totals. Save sends outstanding edits.
Cancel checks the current server record, protects conflicting edits and restores
the opening values only if necessary. A dismissed form or terminated process
cannot automatically reverse a completed write.

The website reads the record as its form opens too, and saves it in one request (31 December 2026:
[cmsRecordForm.md](../../chrome-extension/docs/architecture/cmsRecordForm.md#a-record-read-as-its-form-opens-on-the-website)).

Android does all of this too (31 December 2026: `CmsRecordEditSession.kt`, and
`CmsFormLive.kt` for the form), held to the same cases on the shared example
(`cmsRecordEditSession.example.json`). While a change is on its way the iPhone's
form is off. On Android what isn't watched can still be typed in, such as a note,
and a press on a watched field waits for the answer.

Identical reads made at the same time share one request. A read that skips the
cache (`cachePolicy: "bypass"`) always makes its own, in place of one still on
its way, and whoever asked first gets that newer answer. As an app starts,
several of its pages often ask one such question together.

More often they ask it one after another. A library can have those share too:
`shareReads: 30` in its root index (`api_operations_v2`, beside `apiOperations`)
says for how many seconds a read alike is told what the last one was told, 60 at
most. Being turned away is shared, a reply that was lost isn't. Anything sent that
changes something ends it at once, in whatever plan, and so does a read that skips
the cache, whose newer answer is then the one that is shared. Replies are kept whole,
in memory only, and go by themselves. From SDK 0.10.3; an older app takes no notice.
The server does the same within one request. In WAC Next with eight jobs, opening the
app had asked wac's server about 200 things, a job's roles alone 54 times.

## Host responsibilities

- Bind a logical origin to a specific service. Keep authentication and redirect
  checks in the transport. Each request must match the host and the operation's
  allowed origins.
- Declare private inputs on both the edit session and the write operation.
  Configure response redactions before extraction. Use `readPrivate` to locate
  the exact record in raw receipts by its complete key. Return nil for a missing
  receipt. A cached projection then needs a fresh read. Use an explicit JSON
  null for an observed empty value. Only `localFields` can attach private values.
- Use `confirm` for additional local checks on a matched row. A failed check
  after dispatch keeps the write unresolved, as a lost reply does (see below).
  Locks, partial-operation checkpoints and read caches live in memory for the
  current definitions. There is no replay after restart.
- When a save looks at what is there before it changes anything, give it and the operations it calls
  `"resume": {"fresh": true}`: after a refusal or a lost reply the next run starts from the first step, and nothing stays
  locked. One that runs by itself (`portalConfig.autoRuns`) needs it most, with nobody there to open the app once more.
  No step of it can then have `onRefused: "checkpoint"`. An operation that calls such a one with `softFail` goes
  on when the service turns it away (its answer is `{"ok": false}`), and stops at a lost reply. Apps from before 0.10.2
  take no notice of it: they keep the lock until they are opened again, and stop at a refusal too.
- A save that has something else to do beside it, such as telling another service of it, calls that with `"aside": true` on
  the `operation` step. Whatever becomes of it, a lost reply too, the save goes on and is judged without it: put the step
  after `confirm`, and it neither unsettles the confirmed save nor fails it. Its answer is `{"ok": false}` when it didn't
  work. Only an operation that starts afresh each time may be called so. A library that uses it isn't read by an app
  from before 0.10.2.
- An operation called on the way that starts afresh each time leaves nothing in doubt once it is done, so it does not
  count as a save of the plan that called it (from 0.10.2).
- **A plan can stop in its own words.** `"stops": "error"` on a `function` step names a field of its answer. With text in
  it the plan ends there as a refusal, and the person is told that text, through any operation that called it. The words
  say that nothing was done: a save may stop only before it has sent anything, unless it starts afresh each time. A trace
  never holds the words. A library that uses it isn't read by an app from before 0.10.2.
- Use `project` to run independent rows through a named QuickJS function in
  bounded batches. Choose a size within the sandbox input and output limits.
  Run reconciliation across the complete result.

## When no answer comes

A change can go out and its answer never arrive: the signal drops, or the service takes too long. Nobody can say then
whether it was made. Without more, a save keeps its lock until the app is opened again, so that nothing is sent twice,
and the person is told to check the record. Nobody should have to: say how each save finds out.

- **An edit session finds out by itself** (from SDK 0.10.7). Whatever is pressed next reads the record first. With the
  change in it, it is not sent again, and the form gets what the service gave it, such as the ids of what was added. As it
  was before, the change is sent. Anything else there is somebody else's: it is left alone, and the form says that the
  record has changed. With no signal to look with, it says so and looks again at the next press.
- **A review's last command** (save, undo or delete) that has `"resume": {"fresh": true}` may be sent again, or another
  one pressed in its place. The record says what became of it: still there, it never arrived; gone, it got through, and it
  isn't sent twice. So the session's read has to say when there is none, with nothing at its `recordPath` (null) or no row
  in its `collectionPath`. A last command without it holds the record until the app is opened again.
- **Any other save** looks first in its own steps, and has `"resume": {"fresh": true}`. A step reads what is there; when it
  is already as asked, `when` passes over the step that sends, and the answer is made from what was read.
- **It can wait, as one made with no signal does.** `runner.lostToConnection(slug)` is true when the connection ended a save
  that may be sent again. Answer the mutation with `"diagnostics": {"connection": true}`, and one with `action.offline`
  goes into the queue with the time it was pressed, and is sent again until it is answered. One that can't wait shows its
  words. For any save that may have changed something without saying so (`runner.mayHaveChanged(slug)`), answer
  `"unsure": true`: the queries it names are read again.
- **What it was about to clear is cleared**: the cache keys and queries of the `invalidate` steps it never reached, as far
  as their names are known, and its `invalidateQueries`.
- **Turned away part of the way**, one that starts afresh is told apart from one that got no answer: something before that
  step was saved. It fails as `checkpoint`, and its `feedback.checkpoint` says so.
- **In its own words.** An operation's `feedback` (`uncertain`, `unconfirmed`, `refused`, `blocked`, `checkpoint`, and from SDK
  0.10.15 `failed`, for a function that turned it away with a `throw`; an app from before that refuses a library with it)
  is what a form shows of it too, an edit session's included. Say what to press, not what to check.

## Separate layout and data sites

Create one `CmsApiOperationRunner(siteFunctions:apiOperations:recordEditSessions:host:)`
from the pinned data site. Return it from `CmsClientConfig.operationLibrary`
after checking the active session. Call `await library.close()` on sign-out or
replacement. Even retained forms then lose access. A host can return additional
device-only metadata alongside declared private fields in `readPrivate`.
`encodePrivate` receives that metadata only for a changed field. Every confirmed
response must preserve it. Never put it in the draft, projection or cache.

For sites with separate publication cycles the pure `api_operations` function
receives two strings, `origin` and `key`. The key `index` returns JSON containing
`schemaVersion` 1, operation and session slug arrays, and optional `forms` and
`projections`. Fetch each definition by its slug. Explicit operation or session
arrays take precedence as a set. They can still use the index for bindings and
projections. A binding maps a mutation to `{source, editSessionSlug}`. Its source
and the session's `mutationSlug` must match the form. This lets old layouts use
sessions without a custom Swift registration for each source.

A projection maps a function slug to a JSON input name, a batch size and array
output names. The SDK concatenates each output in input order. For nested lists,
declare header columns and child collections. The first row for each parent
contains `parent` even when no children exist. Optional `presence` paths return
booleans in `present` on this row. A child row has `parent`, `collection` and
`item`. Only selected paths appear, with dots preserved in the keys. An empty
required collection is valid. Missing or malformed required collections fail.
The input list itself may be missing only where the step that reads it marks it
`optional`: it is then an empty list (from SDK 0.10.11), since some servers leave
a list out when there is nothing in it.
Optional `dates` converts selected ISO instants to the specified time zones
using system daylight-saving rules. `"device"` is the zone the phone is in as it
is read (from SDK 0.10.13; an older app refuses the whole library, so raise the
oldest version of the app first). Run totals and duplicate checks after all
pages have been joined.

**What time it is.** A plan has `$session.nowIso`, in UTC, for comparing moments,
and `$session.nowLocal`, the same moment on the phone's own clock with its offset,
for what day it is there (from SDK 0.10.13). `$session.timeZone` is that zone's name,
such as `Europe/London`, for a server that keeps it (from SDK 0.10.15). `$session.appVersion`
and `$session.appBuild` are the app's own, as the App Store shows them, for a server that
keeps which one somebody has (the same SDK). A site function
has no clock and no time-zone rules of its own. An answer that is kept (`cache`) is kept for the zone
it was read in: after a flight it is asked for again, and so is what is on screen
where its rows are older than their query's `staleTimeMs`.

```json
{
  "schemaVersion": 1,
  "apiOperations": ["read_orders", "update_line"],
  "recordEditSessions": ["edit_line"],
  "forms": {"edit": {"source": "line", "editSessionSlug": "edit_line"}},
  "projections": {
    "map_lines": {
      "input": "groups", "outputs": ["headers", "lines"], "size": 8,
      "header": ["id", "customer.id"], "presence": ["delivery"],
      "children": [
        {"path": "lines", "required": true, "columns": ["id", "count", "due"],
         "dates": {"due": "America/New_York"}}
      ]
    }
  }
}
```

## Asking another CMS site

A person of one site is sometimes known to another: a supplier's portal that has their orders, an employer's that has their
rota. An operation asks it with a step of kind `site`, which runs one of that site's saved queries or mutations, and gives
its answer to the steps after it. The library's index lists the sites it may ask, by the name a step uses:

```json
{
  "schemaVersion": 2,
  "apiOperations": ["next_deliveries"],
  "sites": {"supplier": {"cmsId": "cms_supplier", "siteKey": "pk_live_…", "origin": "https://supplier.example"}}
}
```

```json
{"id": "due", "kind": "site", "site": "supplier", "query": "deliveries_by_code",
 "params": {"code": {"ref": "$input.code"}, "from": {"value": {"ref": "$steps.week.from"}, "type": "date"}}}
```

- **One of `query` and `mutation`**, by its name on that site, written out: never worked out as the plan runs. A mutation
  needs a plan that writes. It has to be open to that site's public key (`exposedToSiteKey`), and the key usable from
  `origin`. An index that lists no such site, or a step that names one it doesn't list, stops the library from opening.
- **Nothing of the person's sign-in here goes with it**, nor any private input. The other site knows only what `params`
  say, so its queries have to ask for something only that person has, such as a code it gave them.
- **A value says its own type**: text, a whole number, a decimal, yes or no, or a list of them. `{value, type}` says
  another one (`date`, `timestamp`, `float`). A missing value is sent as nothing (null), not left out: a mutation's
  statement needs every value it names.
- **What it gives**, unless `extract` says otherwise: a query's `rows`, or `changed`, how many a mutation changed.
  `extract`, `extractRoot`, `assert`, `redactPaths`, `marksAcknowledged`, `onRefused` and `onUncertain` are a request's.
- **A no** (any 4xx, or `ok: false`) is a refusal, as the site's own backend's is, and can be tried again. No answer to a
  mutation says nothing about whether it ran.
- The app's host asks through Ripul's service by itself (`CmsSiteService`); `Host(askSite:)` gives it another way, or a
  made-up one. On the web the worker asks in its own process, through the same doors a page of that site uses. A
  widget's reads take the sites they ask with them.

The two are held to one table, `chrome-extension/packages/shared-types/src/cmsSiteStep.cases.json` (`CmsSiteStepTests`,
`siteStep.test.ts`). An app from before 0.10.1 refuses a library that has such a step and keeps the one it had: publish one
once that app is out of use (`portalConfig.apps`).

## Tests

`swift test` runs them on the Mac: `CmsOperationTests` and `CmsRecordEditSessionTests`,
with the real QuickJS engine and in-memory HTTP. They read two example sites from
`chrome-extension/packages/shared-types/src/cmsRecordEditSession.example.json` and
`cmsApiComposition.example.json`: a calendar of shifts, and an order with a quantity, a
discount and a private note. In a checkout without that folder they are skipped.

One test loads both sites in one process. It opens a tapped row through the shared form,
validates drafts, applies the server's calculation, saves a private edit, reopens the row,
changes it again, and checks the fresh read, the restoring write and the final read:

| Example | On open | Saved | New edit | After Cancel | Requests during Cancel |
| --- | ---: | ---: | ---: | ---: | --- |
| Worked entry | £50 | £54 | £56 | £54 | GET, PUT, GET |
| Order | £36 | £72 | £108 | £72 | GET, PATCH, GET |

The first read checks for conflicts before the restore, and a second Cancel sends nothing.

On an iPhone simulator, `bash scripts/test-cms-operation-sessions.sh "$SIMULATOR_UDID"`
builds the same tests into one bundle that links the whole SDK, and fails on a skip, a
missing test or a request out of order (`scripts/verify-cms-operation-tests.py`). It needs
XcodeGen. The answers are made up: using the app itself is a check of its own.
