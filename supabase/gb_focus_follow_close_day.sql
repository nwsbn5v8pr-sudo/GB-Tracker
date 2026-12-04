-- Atomic end-of-day close for the GB tracker.
-- The members table only allows reads from the browser (RLS has a SELECT
-- policy only), so every write must go through a SECURITY DEFINER function.
-- This one saves the day's snapshot and clears the whole board in one locked
-- step, and does nothing when another iPad has already closed the day.
create or replace function public.gb_focus_follow_close_day(p_history_date date, p_snapshot jsonb, p_save_history boolean default true)
returns jsonb
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_local timestamp without time zone;
  v_new date;
  v_total integer;
  v_open integer;
  v_reset integer;
begin
  perform pg_advisory_xact_lock(hashtext('gb-focus-follow-daily-rollover'));

  -- Same America/Los_Angeles 11:59 PM business-day boundary as the browser.
  v_local := now() at time zone 'America/Los_Angeles';
  v_new := v_local::date + case when v_local::time >= time '23:59' then 1 else 0 end;

  if p_history_date is null or p_history_date >= v_new then
    raise exception 'Closing date % must be before the current shift day %.', p_history_date, v_new;
  end if;

  select count(*)::integer into v_total from public.gb_focus_follow_members where removed = false;
  select count(*)::integer into v_open from public.gb_focus_follow_members where removed = false and shift_date < v_new;

  if v_open = 0 then
    return jsonb_build_object('ok', true, 'already', true, 'new_shift_date', v_new);
  end if;

  if p_snapshot is null or jsonb_typeof(p_snapshot) <> 'array' or jsonb_array_length(p_snapshot) <> v_total then
    raise exception 'Archive snapshot row count (%) does not match active roster count (%).',
      coalesce(jsonb_array_length(p_snapshot), 0), v_total;
  end if;

  if coalesce(p_save_history, true) then
    insert into public.gb_focus_follow_history(history_date, snapshot, updated_at)
    values (p_history_date, p_snapshot, now())
    on conflict (history_date) do update set snapshot = excluded.snapshot, updated_at = excluded.updated_at;
  end if;

  update public.gb_focus_follow_members
  set checked_in = false,
      ac = 0, pz = 0, upgrade = 0, biz = 0, acc = 0, demo = 0,
      step = '', notes = '',
      revision = (extract(epoch from clock_timestamp()) * 1000)::bigint,
      updated_at = now(),
      updated_by = 'daily-rollover',
      shift_date = v_new
  where removed = false;
  get diagnostics v_reset = row_count;

  return jsonb_build_object('ok', true, 'history_date', p_history_date, 'new_shift_date', v_new,
    'rows_reset', v_reset, 'history_saved', coalesce(p_save_history, true));
end;
$function$;

grant execute on function public.gb_focus_follow_close_day(date, jsonb, boolean) to anon, authenticated;
