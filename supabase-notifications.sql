-- SMB SHABU notification + automatic queue expiry migration
-- Run this AFTER supabase-schema.sql and supabase-setup.sql in Supabase SQL Editor.
alter table public.reservations
  add column if not exists checked_in_at timestamptz;

-- Replace lookup RPC to return check-in timestamp for the customer's 2-hour timer.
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
    'deposit_amount',r.deposit_amount,'status',r.status,'checked_in_at',r.checked_in_at
  )
  from public.reservations r
  join public.customers c on c.id=r.customer_id
  join public.packages p on p.id=r.package_id
  where upper(r.reservation_code)=upper(trim(p_code)) and c.phone=trim(p_phone)
  limit 1;
$$;

-- Staff-only check-in: timestamp is recorded and a 2-hour table session starts.
create or replace function public.smb_staff_checkin(p_reservation_id uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare v_res public.reservations%rowtype;
begin
  if not public.smb_is_staff() then raise exception 'ไม่มีสิทธิ์พนักงาน'; end if;
  select * into v_res from public.reservations
   where id=p_reservation_id for update;
  if not found then raise exception 'ไม่พบรายการจอง'; end if;
  if v_res.status <> 'confirmed' then raise exception 'รายการนี้ยังไม่พร้อมเช็กอิน'; end if;
  if now() > ((v_res.service_date + v_res.start_at) at time zone 'Asia/Bangkok') + interval '30 minutes'
    then raise exception 'เกินเวลาเช็กอิน 30 นาทีแล้ว'; end if;

  update public.reservations
    set status='checked_in', checked_in_at=now()
    where id=p_reservation_id;

  insert into public.table_sessions(reservation_id,table_id,started_at,expected_end_at,status)
  values(p_reservation_id,v_res.table_id,now(),now()+interval '2 hours','active');
  insert into public.queue_history(reservation_id,action,note,changed_by)
  values(p_reservation_id,'checked_in','ลูกค้าเช็กอิน เริ่มใช้โต๊ะ 2 ชั่วโมง',auth.uid());
end;
$$;

revoke all on function public.smb_staff_checkin(uuid) from public;
grant execute on function public.smb_staff_checkin(uuid) to authenticated;

-- Server-side scheduler: no-show after 30 minutes, and finish sessions after 2 hours.
create or replace function public.smb_process_queue_deadlines()
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  update public.reservations
     set status='no_show'
   where status='confirmed'
     and now() > ((service_date + start_at) at time zone 'Asia/Bangkok') + interval '30 minutes';

  update public.table_sessions
     set status='completed', actual_end_at=coalesce(actual_end_at,expected_end_at)
   where status='active' and now() >= expected_end_at;

  update public.reservations r
     set status='completed'
   where r.status='checked_in'
     and r.checked_in_at <= now() - interval '2 hours';
end;
$$;
revoke all on function public.smb_process_queue_deadlines() from public, anon, authenticated;

-- Supabase supports pg_cron. If pg_cron is not enabled, enable it under Database > Extensions,
-- then run the cron.schedule statement below.
create extension if not exists pg_cron;
select cron.unschedule('smb-queue-deadlines')
where exists (select 1 from cron.job where jobname='smb-queue-deadlines');
select cron.schedule(
  'smb-queue-deadlines',
  '* * * * *',
  $$select public.smb_process_queue_deadlines();$$
);
