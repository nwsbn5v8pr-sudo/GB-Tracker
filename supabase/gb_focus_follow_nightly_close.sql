-- Nightly GB close at 11:59 PM Pacific, run by pg_cron on the server so the
-- board saves and clears even when every iPad is closed. iPads that are open
-- at 11:59 still try too; gb_focus_follow_close_day takes a lock and returns
-- {already:true} for whoever comes second, so they can't double-close.

create or replace function public.gb_focus_follow_build_snapshot()
returns jsonb
language sql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', m.id,
      'name', coalesce(m.name, ''),
      'role', coalesce(m.role, ''),
      'checkedIn', coalesce(m.checked_in, false),
      'ac', coalesce(m.ac, 0),
      'pz', coalesce(m.pz, 0) + coalesce(m.upgrade, 0),
      'upgrade', 0,
      'biz', coalesce(m.biz, 0),
      'acc', coalesce(m.acc, 0),
      'demo', coalesce(m.demo, 0),
      'step', coalesce(m.step, ''),
      'notes', coalesce(m.notes, ''),
      'updatedAt', (extract(epoch from m.updated_at) * 1000)::bigint,
      'rev', coalesce(m.revision, 0),
      'revBy', coalesce(m.updated_by, '')
    ) order by m.name), '[]'::jsonb)
  from public.gb_focus_follow_members m
  where m.removed = false;
$$;

create or replace function public.gb_focus_follow_nightly_close()
returns jsonb
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $$
declare
  v_local timestamp without time zone := now() at time zone 'America/Los_Angeles';
  v_active boolean;
begin
  -- Cron fires at both 06:59 and 07:59 UTC so one of them is 11:59 PM
  -- Pacific in both standard and daylight time; the other one does nothing.
  if v_local::time < time '23:59' then
    return jsonb_build_object('ok', true, 'skipped', true, 'local_time', v_local);
  end if;

  select exists (
    select 1 from public.gb_focus_follow_members
    where removed = false and (
      checked_in or coalesce(ac,0) > 0 or coalesce(pz,0) > 0 or coalesce(upgrade,0) > 0 or
      coalesce(biz,0) > 0 or coalesce(acc,0) > 0 or coalesce(demo,0) > 0 or
      coalesce(step,'') <> '' or coalesce(notes,'') <> '')
  ) into v_active;

  return public.gb_focus_follow_close_day(v_local::date, public.gb_focus_follow_build_snapshot(), v_active);
end;
$$;

revoke all on function public.gb_focus_follow_nightly_close() from public, anon, authenticated;
revoke all on function public.gb_focus_follow_build_snapshot() from public, anon, authenticated;

select cron.schedule('gb-nightly-close', '59 6,7 * * *', $$select public.gb_focus_follow_nightly_close()$$);
