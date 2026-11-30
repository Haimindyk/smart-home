# Web app crash reports

Signed-in members' browsers report uncaught errors, unhandled promise
rejections and crashes caught by `src/app/error.tsx` / `global-error.tsx`
through `report_client_error()` (migration `20261130130000_client_errors.sql`).

- Stored in `private.client_errors`: message, first 15 stack lines, page path
  (query strings and fragments are removed), release (commit), user agent,
  user and member ids.
- At most 30 reports per user per hour; the same message is sent at most once
  a minute per page load. Rows older than 30 days are deleted.
- Nothing is readable from the client. Inspect with SQL as the database owner:

```sql
-- Most frequent crashes in the last 7 days
select message, release, count(*) as reports, count(distinct user_id) as people, max(created_at) as last_seen
from private.client_errors
where created_at > now() - interval '7 days'
group by message, release
order by reports desc
limit 20;
```
