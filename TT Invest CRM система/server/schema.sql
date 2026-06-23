-- ════════════════════════════════════════════════════════════════
--  TT CITY CRM — схема общего сервера (PostgreSQL / Supabase)
--  Переводит CRM с localStorage на единую базу для всего отдела.
--  Запускать в Supabase → SQL Editor (или psql).
-- ════════════════════════════════════════════════════════════════

-- ── Расширения ──────────────────────────────────────────────────
create extension if not exists "uuid-ossp";

-- ── Роли пользователей ──────────────────────────────────────────
-- admin   — директор/владелец: всё
-- rop     — руководитель отдела продаж: всё по своему отделу
-- manager — менеджер: свои сделки + общий фонд (только чтение чужого)
-- lawyer  — юрист: договоры
-- finance — финансы: платежи
create type user_role as enum ('admin','rop','manager','lawyer','finance');

create table profiles (
  id          uuid primary key references auth.users(id) on delete cascade,
  full_name   text not null,
  role        user_role not null default 'manager',
  phone       text,
  active       boolean default true,
  created_at  timestamptz default now()
);

-- ── Дома / блоки ────────────────────────────────────────────────
create table blocks (
  id        text primary key,           -- '1','2'
  jk        text not null default 'TT CITY',
  floors    int  not null,
  per_floor int  not null
);

-- ── Квартиры (фонд) ─────────────────────────────────────────────
create table units (
  id         uuid primary key default uuid_generate_v4(),
  num        int  not null unique,        -- сквозной № квартиры
  block      text not null references blocks(id),
  floor      int  not null,
  pos        int  not null,
  rooms      int  not null,               -- 1/2/3
  area       numeric(6,2) not null,
  price_m2   bigint not null,
  total      bigint not null,
  orient     text,                         -- ЮВ, ЮЗ, В, З, Ю
  sun_hours  numeric(3,1),                 -- инсоляция, ч/день
  status     text not null default 'free', -- free|reserve|barter|sold
  -- защита от двойной продажи: кто и когда «держит» квартиру
  locked_by  uuid references profiles(id),
  locked_at  timestamptz,
  updated_at timestamptz default now()
);
create index on units(block);
create index on units(status);

-- ── Клиенты ─────────────────────────────────────────────────────
create table clients (
  id         uuid primary key default uuid_generate_v4(),
  full_name  text not null,
  phone      text,
  iin        text,                         -- ИИН (12 цифр) — перс. данные
  udv_no     text,
  udv_by     text,
  udv_date   date,
  address    text,
  source     text,                         -- Instagram, Krisha, агент…
  owner_id   uuid references profiles(id), -- ответственный менеджер
  created_at timestamptz default now()
);
create index on clients(phone);
create index on clients(owner_id);

-- ── Сделки (воронка) ────────────────────────────────────────────
create table deals (
  id         uuid primary key default uuid_generate_v4(),
  client_id  uuid references clients(id) on delete set null,
  unit_id    uuid references units(id) on delete set null,
  stage      text not null default 'Лид',  -- Лид|Показ|Бронь|ПДКП|Оплата|Закрыта
  source     text,
  total      bigint default 0,
  deposit    bigint default 0,
  owner_id   uuid references profiles(id),
  reserve_until timestamptz,               -- авто-сгорание брони
  created_at timestamptz default now(),
  updated_at timestamptz default now()
);
create index on deals(stage);
create index on deals(owner_id);

-- ── Договоры ────────────────────────────────────────────────────
-- type: pdkp | zadatok | parking | klad | komm | komm_rass | dop
create table contracts (
  id         uuid primary key default uuid_generate_v4(),
  number     text not null,
  type       text not null,
  deal_id    uuid references deals(id) on delete set null,
  unit_id    uuid references units(id) on delete set null,
  client_id  uuid references clients(id) on delete set null,
  total      bigint,
  fields     jsonb default '{}',           -- значения автозаполнения
  signed     boolean default false,
  signed_at  timestamptz,
  created_by uuid references profiles(id),
  created_at timestamptz default now()
);
create index on contracts(type);

-- ── График платежей (рассрочка 0% / 12 мес.) ────────────────────
create table payments (
  id         uuid primary key default uuid_generate_v4(),
  deal_id    uuid references deals(id) on delete cascade,
  due_date   date not null,
  amount     bigint not null,
  paid       boolean default false,
  paid_at    timestamptz,
  method     text                          -- Kaspi, перевод, касса
);
create index on payments(deal_id);

-- ── Журнал действий (неизменяемый аудит) ────────────────────────
create table audit_log (
  id         bigserial primary key,
  user_id    uuid references profiles(id),
  user_name  text,
  action     text not null,
  entity     text,
  entity_id  uuid,
  at         timestamptz default now()
);
create index on audit_log(at desc);

-- ════════════════════════════════════════════════════════════════
--  RLS — Row Level Security (кто что видит)
-- ════════════════════════════════════════════════════════════════
alter table units     enable row level security;
alter table clients   enable row level security;
alter table deals     enable row level security;
alter table contracts enable row level security;
alter table payments  enable row level security;
alter table audit_log enable row level security;

create or replace function my_role() returns user_role language sql stable as $$
  select role from profiles where id = auth.uid()
$$;

-- Фонд квартир виден всем сотрудникам (общая шахматка)
create policy units_read on units for select using (auth.uid() is not null);
create policy units_write on units for update using (my_role() in ('admin','rop','manager'));

-- Клиентов и сделки менеджер видит свои; РОП/админ — все
create policy clients_read on clients for select
  using (my_role() in ('admin','rop','lawyer','finance') or owner_id = auth.uid());
create policy clients_write on clients for all
  using (my_role() in ('admin','rop') or owner_id = auth.uid());

create policy deals_read on deals for select
  using (my_role() in ('admin','rop','lawyer','finance') or owner_id = auth.uid());
create policy deals_write on deals for all
  using (my_role() in ('admin','rop') or owner_id = auth.uid());

create policy contracts_rw on contracts for all using (auth.uid() is not null);
create policy payments_rw  on payments  for all using (auth.uid() is not null);
create policy audit_read   on audit_log for select using (my_role() in ('admin','rop'));
create policy audit_insert on audit_log for insert with check (auth.uid() is not null);

-- ════════════════════════════════════════════════════════════════
--  Realtime — мгновенная синхронизация шахматки у всех менеджеров
-- ════════════════════════════════════════════════════════════════
alter publication supabase_realtime add table units, deals, contracts;

-- ── Защита от двойной продажи ───────────────────────────────────
-- Нельзя продать/забронировать уже занятую квартиру.
create or replace function guard_unit_status() returns trigger language plpgsql as $$
begin
  if (old.status in ('sold','barter')) and (new.status in ('reserve','sold','barter'))
     and old.status <> new.status then
    raise exception 'Квартира % уже реализована (%).', old.num, old.status;
  end if;
  new.updated_at = now();
  return new;
end $$;
create trigger trg_guard_unit before update on units
  for each row execute function guard_unit_status();
