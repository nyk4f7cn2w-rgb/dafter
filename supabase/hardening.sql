-- ===== تشديد الحماية =====

-- 1) مفتاح توقيع الأكواد: يعيش بالسيرفر بس، ما يوصله غير دالة sign-code
create table if not exists public.signing_keys (
  id   int primary key check (id = 1),
  priv jsonb not null,
  pub  jsonb not null,
  created_at timestamptz not null default now()
);
alter table public.signing_keys enable row level security;
revoke all on public.signing_keys from anon, authenticated, public;
grant select, insert on public.signing_keys to service_role;

-- 2) السيرفر يرفض حفظ بيانات محل اشتراكه منتهي (حتى لو أحد شال القفل من جهازه)
create or replace function public.shop_active(p_id text) returns boolean
language sql security definer set search_path = public stable as $$
  select exists(select 1 from public.clients c
                where c.id = p_id and c.exp >= (now() at time zone 'Asia/Baghdad')::date);
$$;
revoke execute on function public.shop_active(text) from public, anon;
grant execute on function public.shop_active(text) to authenticated;

drop policy if exists shops_upd on public.shops;
create policy shops_upd on public.shops for update to authenticated
  using (owner = auth.uid())
  with check (owner = auth.uid() and public.shop_active(id));
