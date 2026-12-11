-- SMB SHABU reservation database (Supabase PostgreSQL)
-- Run in Supabase SQL Editor. Review and customize RLS before production use.
create extension if not exists pgcrypto;

create table if not exists public.customers (
  id uuid primary key default gen_random_uuid(),
  full_name text not null,
  phone text not null,
  created_at timestamptz not null default now()
);

create table if not exists public.staff_profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null,
  role text not null check (role in ('staff','admin')) default 'staff'
);

create table if not exists public.packages (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  price numeric(10,2) not null check (price >= 0),
  is_active boolean not null default true
);

create table if not exists public.restaurant_tables (
  id text primary key,
  capacity integer not null default 6 check (capacity > 0),
  is_active boolean not null default true
);

create table if not exists public.reservations (
  id uuid primary key default gen_random_uuid(),
  reservation_code text unique not null,
  queue_number text not null,
  customer_id uuid references public.customers(id),
  package_id uuid references public.packages(id),
  table_id text references public.restaurant_tables(id),
  guest_count integer not null check (guest_count between 1 and 6),
  service_date date not null,
  start_at time not null,
  end_at time not null,
  total_amount numeric(10,2) not null,
  deposit_amount numeric(10,2) not null,
  status text not null check (status in ('pending','confirmed','checked_in','no_show','cancelled','completed')) default 'pending',
  late_deadline timestamptz,
  created_at timestamptz not null default now(),
  check (end_at > start_at),
  check (deposit_amount = total_amount * 0.5)
);

create table if not exists public.payments (
  id uuid primary key default gen_random_uuid(),
  reservation_id uuid not null references public.reservations(id) on delete cascade,
  amount numeric(10,2) not null,
  payment_method text not null default 'promptpay',
  transaction_reference text,
  status text not null check (status in ('submitted','verified','rejected')) default 'submitted',
  verified_by uuid references auth.users(id),
  verified_at timestamptz,
  created_at timestamptz not null default now()
);

create table if not exists public.table_sessions (
  id uuid primary key default gen_random_uuid(),
  reservation_id uuid not null references public.reservations(id),
  table_id text not null references public.restaurant_tables(id),
  started_at timestamptz not null,
  expected_end_at timestamptz not null,
  actual_end_at timestamptz,
  status text not null default 'active' check (status in ('active','completed'))
);

create table if not exists public.queue_history (
  id uuid primary key default gen_random_uuid(),
  reservation_id uuid not null references public.reservations(id),
  action text not null,
  note text,
  changed_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);

insert into public.packages(name,price) values
('SMB CLASSIC',299),('SMB PREMIUM',599),('SMB LUXURY',999)
on conflict do nothing;

insert into public.restaurant_tables(id,capacity) values
('T01',6),('T02',6),('T03',6),('T04',6),('T05',6),
('T06',6),('T07',6),('T08',6),('T09',6),('T10',6)
on conflict do nothing;

-- IMPORTANT:
-- Do not enable public INSERT or expose the Supabase service_role key in browser code.
-- For real online booking, create a server-side Edge Function that:
-- 1) validates the customer and package,
-- 2) atomically checks table/time conflicts,
-- 3) temporarily holds the table during payment,
-- 4) verifies payment through a supported payment provider/webhook,
-- 5) confirms reservation only after verified payment.
-- Add staff-only RLS policies after creating staff accounts and role checks.
