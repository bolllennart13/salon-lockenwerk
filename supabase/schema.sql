-- Salon Lockenwerk – Datenbank-Schema für Supabase
-- Kunden sind anonym: Sie sehen nur, WELCHE Zeiten belegt sind (über taken_slots),
-- nie Namen oder Telefonnummern. Lesen, Absagen nur für Konten in salon_admins.

create extension if not exists pgcrypto;

-- Leistungen ---------------------------------------------------------------
create table if not exists public.services (
  id        text primary key,
  name      text not null,
  price_eur integer not null,
  minutes   integer not null check (minutes > 0 and minutes % 30 = 0),
  sort      integer not null default 0
);

insert into public.services (id, name, price_eur, minutes, sort) values
  ('damen',  'Damenhaarschnitt', 45, 60, 1),
  ('herren', 'Herrenhaarschnitt', 25, 30, 2),
  ('bart',   'Bart trimmen',      15, 30, 3),
  ('faerben', 'Färben',           60, 90, 4)
on conflict (id) do update
  set name = excluded.name, price_eur = excluded.price_eur,
      minutes = excluded.minutes, sort = excluded.sort;

-- Termine (mit persönlichen Daten) -----------------------------------------
create table if not exists public.bookings (
  id         uuid primary key default gen_random_uuid(),
  service_id text not null references public.services(id),
  day        date not null,
  start_time time not null,
  name       text not null,
  phone      text not null,
  created_at timestamptz not null default now()
);

-- Belegte 30-Minuten-Blöcke: der Primärschlüssel verhindert Doppelbuchungen,
-- auch wenn zwei Handys gleichzeitig buchen.
create table if not exists public.booking_slots (
  day        date not null,
  slot       time not null,
  booking_id uuid not null references public.bookings(id) on delete cascade,
  primary key (day, slot)
);

-- Wer im Salon die Übersicht sehen darf ------------------------------------
create table if not exists public.salon_admins (
  user_id uuid primary key references auth.users(id) on delete cascade
);

-- Row Level Security: ohne Policy kommt niemand direkt an die Daten.
alter table public.services      enable row level security;
alter table public.bookings      enable row level security;
alter table public.booking_slots enable row level security;
alter table public.salon_admins  enable row level security;

revoke all on public.services, public.bookings, public.booking_slots, public.salon_admins
  from anon, authenticated;
grant select on public.services to anon, authenticated;
grant select on public.bookings to authenticated;

create or replace function public.is_salon_admin()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.salon_admins where user_id = auth.uid());
$$;

drop policy if exists services_read on public.services;
create policy services_read on public.services for select using (true);

drop policy if exists bookings_admin_read on public.bookings;
create policy bookings_admin_read on public.bookings for select
  to authenticated using (public.is_salon_admin());

-- Für Kunden: nur belegte Zeiten, ohne jede persönliche Angabe ----------------
create or replace function public.taken_slots(p_from date, p_to date)
returns table (day date, slot time)
language sql stable security definer set search_path = public as $$
  select s.day, s.slot from public.booking_slots s
  where s.day between p_from and least(p_to, p_from + 20)
  order by 1, 2;
$$;

-- Buchen ----------------------------------------------------------------------
create or replace function public.book_appointment(
  p_service text, p_day date, p_time time, p_name text, p_phone text)
returns json
language plpgsql security definer set search_path = public as $$
declare
  v_svc   public.services;
  v_now   timestamp := (now() at time zone 'Europe/Berlin');
  v_today date := v_now::date;
  v_name  text := btrim(coalesce(p_name, ''));
  v_phone text := btrim(coalesce(p_phone, ''));
  v_id    uuid;
  v_t     time;
begin
  select * into v_svc from public.services where id = p_service;
  if not found then raise exception 'invalid_service'; end if;

  if p_day < v_today or p_day > v_today + 13 then raise exception 'invalid_day'; end if;
  if extract(isodow from p_day) not between 2 and 6 then raise exception 'closed'; end if;
  if extract(second from p_time) <> 0 or extract(minute from p_time) not in (0, 30)
     or p_time < time '09:00'
     or p_time + make_interval(mins => v_svc.minutes) > time '18:00'
     or p_time + make_interval(mins => v_svc.minutes) <= p_time then
    raise exception 'invalid_time';
  end if;
  -- Mittagspause 13–14 Uhr: kein Termin darf hineinreichen
  if p_time < time '14:00' and p_time + make_interval(mins => v_svc.minutes) > time '13:00' then
    raise exception 'lunch';
  end if;
  if p_day + p_time <= v_now then raise exception 'past'; end if;

  if char_length(v_name) < 2 or char_length(v_name) > 80 then raise exception 'invalid_name'; end if;
  if v_phone !~ '^\+?[0-9 ()/-]{6,25}$'
     or char_length(regexp_replace(v_phone, '[^0-9]', '', 'g')) < 6 then
    raise exception 'invalid_phone';
  end if;

  insert into public.bookings (service_id, day, start_time, name, phone)
  values (v_svc.id, p_day, p_time, v_name, v_phone)
  returning id into v_id;

  v_t := p_time;
  while v_t < p_time + make_interval(mins => v_svc.minutes) loop
    begin
      insert into public.booking_slots (day, slot, booking_id) values (p_day, v_t, v_id);
    exception when unique_violation then
      raise exception 'slot_taken';  -- bricht die ganze Buchung ab
    end;
    v_t := v_t + interval '30 minutes';
  end loop;

  return json_build_object('id', v_id, 'service', v_svc.name, 'price_eur', v_svc.price_eur,
                           'minutes', v_svc.minutes, 'day', p_day, 'time', to_char(p_time, 'HH24:MI'));
end;
$$;

-- Absagen (nur Salon) ---------------------------------------------------------
create or replace function public.cancel_appointment(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_salon_admin() then raise exception 'not_allowed'; end if;
  delete from public.bookings where id = p_id;
end;
$$;

revoke all on function public.taken_slots(date, date)                         from public;
revoke all on function public.book_appointment(text, date, time, text, text)  from public;
revoke all on function public.cancel_appointment(uuid)                        from public;
revoke all on function public.is_salon_admin()                                from public;
grant execute on function public.taken_slots(date, date)                        to anon, authenticated;
grant execute on function public.book_appointment(text, date, time, text, text) to anon, authenticated;
grant execute on function public.cancel_appointment(uuid)                       to authenticated;
grant execute on function public.is_salon_admin()                               to authenticated;
