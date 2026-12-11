-- SMB SHABU: Supabase setup (run AFTER supabase-schema.sql)
-- Public browser key is publishable only. Never put service_role/secret key in this project.
alter table public.customers enable row level security;
alter table public.staff_profiles enable row level security;
alter table public.packages enable row level security;
alter table public.restaurant_tables enable row level security;
alter table public.reservations enable row level security;
alter table public.payments enable row level security;
alter table public.table_sessions enable row level security;
alter table public.queue_history enable row level security;

-- Remove permissive public policies if any were created during testing.
drop policy if exists "public read packages" on public.packages;
drop policy if exists "public read tables" on public.restaurant_tables;
drop policy if exists "staff read profiles" on public.staff_profiles;
drop policy if exists "staff read customers" on public.customers;
drop policy if exists "staff read reservations" on public.reservations;
drop policy if exists "staff update reservations" on public.reservations;
drop policy if exists "staff read payments" on public.payments;
drop policy if exists "staff update payments" on public.payments;
drop policy if exists "staff read sessions" on public.table_sessions;
drop policy if exists "staff read queue" on public.queue_history;

create policy "public read packages" on public.packages for select to anon, authenticated using (is_active = true);
create policy "public read tables" on public.restaurant_tables for select to anon, authenticated using (is_active = true);

create or replace function public.smb_is_staff()
returns boolean
language sql stable security definer
set search_path = public, pg_temp
as $$ select exists(select 1 from public.staff_profiles where id=auth.uid()); $$;
revoke all on function public.smb_is_staff() from public;
grant execute on function public.smb_is_staff() to authenticated;

create policy "staff read profiles" on public.staff_profiles for select to authenticated
using (id = auth.uid());
create policy "staff read customers" on public.customers for select to authenticated
using (public.smb_is_staff());
create policy "staff read reservations" on public.reservations for select to authenticated
using (public.smb_is_staff());
create policy "staff update reservations" on public.reservations for update to authenticated
using (public.smb_is_staff()) with check (public.smb_is_staff());
create policy "staff read payments" on public.payments for select to authenticated
using (public.smb_is_staff());
create policy "staff update payments" on public.payments for update to authenticated
using (public.smb_is_staff()) with check (public.smb_is_staff());
create policy "staff read sessions" on public.table_sessions for select to authenticated
using (public.smb_is_staff());
create policy "staff read queue" on public.queue_history for select to authenticated
using (public.smb_is_staff());

create or replace function public.smb_available_tables(p_date date, p_start time)
returns setof text
language sql
security definer
set search_path = public, pg_temp
as $$
  select t.id
  from public.restaurant_tables t
  where t.is_active
    and not exists (
      select 1 from public.reservations r
      where r.table_id=t.id
        and r.service_date=p_date
        and r.status in ('pending','confirmed','checked_in')
        and r.start_at < (p_start + interval '2 hours')::time
        and r.end_at > p_start
    )
  order by t.id;
$$;

create or replace function public.smb_create_booking(
  p_name text, p_phone text, p_package_id uuid, p_guest_count integer,
  p_date date, p_start time, p_table_id text, p_payment_ref text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_package public.packages%rowtype;
  v_customer_id uuid;
  v_reservation_id uuid;
  v_code text;
  v_queue text;
  v_end time;
  v_total numeric(10,2);
  v_deposit numeric(10,2);
begin
  if length(trim(coalesce(p_name,''))) < 2 then raise exception 'กรุณาระบุชื่อผู้จอง'; end if;
  if p_phone !~ '^0[0-9]{9}$' then raise exception 'เบอร์โทรศัพท์ไม่ถูกต้อง'; end if;
  if p_guest_count < 1 or p_guest_count > 6 then raise exception 'จำนวนลูกค้าต้องอยู่ระหว่าง 1-6 คน'; end if;
  if p_date < current_date then raise exception 'ไม่สามารถจองวันที่ผ่านมาแล้ว'; end if;
  if extract(minute from p_start)::integer not in (0,30) then raise exception 'รอบจองต้องห่างกัน 30 นาที'; end if;
  v_end := (p_start + interval '2 hours')::time;
  if v_end <= p_start then raise exception 'เวลาใช้บริการไม่ถูกต้อง'; end if;

  select * into v_package from public.packages where id=p_package_id and is_active;
  if not found then raise exception 'ไม่พบแพ็กเกจที่เลือก'; end if;
  if not exists(select 1 from public.restaurant_tables where id=p_table_id and is_active and capacity >= p_guest_count) then
    raise exception 'ไม่พบโต๊ะหรือจำนวนที่นั่งไม่เพียงพอ';
  end if;

  -- Serialize booking attempts for the same table and date to prevent double booking.
  perform pg_advisory_xact_lock(hashtext(p_table_id), hashtext(p_date::text));
  perform pg_advisory_xact_lock(hashtext('smb-queue'), hashtext(p_date::text));
  if exists (
    select 1 from public.reservations r
    where r.table_id=p_table_id and r.service_date=p_date
      and r.status in ('pending','confirmed','checked_in')
      and r.start_at < v_end and r.end_at > p_start
  ) then raise exception 'โต๊ะนี้ถูกจองแล้ว กรุณาเลือกโต๊ะหรือเวลาใหม่'; end if;

  insert into public.customers(full_name,phone) values(trim(p_name),p_phone)
  returning id into v_customer_id;

  v_total := v_package.price * p_guest_count;
  v_deposit := v_total * 0.5;
  v_code := 'SMB-' || upper(substr(replace(gen_random_uuid()::text,'-',''),1,8));
  select 'Q' || lpad((count(*)+1)::text,3,'0') into v_queue
  from public.reservations where service_date=p_date;

  insert into public.reservations(
    reservation_code,queue_number,customer_id,package_id,table_id,guest_count,
    service_date,start_at,end_at,total_amount,deposit_amount,status,late_deadline
  ) values (
    v_code,v_queue,v_customer_id,p_package_id,p_table_id,p_guest_count,
    p_date,p_start,v_end,v_total,v_deposit,'pending',
    (p_date + p_start + interval '30 minutes') at time zone 'Asia/Bangkok'
  ) returning id into v_reservation_id;

  insert into public.payments(reservation_id,amount,transaction_reference,status)
  values(v_reservation_id,v_deposit,nullif(trim(coalesce(p_payment_ref,'')),''),'submitted');

  return jsonb_build_object('id',v_reservation_id,'reservation_code',v_code,'queue_number',v_queue,
    'table_id',p_table_id,'service_date',p_date,'start_at',p_start,'end_at',v_end,
    'total_amount',v_total,'deposit_amount',v_deposit,'status','pending');
end;
$$;

create or replace function public.smb_lookup_booking(p_code text, p_phone text)
returns jsonb
language sql
security definer
set search_path = public, pg_temp
as $$
  select jsonb_build_object(
    'reservation_code',r.reservation_code,'queue_number',r.queue_number,
    'customer_name',c.full_name,'phone',c.phone,'table_id',r.table_id,
    'service_date',r.service_date,'start_at',r.start_at,'end_at',r.end_at,
    'package_name',p.name,'guest_count',r.guest_count,'total_amount',r.total_amount,
    'deposit_amount',r.deposit_amount,'status',r.status
  )
  from public.reservations r
  join public.customers c on c.id=r.customer_id
  join public.packages p on p.id=r.package_id
  where upper(r.reservation_code)=upper(trim(p_code)) and c.phone=trim(p_phone)
  limit 1;
$$;

revoke all on function public.smb_available_tables(date,time) from public;
revoke all on function public.smb_create_booking(text,text,uuid,integer,date,time,text,text) from public;
revoke all on function public.smb_lookup_booking(text,text) from public;
grant execute on function public.smb_available_tables(date,time) to anon, authenticated;
grant execute on function public.smb_create_booking(text,text,uuid,integer,date,time,text,text) to anon, authenticated;
grant execute on function public.smb_lookup_booking(text,text) to anon, authenticated;

grant select on public.packages, public.restaurant_tables to anon, authenticated;
grant select on public.staff_profiles, public.customers, public.reservations, public.payments,
  public.table_sessions, public.queue_history to authenticated;
grant update(status) on public.reservations to authenticated;
grant update(status,verified_by,verified_at) on public.payments to authenticated;

-- Important: create staff accounts in Authentication first, then insert their UUID here.
-- Example:
-- insert into public.staff_profiles(id,full_name,role)
-- values ('AUTH-USER-UUID','ชื่อพนักงาน','admin');
