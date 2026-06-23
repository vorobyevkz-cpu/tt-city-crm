# TT CITY CRM — приглашения сотрудников по почте

В CRM (раздел **Команда**) администратор создаёт сотрудника: имя, e-mail, роль.
Система генерирует логин и пароль. Сотрудник входит под своими данными и видит
только разделы своей роли (менеджер / руководитель / бухгалтер / админ).

## Как сейчас (без сервера)
Кнопка ✉ у сотрудника открывает готовое письмо в вашей почтовой программе
(через `mailto:`) с логином, паролем и ссылкой для входа — вы просто жмёте
«Отправить». Кнопка «копировать» кладёт данные в буфер, чтобы отправить любым
способом (WhatsApp, Telegram). Это работает уже сейчас, без настройки.

## Как сделать авто-отправку с сервера (по-настоящему)
Когда CRM подключена к общему серверу, письма можно слать автоматически.

### Вариант 1 — свой SMTP (Nodemailer)
```js
// invite-mailer.js  — npm i nodemailer express
const nodemailer = require('nodemailer');
const express = require('express');

const tx = nodemailer.createTransport({
  host: 'smtp.yandex.kz',        // или smtp.gmail.com, mail.kz и т.д.
  port: 465, secure: true,
  auth: { user: process.env.SMTP_USER, pass: process.env.SMTP_PASS },
});

const app = express(); app.use(express.json());
app.post('/invite', async (req, res) => {
  const { name, email, login, password, role, link } = req.body;
  await tx.sendMail({
    from: '"TT CITY CRM" <' + process.env.SMTP_USER + '>',
    to: email,
    subject: 'Приглашение в TT CITY CRM',
    html: `<p>Здравствуйте, ${name}!</p>
      <p>Вас пригласили в CRM TT CITY.</p>
      <p><b>Логин:</b> ${login}<br><b>Пароль:</b> ${password}<br>
      <b>Роль:</b> ${role}</p>
      <p><a href="${link}">Войти в систему</a></p>
      <p>После первого входа смените пароль в настройках.</p>`,
  });
  res.json({ ok: true });
});
app.listen(3002, () => console.log('invite-mailer → :3002'));
```
Запуск: `SMTP_USER=... SMTP_PASS=... node invite-mailer.js`.
В CRM (метод `sendInvite`) вместо `mailto:` дёргать `POST /invite`.

### Вариант 2 — внешний сервис (бесплатные лимиты)
- **Resend** / **Brevo (Sendinblue)** / **Mailgun** — у всех есть бесплатный тариф
  и простой REST API. Запрос из серверного кода (не из браузера — там ключ нельзя).

## Безопасность (когда переедете на сервер)
- Пароли хранить хешем (bcrypt), а не в открытом виде.
- Вход — по e-mail + пароль, сессии с токеном (JWT).
- Роли проверять на сервере (а не только в интерфейсе) через RLS — см. `server/schema.sql`.
- Сброс пароля — по ссылке с одноразовым токеном (поле `token` уже генерируется).

Всё это поверх схемы из `server/schema.sql` (таблица `profiles` с ролями уже есть).
