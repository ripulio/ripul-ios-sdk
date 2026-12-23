# Reading an operations library as the app does

A CMS site can hold an operations library: functions that describe reads and saves against a backend, run on the phone. `check_site` and `set_function`'s stored tests run in the web's engine, which lacks several of the phone's limits. These two tools use the app's own code.

- **`library-check`** opens the whole library for each origin and names the plan, projection or edit session it would refuse. The app keeps the library it had, without a word, when a new one is refused.
- **`run-plan`** runs one operation on replies you write, and prints each request, then the answer or where it failed.

```bash
cd ripul-ios-sdk/tools/cms-library
swift build
.build/debug/library-check site.json my_service my_service_test
.build/debug/run-plan site.json case.json
```

`site.json` is the reply of `POST https://demo.ripul.io/api/v1/site-key/validate` with the site's public key, the read the app makes. Put unpublished functions into its `config.cms.functions` to check them before publishing.

A case:

```json
{
  "origin": "my_service", "slug": "read_calendar_month", "now": "2026-12-22T09:00:00Z",
  "session": {"ids": [21], "jobs": [{"id": 21, "name": "Corner Shop"}], "timeZone": "Europe/London"},
  "inputs": {"day": "2026-12-22T09:00:00+00:00"},
  "replies": [{"method": "GET", "path": "/api/v1/", "reply": {"success": true, "all_workplace_data": []}}]
}
```

`path` matches by prefix, and each reply is used once.
