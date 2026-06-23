# TT CITY — свой WhatsApp-шлюз (Baileys)

Свой сервер, который связывает WhatsApp с CRM. **Без платного Meta API и без помесячной платы** — работает через протокол WhatsApp Web. Платите только за VPS, где он крутится.

```
WhatsApp (телефон-номер компании)
        │  (WebSocket, протокол WhatsApp Web)
   ┌────▼─────────────┐
   │  Baileys-шлюз     │  ← этот сервер
   │  (Node.js)        │
   └────┬─────────┬────┘
   webhook│        │REST /send
        ▼        ▼
   CRM (входящие)  CRM (исходящие)
```

## Что делает
- **Входящие** сообщения → шлёт webhook'ом в CRM (создаётся/обновляется чат, при первом сообщении — лид).
- **Исходящие**: CRM зовёт `POST /send` → шлюз отправляет в WhatsApp.
- Сессия хранится на диске — авторизация по QR один раз.

## Запуск (5 минут на любом VPS)

```bash
mkdir tt-wa && cd tt-wa
npm init -y
npm i @whiskeysockets/baileys @hapi/boom express pino qrcode-terminal
node gateway.js          # покажет QR в терминале — отсканировать камерой WhatsApp
```

`gateway.js` — самодостаточный шлюз, к которому CRM подключается напрямую
(эндпоинты `/status`, `/chats`, `/send`; история хранится в файле):

```js
const { default: makeWASocket, useMultiFileAuthState, DisconnectReason } = require('@whiskeysockets/baileys');
const { Boom } = require('@hapi/boom');
const express = require('express');
const QRCode = require('qrcode');         // npm i qrcode  (рендерит QR в data-URL)
const fs = require('fs');

const API_TOKEN = process.env.API_TOKEN || 'ПОМЕНЯЙТЕ_МЕНЯ';
const STORE = 'chats.json';

let sock, qrDataUrl = '', connected = false;
const chats = fs.existsSync(STORE) ? JSON.parse(fs.readFileSync(STORE)) : {}; // phone -> {name,msgs[]}
const persist = () => fs.writeFileSync(STORE, JSON.stringify(chats));
function add(phone, name, from, text, t) {
  if (!chats[phone]) chats[phone] = { name: name || phone, msgs: [] };
  if (name) chats[phone].name = name;
  chats[phone].msgs.push({ from, text, t: t || Date.now() });
  persist();
}

async function start() {
  const { state, saveCreds } = await useMultiFileAuthState('auth');
  sock = makeWASocket({ auth: state });
  sock.ev.on('creds.update', saveCreds);

  sock.ev.on('connection.update', async (u) => {
    if (u.qr) qrDataUrl = await QRCode.toDataURL(u.qr);   // QR как картинка для CRM
    if (u.connection === 'open')  { connected = true;  qrDataUrl = ''; }
    if (u.connection === 'close') {
      connected = false;
      const reconnect = new Boom(u.lastDisconnect?.error)?.output?.statusCode !== DisconnectReason.loggedOut;
      if (reconnect) start();
    }
  });

  // ВХОДЯЩИЕ — пишем в историю; CRM сама заберёт через /chats
  sock.ev.on('messages.upsert', ({ messages }) => {
    for (const m of messages) {
      if (m.key.fromMe || !m.message) continue;
      const phone = '+' + (m.key.remoteJid || '').split('@')[0];
      const text  = m.message.conversation || m.message.extendedTextMessage?.text || '';
      add(phone, m.pushName, 'in', text, (m.messageTimestamp || Date.now()/1000) * 1000);
    }
  });
}
start();

const app = express();
app.use(express.json());
// CORS — чтобы CRM (другой домен) могла обращаться к шлюзу
app.use((req, res, next) => {
  res.header('Access-Control-Allow-Origin', '*');
  res.header('Access-Control-Allow-Headers', 'Content-Type, X-Token');
  if (req.method === 'OPTIONS') return res.end();
  if (req.headers['x-token'] !== API_TOKEN) return res.status(401).end();
  next();
});

app.get('/status', (_, res) => res.json({ connected, qr: qrDataUrl }));   // статус + QR
app.get('/chats',  (_, res) => res.json(                                  // вся история для инбокса
  Object.entries(chats).map(([phone, c]) => ({ phone, name: c.name, msgs: c.msgs }))
));
app.post('/send', async (req, res) => {                                   // отправка из CRM
  const { phone, text } = req.body;
  const jid = phone.replace(/\D/g, '') + '@s.whatsapp.net';
  try { await sock.sendMessage(jid, { text }); add(phone, null, 'out', text); res.json({ ok: true }); }
  catch (e) { res.status(500).json({ ok: false, error: String(e) }); }
});
app.listen(3001, () => console.log('WA gateway → :3001'));
```

Запуск: `npm i @whiskeysockets/baileys @hapi/boom express qrcode` → `node gateway.js`.
Поставьте перед ним Caddy/Nginx с HTTPS на `wa.ваш-домен.kz`.

## Подключение к CRM (без программирования)
Откройте CRM → **WhatsApp → ⚙ (Настройки шлюза)** → впишите адрес
`https://wa.ваш-домен.kz` и токен → **Сохранить и подключить**.
CRM сама опросит `/status`, покажет QR для привязки номера, а после подключения
начнёт каждые 5 секунд подтягивать переписку (`/chats`) и отправлять через `/send`.
Пока адрес пустой — работает демо-режим (сообщения локальные).

## Защита номера от бана (важно!)
Путь неофициальный, поэтому:
- человеческий ритм: пауза 3–8 сек между сообщениями, не слать пачками;
- не рассылать холодную базу с нового номера — сначала «прогреть»;
- лимит рассылки в день; отвечать только тем, кто написал сам;
- завести отдельный номер под рассылки, отдельный — под личную переписку менеджеров.

## Несколько менеджеров / номеров
`Evolution API` (open-source, REST + дашборд + мульти-сессии) — если нужно несколько
номеров и готовая панель. Тот же Baileys внутри, но с управлением «из коробки».
Разворачивается через Docker одной командой.
