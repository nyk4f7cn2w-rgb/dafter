-- ===== بيانات التجارب المجانية على السيرفر (حتى الأدمن يدز تقاريرهم) =====
alter table public.trials add column if not exists data jsonb;
alter table public.trials add column if not exists data_at timestamptz;

create or replace function public.trial_push(p_token text, p_data jsonb) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if p_token is null or p_data is null or pg_column_size(p_data) > 3000000 then return false; end if;
  update public.trials set data = p_data, data_at = now()
   where token = p_token
     and exp >= (now() at time zone 'Asia/Baghdad')::date - 1
     and (data_at is null or data_at < now() - interval '5 seconds');
  return found;
end $$;
revoke execute on function public.trial_push(text, jsonb) from public;
grant execute on function public.trial_push(text, jsonb) to anon, authenticated;

create or replace function public.admin_trial_data() returns setof json
language sql security definer set search_path = public stable as $$
  select json_build_object('tid', left(token, 10), 'store', store, 'phone', phone, 'exp', exp, 'data', data)
  from public.trials where public.is_admin() and data is not null order by created_at desc limit 300;
$$;
revoke execute on function public.admin_trial_data() from public, anon;
grant execute on function public.admin_trial_data() to authenticated;
