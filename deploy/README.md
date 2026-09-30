# Deploying PhoneMail on the Raspberry Pi

This build **replaces** the live build at phonemail.net. Until the switch it's installed on the Pi
under its own name (`phonemail-next`), ports and data folder, reachable only over Tailscale, so the
live site keeps working while this one is checked on the real hardware. The switch (step 5) comes
once outside mail (Postfix) is done and the live accounts and Twilio settings are moved over.
Nothing here touches the live build until then.

| File | What it is |
|---|---|
| `push.sh` | Run on this PC: packs the source (no secrets, no `node_modules`), copies it to the Pi, runs `install.sh` there |
| `install.sh` | Run on the Pi: first time makes `.env` with new secrets; after that backs up, rebuilds, restarts, waits until healthy |
| `env.pi.example` | The Pi's `.env`: project name, data folder, ports that avoid the live build, production settings |
| `docker-compose.pi.yml` | Puts the database, attachments and pictures in `DATA_DIR` on the NVMe drive |
| `nginx-phonemail.conf` | The host nginx site (https) for phonemail.net and mail.phonemail.net, used at the switch |
| `inspect-live.sh` | Run on this PC: reads the live build's setup (settings with secrets masked, Postfix, OpenDKIM, DNS, nginx) into `deploy/live-config/` |
| `import-live-settings.sh` | Run on the Pi at the switch: copies the live build's Twilio and mail-relay values into `.env` (secrets stay on the Pi) |

## 1. Let this PC log in to the Pi (once)

This PC has a key (`~/.ssh/id_ed25519`). Add it to the Pi, typing the Pi password once:

```bash
cat ~/.ssh/id_ed25519.pub | ssh jaiaditya@100.93.52.114 "mkdir -p ~/.ssh && chmod 700 ~/.ssh && cat >> ~/.ssh/authorized_keys"
ssh jaiaditya@100.93.52.114 'echo ok'      # now works without a password
```

## 2. Look before installing

`bash deploy/inspect-live.sh` records how the live build is set up (read-only; secrets masked). By hand:

```bash
ssh jaiaditya@100.93.52.114
docker ps --format 'table {{.Names}}\t{{.Ports}}'   # what runs now (the live build)
sudo ss -ltnp                                        # ports in use: .env's ports must be free
df -h /srv/data                                      # the NVMe drive has room
nginx -v; ls /etc/nginx/sites-enabled                # how the live site is served
```

## 3. Install

```bash
bash deploy/push.sh            # first run: stops after writing .env on the Pi
ssh jaiaditya@100.93.52.114 'nano /srv/phonemail-next/.env'
bash deploy/push.sh            # builds and starts (first build on the Pi: a few minutes)
```

The `.env` it starts with is for checking it before the switch: only reachable over Tailscale, at
http://100.93.52.114:8094 from any device on the tailnet, with sign-in codes shown in the api's log
(`docker compose logs api` on the Pi) instead of texted.

Updating later is the same `bash deploy/push.sh`: it backs up first, then rebuilds.

## 4. Nightly backups

`crontab -e` on the Pi (03:15 every night; keeps 14 days; on the SD card, away from the NVMe data):

```
15 3 * * * cd /srv/phonemail-next && BACKUP_DIR=$HOME/phonemail-backups bash scripts/backup.sh >> $HOME/phonemail-backup.log 2>&1
```

Restore: `bash scripts/restore.sh ~/phonemail-backups/<date>`. Copy backups off the Pi now and then too.

## 5. The switch-over

This build speaks to Postfix exactly as the live build does (incoming on `127.0.0.1:2525`, outgoing to
Postfix from the `172.28.0.0/16` Docker network, which Postfix already trusts and DKIM-signs for), so
Postfix, OpenDKIM and DNS stay as they are.

1. Back up the live build, then take it down (it holds port 2525 and the 172.28.0.0/16 network; its
   data stays in its folders under /srv/data/phonemail): `cd /srv/data/phonemail/src && docker compose down`.
   Not `down -v`. Postfix's own mailboxes (Dovecot), postsrsd and Roundcube are separate and keep running.
2. `bash deploy/import-live-settings.sh /srv/data/phonemail/src`: copies the Twilio values (from
   /etc/phonemail/twilio.env), `SMTP_RELAY`, `SMTP_HOSTNAME`, `MAIL_LEGACY_DOMAINS` and `RESERVED_ALIASES`.
3. `.env`: `AUTH_MODE=auto`, `WEB_BIND=127.0.0.1`, `COOKIE_SECURE=true`, `TRUST_PROXY=true`,
   `PUBLIC_BASE_URL=https://mail.phonemail.net`, `SMTP_PORT=2525`, `DOCKER_SUBNET=172.28.0.0/16`;
   then `docker compose down && bash deploy/install.sh` (the network is recreated on the new range).
4. (No account import: decided 30 Sep, people sign up again.)
5. nginx: this site replaces the live build's mail.phonemail.net site (same certificate and webmail):
   ```bash
   sudo cp /etc/nginx/sites-available/mail.phonemail.net /etc/nginx/sites-available/mail.phonemail.net.live-build
   sudo cp deploy/nginx-phonemail.conf /etc/nginx/sites-available/mail.phonemail.net
   sudo nginx -t && sudo systemctl reload nginx
   ```
6. Point Twilio's voice and SMS webhooks at `https://mail.phonemail.net/twilio/voice` and `/twilio/sms`.
7. Send a test email from Gmail to a PhoneMail number and answer it (both directions through Postfix).
8. Keep the live build's folder for a week. Switching back: `docker compose down` here, restore
   `mail.phonemail.net.live-build`, `docker compose up -d` in /srv/data/phonemail/src, reload nginx.

## Status

Switched on 30 Sep 2026: this build serves https://mail.phonemail.net from /srv/phonemail-next. The old build
is retired to /srv/data/phonemail-retired-20260930 (nothing of it runs; see README.txt there);
full.phonemail.net and mail.jaiaditya.org redirect to mail.phonemail.net; jaiaditya.org's note form is paused
(`return 503`) until that site is tidied. Checked after the switch: Twilio webhooks (signed call → menu, forged
→ 403), Postfix in (new and old domain) and out (to the Dovecot mailbox), unknown numbers refused (550).
