-- YOR commerce foundation for Supabase (PostgreSQL)
-- Apply in a new Supabase project after reviewing the policies below.
create extension if not exists pgcrypto;

create type public.product_status as enum ('draft','active','archived');
create type public.order_status as enum ('pending','paid','processing','shipped','completed','cancelled','refunded');
create type public.affiliate_status as enum ('pending','approved','rejected','suspended');
create type public.commission_status as enum ('pending','approved','paid','reversed');

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text,
  phone text,
  role text not null default 'customer' check (role in ('customer','admin')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.products (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique,
  name text not null,
  description text not null default '',
  price_idr bigint not null check (price_idr >= 0),
  compare_at_price_idr bigint check (compare_at_price_idr is null or compare_at_price_idr >= price_idr),
  image_url text,
  gallery_urls text[] not null default '{}',
  inventory integer not null default 0 check (inventory >= 0),
  status public.product_status not null default 'draft',
  is_featured boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.affiliate_applications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references auth.users(id) on delete set null,
  full_name text not null,
  email text not null,
  social_url text,
  audience_size integer check (audience_size is null or audience_size >= 0),
  message text,
  status public.affiliate_status not null default 'pending',
  reviewed_at timestamptz,
  created_at timestamptz not null default now()
);

create table public.affiliate_profiles (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null unique references auth.users(id) on delete cascade,
  referral_code text not null unique,
  commission_rate numeric(5,4) not null default 0.10 check (commission_rate >= 0 and commission_rate <= 1),
  status public.affiliate_status not null default 'approved',
  created_at timestamptz not null default now()
);

create table public.orders (
  id uuid primary key default gen_random_uuid(),
  order_number text not null unique default ('YOR-' || upper(substr(replace(gen_random_uuid()::text,'-',''),1,10))),
  user_id uuid references auth.users(id) on delete set null,
  customer_name text not null,
  customer_email text not null,
  customer_phone text,
  shipping_address jsonb not null,
  subtotal_idr bigint not null check (subtotal_idr >= 0),
  shipping_idr bigint not null default 0 check (shipping_idr >= 0),
  total_idr bigint not null check (total_idr >= 0),
  status public.order_status not null default 'pending',
  payment_provider text,
  payment_reference text,
  affiliate_id uuid references public.affiliate_profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  product_id uuid references public.products(id) on delete set null,
  product_name text not null,
  unit_price_idr bigint not null check (unit_price_idr >= 0),
  quantity integer not null check (quantity > 0),
  line_total_idr bigint not null check (line_total_idr >= 0)
);

create table public.commission_ledger (
  id uuid primary key default gen_random_uuid(),
  affiliate_id uuid not null references public.affiliate_profiles(id) on delete restrict,
  order_id uuid not null references public.orders(id) on delete restrict,
  amount_idr bigint not null check (amount_idr >= 0),
  status public.commission_status not null default 'pending',
  created_at timestamptz not null default now(),
  unique (affiliate_id, order_id)
);

create index products_status_idx on public.products(status);
create index orders_user_created_idx on public.orders(user_id, created_at desc);
create index orders_status_idx on public.orders(status);
create index affiliate_referral_code_idx on public.affiliate_profiles(referral_code);
create index commission_affiliate_status_idx on public.commission_ledger(affiliate_id, status);

create or replace function public.is_yor_admin()
returns boolean language sql stable security definer
set search_path = public
as $$
  select exists (select 1 from public.profiles where id = auth.uid() and role = 'admin');
$$;

alter table public.profiles enable row level security;
alter table public.products enable row level security;
alter table public.affiliate_applications enable row level security;
alter table public.affiliate_profiles enable row level security;
alter table public.orders enable row level security;
alter table public.order_items enable row level security;
alter table public.commission_ledger enable row level security;

create policy "profiles read own or admin" on public.profiles for select
using (id = auth.uid() or public.is_yor_admin());
create policy "profiles update own or admin" on public.profiles for update
using (id = auth.uid() or public.is_yor_admin())
with check (id = auth.uid() or public.is_yor_admin());

create policy "public read active products" on public.products for select
using (status = 'active' or public.is_yor_admin());
create policy "admin manage products" on public.products for all
using (public.is_yor_admin()) with check (public.is_yor_admin());

create policy "applicant submit application" on public.affiliate_applications for insert
with check (user_id is null or user_id = auth.uid());
create policy "applicant read own application" on public.affiliate_applications for select
using (user_id = auth.uid() or public.is_yor_admin());
create policy "admin manage applications" on public.affiliate_applications for all
using (public.is_yor_admin()) with check (public.is_yor_admin());

create policy "affiliate read own profile" on public.affiliate_profiles for select
using (user_id = auth.uid() or public.is_yor_admin());
create policy "admin manage affiliate profiles" on public.affiliate_profiles for all
using (public.is_yor_admin()) with check (public.is_yor_admin());

create policy "customer read own orders" on public.orders for select
using (user_id = auth.uid() or public.is_yor_admin());
create policy "admin manage orders" on public.orders for all
using (public.is_yor_admin()) with check (public.is_yor_admin());
create policy "customer read own order items" on public.order_items for select
using (exists (select 1 from public.orders o where o.id = order_id and (o.user_id = auth.uid() or public.is_yor_admin())));
create policy "admin manage order items" on public.order_items for all
using (public.is_yor_admin()) with check (public.is_yor_admin());

create policy "affiliate read own commissions" on public.commission_ledger for select
using (exists (select 1 from public.affiliate_profiles a where a.id = affiliate_id and a.user_id = auth.uid()) or public.is_yor_admin());
create policy "admin manage commissions" on public.commission_ledger for all
using (public.is_yor_admin()) with check (public.is_yor_admin());

-- Create a customer profile after Supabase Auth signup.
create or replace function public.handle_new_yor_user()
returns trigger language plpgsql security definer
set search_path = public
as $$
begin
  insert into public.profiles (id, display_name)
  values (new.id, coalesce(new.raw_user_meta_data->>'full_name', new.raw_user_meta_data->>'name', 'YOR Customer'))
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_yor_auth_user_created on auth.users;
create trigger on_yor_auth_user_created
after insert on auth.users
for each row execute procedure public.handle_new_yor_user();

-- IMPORTANT:
-- Never trust browser-submitted totals, inventory, payment status, or commission amounts.
-- Create orders, decrement stock, verify payment webhooks, and write commissions only
-- in trusted server-side Edge Functions using the service role key.
-- Do not expose the service role key in index.html or any public client code.
