# W14: Prometheus + Grafana + Alert SSH (16-20.11)

## Yêu cầu

- Build 1 lab với monitoring Grafana / Prometheus
- Alert khi SSH in/out liên tục
- Deploy image + container vào VM

## Cấu trúc thư mục

```
Report/W14: 16-20.11/
├── README.md                      
├── ssh_counter.sh                 
├── systemd/
│   ├── node_exporter.service      
│   ├── ssh-counter.service        
│   └── ssh-counter.timer          
└── monitoring-lab/                
    ├── docker-compose.yml         
    └── prometheus/
        ├── prometheus.yml         
        └── alert_rules.yml        
```

## Thông tin VM

- VM1 Oracle Cloud `ubuntu@129.221.159.58` (Ubuntu 26.04, ARM64)
- SSH: `ssh -i ~/Documents/Key/Oracle/VM1/ssh-key-2026-11-09.key ubuntu@129.221.159.58`

## Các bước làm

- Cài docker engine và docker-compose-v2 (`sudo apt install docker-compose-v2`)
- Cài Node Exporter arm64 trên host vm1 (binary + systemd service, bật textfile collector)
- Viết `ssh_counter.sh` + systemd timer 30s: đọc journalctl SSH, đếm login/logout/lần dò, ghi metric cho textfile collector
- Viết `docker-compose.yml`: prometheus 9090 + grafana 3000 + cadvisor 8081
- Viết `prometheus.yml`: 2 scrape target (node-exporter, cadvisor)
- Viết `alert_rules.yml`: >3 login trong 5 phút; >30 lần dò SSH trong 5 phút
- Tạo bot Telegram qua @BotFather: @Week14LinuxBasic_bot, cấu hình Contact point + Notification policy trong Grafana
- Tạo alert rule Grafana → bắn tin Telegram khi firing 
- Import dashboard 1860 + dashboard tự tạo "SSH Activity Lab"
- Xem dashboard qua SSH tunnel: `ssh -L 3000:localhost:3000 -i <key> ubuntu@129.221.159.58` → http://localhost:3000 (admin / Labmon2026!)

