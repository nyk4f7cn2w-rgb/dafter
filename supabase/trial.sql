-- ===== تجربة البرنامج 3 أيام: مرة وحدة لكل جهاز ولكل IP =====
create table if not exists public.trials (
  token      text primary key,
  device     text not null,
  ip         text not null,
  created_at timestamptz not null default now(),
  exp        date not null
);
create index if not exists trials_device_idx on public.trials(device);
create index if not exists trials_ip_idx on public.trials(ip, created_at);
alter table public.trials enable row level security;
revoke all on public.trials from anon, authenticated, public;
grant select, insert, update, delete on public.trials to service_role;

-- IP الزبون من رؤوس الطلب (Supabase يمررها)
create or replace function public.req_ip() returns text
language sql stable set search_path = public as $$
  select coalesce(
    nullif(current_setting('request.headers', true)::json->>'cf-connecting-ip', ''),
    nullif(split_part(current_setting('request.headers', true)::json->>'x-forwarded-for', ',', 1), ''),
    nullif(current_setting('request.headers', true)::json->>'x-real-ip', ''),
    'unknown');
$$;

-- يبدي التجربة، أو يرجّع نفس التجربة إذا الجهاز أو الـ IP استخدمها قبل
-- النتيجة: {token, exp, today, expired}
create or replace function public.start_trial(p_device text) returns json
language plpgsql security definer set search_path = public as $$
declare
  v_ip text := trim(public.req_ip());
  v_today date := (now() at time zone 'Asia/Baghdad')::date;
  t public.trials;
begin
  if p_device is null or p_device !~ '^[a-f0-9]{32}$' then raise exception 'bad_device'; end if;
  -- نفس الجهاز بأي وقت، أو نفس الـ IP خلال آخر 30 يوم
  select * into t from public.trials
   where device = p_device or (ip = v_ip and v_ip <> 'unknown' and created_at > now() - interval '30 days')
   order by created_at asc limit 1;
  if found then
    return json_build_object('token', t.token, 'exp', t.exp, 'today', v_today, 'expired', v_today > t.exp);
  end if;
  -- حماية من الإغراق
  if (select count(*) from public.trials where created_at > now() - interval '1 hour') >= 60 then
    raise exception 'busy';
  end if;
  insert into public.trials(token, device, ip, exp)
  values (replace(gen_random_uuid()::text, '-', ''), p_device, v_ip, v_today + 2)
  returning * into t;
  return json_build_object('token', t.token, 'exp', t.exp, 'today', v_today, 'expired', false);
end $$;

-- التحقق من التجربة كل ما ينفتح البرنامج
create or replace function public.trial_status(p_token text) returns json
language sql security definer set search_path = public stable as $$
  select json_build_object('exp', t.exp, 'today', (now() at time zone 'Asia/Baghdad')::date)
  from public.trials t where t.token = p_token;
$$;

revoke execute on function public.req_ip(), public.start_trial(text), public.trial_status(text) from public;
grant execute on function public.start_trial(text), public.trial_status(text) to anon, authenticated;
