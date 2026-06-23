# TT CITY CRM — переход на общий сервер

Сейчас CRM хранит данные в браузере менеджера (localStorage) и синхронизируется
между вкладками/окнами на одном устройстве в реальном времени (BroadcastChannel).

Чтобы весь отдел работал в **одной базе** с любых устройств — подключите общий сервер.

---

## Вариант 0 — Готовый сервер за 5 минут (рекомендую для старта)

В проекте есть **`crm-server.js`** — общий сервер CRM одним файлом (Express + JSON,
авто-бэкапы раз в час, токен-доступ, CORS). Ничего переписывать в CRM не нужно.

```bash
# на вашем VPS:
npm init -y && npm i express
API_TOKEN=придумайте-секрет node crm-server.js      # слушает :4000
```
Поставьте перед ним Caddy/Nginx с HTTPS на `crm.ваш-домен.kz` (для постоянной работы — pm2/systemd).

Затем в CRM: **Настройки → Общий сервер** → впишите адрес `https://crm.ваш-домен.kz`
и тот же токен → **Подключить**. Первая база зальётся на сервер автоматически, после
чего менеджеры, руководитель и бухгалтер с разных компьютеров работают синхронно
(CRM сама шлёт изменения и подтягивает чужие каждые 5 секунд). Пусто — работает
локально, как раньше. Так вы запускаетесь сегодня, без БД и DevOps.

> Модель простая и надёжная: вся база — один JSON, выигрывает последнее сохранение.
> Для команды до ~15 человек этого достаточно. Когда понадобится тонкий мультидоступ
> по строкам и RLS — переходите на Вариант A (Supabase) ниже.

---

## Вариант A — Supabase (когда нужен «взрослый» бэкенд, 1 день работы)

1. Создать проект на supabase.com (регион — ближайший, напр. Frankfurt).
2. **SQL Editor → New query** → вставить `server/schema.sql` → Run.
   Создаст таблицы: `units, clients, deals, contracts, payments, audit_log,
   profiles, blocks`, роли, RLS, realtime и триггер защиты от двойной продажи.
3. **Authentication → Providers**: включить Email (или телефон) для входа
   менеджеров. Завести аккаунты, в таблице `profiles` проставить роль
   (`admin / rop / manager / lawyer / finance`).
4. **Залить фонд квартир**: экспортировать текущую базу из CRM
   (Настройки → Экспорт базы JSON) и импортировать в `units` (скрипт миграции
   ниже) — либо загрузить шахматку из Excel.
5. В CRM подключить адаптер (см. «Слой данных»).

### Слой данных — что менять в коде CRM
Вся работа с данными в `TT CITY CRM.dc.html` идёт через 3 метода логики:
`load()`, `save()`, `persist()`. Сейчас они читают/пишут `localStorage`.
Достаточно заменить их на вызовы Supabase — остальной код не трогаем:

```js
// было: localStorage
load(){ /* localStorage.getItem */ }

// стало: Supabase (псевдокод)
async load(){
  const { data: units }     = await sb.from('units').select('*');
  const { data: clients }   = await sb.from('clients').select('*');
  const { data: deals }     = await sb.from('deals').select('*');
  const { data: contracts } = await sb.from('contracts').select('*');
  this.db = { units, clients, deals, contracts };
  this.forceUpdate();
}

// realtime: подписка вместо BroadcastChannel
sb.channel('crm')
  .on('postgres_changes', { event:'*', schema:'public', table:'units' },
      () => this.load())          // у всех менеджеров шахматка обновляется сама
  .subscribe();
```

Запись (`setUnitStatus`, `saveDealForm`, …) → `await sb.from('...').update(...)`.
Триггер `guard_unit_status` на сервере не даст продать занятую квартиру, даже
если два менеджера нажали одновременно — конец «двойным продажам».

---

## Вариант B — свой сервер (закрытый контур)

Если данные должны жить только внутри компании:
- **PocketBase** — один бинарник (Go), та же модель: Auth + БД + Realtime + файлы.
  Развернуть на VPS/мини-сервере в офисе, доступ по VPN.
- Или **Postgres + PostgREST** + свой логин-слой.
- Бэкапы: `pg_dump` по cron + копия в облако.

---

## Миграция текущих данных (JSON → сервер)

```js
// node-скрипт: берём бэкап из CRM (Настройки → Экспорт) и заливаем в Supabase
import { createClient } from '@supabase/supabase-js';
import fs from 'fs';
const sb = createClient(URL, SERVICE_KEY);
const db = JSON.parse(fs.readFileSync('ttcity-crm-backup.json','utf8'));
await sb.from('blocks').upsert([
  { id:'1', floors:19, per_floor:8 },
  { id:'2', floors:19, per_floor:9 },
]);
await sb.from('units').upsert(db.units.map(u => ({
  num:u.num, block:u.block, floor:u.floor, pos:u.pos, rooms:u.rooms,
  area:u.area, price_m2:u.priceM2, total:u.total,
  orient:u.orient, sun_hours:u.sun, status:u.status,
})));
// clients, deals, contracts — аналогично
```

---

## Что это даёт (закрывает риски из аудита)
- **Единая база** — конец «у каждого своя версия в браузере».
- **Вход с ролями + RLS** — менеджер видит своё, РОП/директор — всё.
- **Realtime-шахматка** — статус меняется у всех мгновенно.
- **Защита от двойной продажи** — на уровне БД (триггер).
- **Авто-бэкапы** — Supabase делает их сам (Pro-план — Point-in-Time Recovery).
- **Журнал действий** — `audit_log`, неизменяемый.

## Следующие интеграции (по списку 100 бустов)
WhatsApp Business · телефония (OnlinePBX/Sipuni) · Kaspi QR · Krisha/Instagram
лиды · ЭЦП (NCALayer) · 1С — все через серверные webhook'и и n8n.
