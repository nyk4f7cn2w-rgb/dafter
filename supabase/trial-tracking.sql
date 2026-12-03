-- ===== متابعة التجارب من لوحة التحكم =====
alter table public.trials add column if not exists ua text;
alter table public.trials add column if not exists last_seen timestamptz;
alter table public.trials add column if not exists opens int not null default 0;
alter table public.trials add column if not exists store text;
alter table public.trials add column if not exists phone text;
alter table public.trials add column if not exists nrec int not null default 0;

-- نفس trial_status بس يسجل آخر استخدام ومعلومات المحل (اسم/رقم/عدد العمليات)
create or replace function public.trial_status2(p_token text, p_info json default null) returns json
language plpgsql security definer set search_path = public as $$
declare t public.trials;
begin
  update public.trials set
    last_seen = now(),
    opens = opens + 1,
    ua    = coalesce(left(p_info->>'ua', 200), ua),
    store = coalesce(nullif(left(trim(p_info->>'store'), 80), ''), store),
    phone = coalesce(nullif(left(regexp_replace(coalesce(p_info->>'phone',''), '[^0-9+]', '', 'g'), 20), ''), phone),
    nrec  = greatest(0, least(100000, coalesce((p_info->>'nrec')::int, nrec)))
  where token = p_token
  returning * into t;
  if not found then return null; end if;
  return json_build_object('exp', t.exp, 'today', (now() at time zone 'Asia/Baghdad')::date);
end $$;
revoke execute on function public.trial_status2(text, json) from public;
grant execute on function public.trial_status2(text, json) to anon, authenticated;

-- للأدمن بس: قائمة التجارب
create or replace function public.admin_trials() returns setof json
language sql security definer set search_path = public stable as $$
  select json_build_object('token', left(token, 10), 'created_at', created_at, 'exp', exp, 'ip', ip,
         'ua', ua, 'last_seen', last_seen, 'opens', opens, 'store', store, 'phone', phone, 'nrec', nrec,
         'today', (now() at time zone 'Asia/Baghdad')::date)
  from public.trials where public.is_admin() order by created_at desc limit 500;
$$;
revoke execute on function public.admin_trials() from public, anon;
grant execute on function public.admin_trials() to authenticated;
