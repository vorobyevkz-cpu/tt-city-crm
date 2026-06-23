/* ════════════════════════════════════════════════════════════════
   TT CITY CRM — общий сервер (один файл, без зависимостей кроме express)
   Хранит всю базу CRM как один JSON и раздаёт её всем менеджерам.
   Запуск:
     npm init -y && npm i express
     API_TOKEN=ваш-секрет node crm-server.js
   Поставьте перед ним Caddy/Nginx с HTTPS на crm.ваш-домен.kz
   В CRM: Настройки → Общий сервер → адрес + токен.
════════════════════════════════════════════════════════════════ */
const express = require('express');
const fs = require('fs');

const PORT      = process.env.PORT || 4000;
const API_TOKEN = process.env.API_TOKEN || 'ПОМЕНЯЙТЕ_МЕНЯ';
const FILE      = process.env.DB_FILE || 'crm-db.json';

// текущее состояние базы: { v: <timestamp>, data: {...вся база CRM...} }
let store = { v: 0, data: null };
try { if (fs.existsSync(FILE)) store = JSON.parse(fs.readFileSync(FILE, 'utf8')); } catch (e) {}

// атомарная запись на диск + авто-бэкап раз в час
function persist() {
  try { fs.writeFileSync(FILE + '.tmp', JSON.stringify(store)); fs.renameSync(FILE + '.tmp', FILE); } catch (e) { console.error('save error', e); }
}
setInterval(() => {
  try {
    const stamp = new Date().toISOString().slice(0, 13).replace(/[:T]/g, '-');
    if (store.data) fs.writeFileSync('backup-' + stamp + '.json', JSON.stringify(store));
  } catch (e) {}
}, 3600 * 1000);

const app = express();
app.use(express.json({ limit: '25mb' }));

// CORS + проверка токена
app.use((req, res, next) => {
  res.header('Access-Control-Allow-Origin', '*');
  res.header('Access-Control-Allow-Headers', 'Content-Type, X-Token');
  res.header('Access-Control-Allow-Methods', 'GET, PUT, OPTIONS');
  if (req.method === 'OPTIONS') return res.end();
  if (req.headers['x-token'] !== API_TOKEN) return res.status(401).json({ error: 'bad token' });
  next();
});

// отдать всю базу
app.get('/db', (_, res) => res.json(store));

// принять обновлённую базу (last-write-wins по версии v)
app.put('/db', (req, res) => {
  const { v, data } = req.body || {};
  if (!data || !data.units) return res.status(400).json({ error: 'no data' });
  if ((v || 0) >= (store.v || 0)) {           // принимаем только более свежую версию
    store = { v: v || Date.now(), data };
    persist();
  }
  res.json({ ok: true, v: store.v });
});

app.get('/health', (_, res) => res.json({ ok: true, v: store.v, hasData: !!store.data }));

app.listen(PORT, () => console.log('TT CITY CRM server → :' + PORT + '  (db: ' + FILE + ')'));
