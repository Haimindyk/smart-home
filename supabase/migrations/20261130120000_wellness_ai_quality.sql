-- How well the AI meal analysis is doing for the signed-in user, from data
-- that is already stored: job outcome and timing (wellness_ai_jobs) and
-- whether the estimate was later corrected (meals.data.aiEstimate). Runs as
-- the caller, so the existing owner-only policies decide what is counted.
create or replace function public.wellness_ai_quality(p_days integer default 30)
returns jsonb
language sql
stable
security invoker
set search_path = public
as $$
  with jobs as (
    select status, error_code,
      case when jsonb_typeof(result->'photoPerformance'->'totalMs') = 'number'
        then (result->'photoPerformance'->>'totalMs')::numeric end as elapsed_ms
    from public.wellness_ai_jobs
    where owner_user_id = auth.uid()
      and kind in ('nutrition_photo', 'nutrition_text')
      and created_at >= now() - make_interval(days => least(greatest(p_days, 1), 365))
  ), estimated as (
    select (data->'aiEstimate'->>'lastCorrectionId') is not null as corrected
    from public.meals
    where owner_user_id = auth.uid() and deleted_at is null and data ? 'aiEstimate'
      and created_at >= now() - make_interval(days => least(greatest(p_days, 1), 365))
  )
  select jsonb_build_object(
    'days', least(greatest(p_days, 1), 365),
    'analyses', (select count(*) from jobs where status in ('complete', 'failed')),
    'completed', (select count(*) from jobs where status = 'complete'),
    'failed', (select count(*) from jobs where status = 'failed'),
    'medianMs', (select percentile_cont(0.5) within group (order by elapsed_ms) from jobs where status = 'complete' and elapsed_ms >= 0),
    'p95Ms', (select percentile_cont(0.95) within group (order by elapsed_ms) from jobs where status = 'complete' and elapsed_ms >= 0),
    'topError', (select error_code from jobs where status = 'failed' and error_code is not null
                 group by error_code order by count(*) desc, error_code limit 1),
    'mealsFromAi', (select count(*) from estimated),
    'mealsCorrected', (select count(*) from estimated where corrected)
  );
$$;
revoke execute on function public.wellness_ai_quality(integer) from public, anon;
grant execute on function public.wellness_ai_quality(integer) to authenticated;
