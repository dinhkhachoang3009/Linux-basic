# W18: Centralized Logging & Full Monitoring Capstone (21-25.12)

Adds **Promtail + Grafana Loki** to the existing monitoring cluster (W14/W15/W17) — metrics and logs live on one dashboard, and clearly formatted alerts go straight to Telegram.

## Requirements

- Centralized log collection: Promtail tails `/var/log/syslog`, `/var/log/auth.log`, `/var/log/nginx/access.log` → pushes them to Loki, queried and viewed in Grafana with **LogQL**.
- One main dashboard: cluster resource overview, servers switched via a **dropdown menu**, and a live log window from Loki right below the CPU/RAM graphs.
- Alerts to Telegram: **CPU > 80%** (firing after 3 minutes), **root disk > 85% used**, **Nginx down** — message format: server name, IP, severity (Warning/Critical), start time.

## Folder structure

```
Report/W18: 21-25.12/
├── README.md
├── systemd/
│   ├── promtail.service              → vm2 + vm3 (promtail runs as a service)
│   └── node_exporter-vm2.service     → vm2 (adds --collector.systemd for the Nginx alert)
├── monitoring-lab/                   → copy into /home/ubuntu/monitoring-lab on vm1
│   ├── docker-compose.yml            ← prometheus + alertmanager + grafana + loki + promtail(vm1) + cadvisor
│   ├── loki/loki-config.yml
│   ├── prometheus/prometheus.yml     ← 3 targets with a `host` label + rule_files + alerting
│   ├── prometheus/w18_alert_rules.yml
│   ├── alertmanager/alertmanager.yml
│   ├── alertmanager/templates/telegram.tmpl
│   └── promtail/promtail-vm1.yml
├── promtail/
│   ├── promtail-vm2.yml              → /etc/promtail/config.yml on vm2
│   └── promtail-vm3.yml              → /etc/promtail/config.yml on vm3
└── grafana/
    └── w18-cluster-dashboard.json    ← import into Grafana (pick datasources on import)
```

## VM info

| VM | Role in the monitoring system | Private IP |
|---|---|---|
| vm1 | **Monitoring center**: Prometheus :9090, Alertmanager :9093, Grafana :3000, Loki :3100 + promtail (container) tailing vm1's own logs | `10.0.0.97` |
| vm2 | **Gateway/LB (nginx)**: promtail agent (syslog, auth, nginx access/error logs), node_exporter with the systemd collector | `10.0.0.220` |
| vm3 | **Worker**: promtail agent (syslog, auth logs) | `10.0.0.48` |

## Architecture

```
            ┌─────────────── vm1 — MONITORING CENTER ────────────────┐
            │  Prometheus :9090  ← scrapes node-exporter on all 3   │
            │  Alertmanager :9093 → Telegram                        │
            │  Grafana :3000    (Metrics + Logs dashboard)           │
            │  Loki :3100      ← receives logs from all 3 promtails │
            │  Promtail (container) → tails vm1's /var/log           │
            └──────▲──────────────────────────────▲─────────────────┘
                   │ push logs (private)           │ push logs (private)
        ┌───────────┴────────────┐    ┌───────────┴──────────────┐
        │ vm2 — GATEWAY (LB)     │    │ vm3 — WORKER              │
        │ promtail (systemd)     │    │ promtail (systemd)        │
        │ syslog / auth / nginx  │    │ syslog / auth              │
        │ node_exporter :9100    │    │ node_exporter :9100       │
        │ + systemd collector    │    │                           │
        └────────────────────────┘    └──────────────────────────┘
```

## Build steps

1. **vm1 — extend the monitoring-lab (W14/W17)**: merge the new `docker-compose.yml` (adds `loki`, `promtail`; keeps prometheus/grafana/cadvisor/alertmanager), copy `prometheus.yml` (3 targets with the `host` label, `rule_files` = W14 + W17 + W18, `alerting` section pointing at `alertmanager:9093`).
2. **vm1 — open the path for Loki**: Loki is published as `10.0.0.97:3100:3100` (private IP) so it never touches the public internet — that bind is the real gate (Docker-published ports go through the DOCKER iptables chain, not UFW). Add the two UFW rules anyway so the intent is written into the ruleset: `sudo ufw allow from 10.0.0.220 to any port 3100 proto tcp` and `sudo ufw allow from 10.0.0.48 to any port 3100 proto tcp`.
3. **vm2/vm3 — install the Promtail agents**: download the promtail `linux-arm64` binary → `/usr/local/bin/promtail`, create a `promtail` user (no-login), `sudo mkdir -p /var/lib/promtail && sudo chown promtail:promtail /var/lib/promtail`, copy that machine's config to `/etc/promtail/config.yml`, install `promtail.service` → `systemctl enable --now promtail`. The unit runs with `SupplementaryGroups=adm` — mandatory: `/var/log/syslog`, `auth.log` and the nginx logs all belong to group `adm` (mode 0640); without that group promtail stays "active" but cannot read a single line.
4. **vm2 — update node_exporter**: replace its unit with `node_exporter-vm2.service` (adds `--collector.systemd`) to expose the `node_systemd_unit_state` metric for the "Nginx down" alert. Verify: `curl -s localhost:9100/metrics | grep node_systemd_unit_state`.
5. **vm1 — rules + Alertmanager**: copy `w18_alert_rules.yml` into `monitoring-lab/prometheus/`, `alertmanager.yml` + `templates/telegram.tmpl` into `monitoring-lab/alertmanager/`, **fill in your bot token + chat id**, then `sudo chown 65534:65534 alertmanager.yml && sudo chmod 600 alertmanager.yml` (the alertmanager container runs as uid 65534 — `nobody` — so the file must be owned by that uid or the container cannot read its config), check with `docker compose exec prometheus promtool check config /etc/prometheus/prometheus.yml`, `docker compose up -d`, restart prometheus.
6. **Grafana**: add the **Loki** datasource (URL `http://loki:3100` — compose-internal DNS, same pattern as the Prometheus datasource at `http://prometheus:9090`), import `w18-cluster-dashboard.json` (pick Prometheus + Loki on import). The dashboard has the `$host` dropdown, CPU/RAM/disk graphs, the **HTTP request count** panel with the **Nginx error log directly below it**, and a live system-logs panel.
7. **UFW for node-exporter (already from W15 — just verify)**: vm2/vm3 must have `allow from 10.0.0.97 to any port 9100 proto tcp`.

## Verification

- Loki alive: `curl http://10.0.0.97:3100/ready` → `ready`.
- Logs from all 3 machines (LogQL in Grafana Explore): `{host="vm1"}`, `{host="vm2"}`, `{host="vm3"}` all return lines.
- Nginx logs: `sum by (host) (count_over_time({job="nginx_access"}[5m]))` climbs while curling the site 6 times (`curl http://129.221.148.199/node.txt` → vm3, vm1 alternating).
- Metrics: `up{job="node-exporter"}` = 1 for all 3 hosts; the 3 W18 rules show up on `/alerts` as Inactive.
- Nginx drill: `sudo systemctl stop nginx` on vm2 → Telegram gets 🚨 *(Server: vm2 — IP — severity Critical — start time)* → `sudo systemctl start nginx` → ✅ resolved.
- View the dashboard: `ssh -L 3000:localhost:3000 -i ~/Documents/Key/Oracle/VM1/ssh-key-2026-11-09.key ubuntu@129.221.159.58` → `http://localhost:3000`.

## Notes

- Bot token + chat id are **never committed** — the repo carries placeholders only; fill them in on deploy, then `chown 65534:65534` + `chmod 600` (uid 65534 = the alertmanager container's `nobody` user).
- Loki keeps logs for 7 days (`retention_period: 168h`); Prometheus keeps metrics for 7 days (same as W14).
- :3000/:9090/:9093/:3100 are never opened to the public — view them through SSH tunnels (the W14 habit).
- In `alertmanager.yml`, `chat_id` must be a **plain integer, never quoted**; `bot_token` is the raw token **without** the leading `bot` word.
