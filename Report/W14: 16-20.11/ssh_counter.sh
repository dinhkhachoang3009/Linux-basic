#!/bin/bash
# Chuyển log SSH (journalctl) thành counter metric cho Prometheus đọc.
# Phân loại: login (Accepted), logout (session closed), bot scan (Invalid user / preauth).
# Ghi kết quả ra file .prom cho Prometheus.
# Giới hạn trần 100 IP trong label để không phình time series.

STATE_DIR="/var/lib/node_exporter"
STATE_FILE="$STATE_DIR/ssh_counter.state"
CURSOR_FILE="$STATE_DIR/ssh_counter.cursor"
PROM_FILE="$STATE_DIR/ssh_metrics.prom"
MAX_IPS=100

declare -A C
if [[ -f "$STATE_FILE" ]]; then
    while IFS='=' read -r k v; do C["$k"]="$v"; done < "$STATE_FILE"
fi

if [[ -s "$CURSOR_FILE" ]]; then
    LOG=$(journalctl -u ssh --show-cursor --after-cursor "$(cat "$CURSOR_FILE")" 2>/dev/null)
else
    LOG=$(journalctl -u ssh --since "-15 min" 2>/dev/null)
fi
NEWCUR=$(awk '/^-- cursor: /{print $3}' <<<"$LOG" | tail -1)
[[ -n "$NEWCUR" ]] && echo "$NEWCUR" > "$CURSOR_FILE"

declare -A SEEN_PID
while IFS= read -r line; do
    [[ "$line" == "-- cursor: "* ]] && continue
    pid=$(grep -oP 'sshd(-session)?\[\K[0-9]+' <<<"$line" | head -1)

    case "$line" in
        *"Accepted "*)
            user=$(grep -oP 'Accepted \S+ for \K\S+' <<<"$line")
            ip=$(grep -oP 'for \S+ from \K[0-9]{1,3}(\.[0-9]{1,3}){3}' <<<"$line" | head -1)
            C["login"]=$(( ${C["login"]:-0} + 1 ))
            [[ -n "$ip" ]] && C["login_ip|$ip|$user"]=$(( ${C["login_ip|$ip|$user"]:-0} + 1 ))
            ;;
        *"session closed"*)
            C["logout"]=$(( ${C["logout"]:-0} + 1 ))
            ;;
        *"Invalid user"*|*"Failed publickey"*|*"preauth"*|*"maximum authentication attempts exceeded"*)
            [[ -n "$pid" && -n "${SEEN_PID[$pid]:-}" ]] && continue
            [[ -n "$pid" ]] && SEEN_PID[$pid]=1
            ip=$(grep -oP '\b([0-9]{1,3}\.){3}[0-9]{1,3}\b' <<<"$line" | head -1)
            C["probe"]=$(( ${C["probe"]:-0} + 1 ))
            [[ -n "$ip" ]] && C["probe_ip|$ip"]=$(( ${C["probe_ip|$ip"]:-0} + 1 ))
            ;;
    esac
done <<<"$LOG"

prune_keys() {
    local prefix=$1 max=$2
    local -a list=()
    local k n
    for k in "${!C[@]}"; do [[ "$k" == "$prefix|"* ]] && list+=("$k"); done
    n=${#list[@]}
    if (( n > max )); then
        mapfile -t list < <(for k in "${list[@]}"; do echo "${C[$k]} $k"; done | sort -n | head -n $((n - max)) | cut -d' ' -f2-)
        for k in "${list[@]}"; do unset 'C[$k]'; done
    fi
}
prune_keys "probe_ip" "$MAX_IPS"
prune_keys "login_ip" "$MAX_IPS"

: > "$STATE_FILE"
for k in "${!C[@]}"; do printf '%s=%s\n' "$k" "${C[$k]}" >> "$STATE_FILE"; done

TMP=$(mktemp "$PROM_FILE.XXXXXX")
{
    echo "# HELP ssh_logins_total Total successful SSH logins."
    echo "# TYPE ssh_logins_total counter"
    echo "ssh_logins_total ${C["login"]:-0}"
    echo "# HELP ssh_logouts_total Total closed SSH sessions (logouts)."
    echo "# TYPE ssh_logouts_total counter"
    echo "ssh_logouts_total ${C["logout"]:-0}"
    echo "# HELP ssh_auth_failures_total Rejected/suspicious SSH attempts."
    echo "# TYPE ssh_auth_failures_total counter"
    echo "ssh_auth_failures_total ${C["probe"]:-0}"
    echo "# HELP ssh_login_ips_total SSH logins per source IP and user."
    echo "# TYPE ssh_login_ips_total counter"
    for k in "${!C[@]}"; do
        [[ "$k" == "login_ip|"* ]] || continue
        rest="${k#login_ip|}"; ip="${rest%%|*}"; user="${rest#*|}"
        echo "ssh_login_ips_total{ip=\"$ip\",user=\"$user\"} ${C[$k]}"
    done
    echo "# HELP ssh_probe_ips_total Rejected/suspicious SSH attempts per source IP."
    echo "# TYPE ssh_probe_ips_total counter"
    for k in "${!C[@]}"; do
        [[ "$k" == "probe_ip|"* ]] || continue
        echo "ssh_probe_ips_total{ip=\"${k#probe_ip|}\"} ${C[$k]}"
    done
} > "$TMP"
mv "$TMP" "$PROM_FILE"
chown node_exporter:node_exporter "$PROM_FILE" 2>/dev/null
chmod 644 "$PROM_FILE"
