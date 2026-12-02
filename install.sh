#!/usr/bin/env bash
(
set -e

pg_setup() {
    set -e
    work=$(mktemp -d)
    trap 'rm -rf -- "$work"' EXIT

    # This upstream revision supports sourcing the installer without dispatching a command.
    ref=95845c7638dd02f59cbc88443424cf56f428c071
    curl -fsSL --retry 3 "https://codeload.github.com/PasarGuard/scripts/tar.gz/$ref" -o "$work/scripts.tar.gz"
    tar -xzf "$work/scripts.tar.gz" -C "$work" --strip-components=1
    PASARGUARD_SOURCE_ONLY=true source "$work/pasarguard.sh"
    # The normal install ends by following Docker logs indefinitely.
    follow_pasarguard_logs() { :; }
    if ! is_pasarguard_installed; then
        install_command --database timescaledb
    else
        printf '%s\n' 'نصب موجود پیدا شد. از همان پنل استفاده می‌شود.'
    fi

    # Read individual dotenv values without executing the configuration as shell code.
    pg_setting() {
        sed -nE "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*([^#]*).*/\\1/p" "$ENV_FILE" |
            tail -n 1 | sed -E "s/^[[:space:]\"']+//; s/[[:space:]\"']+$//"
    }
    [[ -r "$ENV_FILE" ]] || { echo "Cannot read $ENV_FILE" >&2; return 1; }
    port=$(pg_setting UVICORN_PORT)
    port=${port:-8000}
    path=$(pg_setting DASHBOARD_PATH)
    path=${path:-/dashboard/}
    path=/${path#/}
    bind=$(pg_setting UVICORN_HOST)
    case "$bind" in ''|0.0.0.0) bind=127.0.0.1 ;; ::) bind='[::1]' ;; *:*) bind="[$bind]" ;; esac
    cert=$(pg_setting UVICORN_SSL_CERTFILE)
    keyfile=$(pg_setting UVICORN_SSL_KEYFILE)
    if [[ -n "$cert" && -n "$keyfile" ]]; then
        scheme=https
        host=$(basename "$(dirname "$cert")")
        # IP and custom certificate directories do not contain the public hostname.
        if [[ "$host" == ip || "$host" == custom || "$cert" != "$DATA_DIR/certs/$host/fullchain.pem" ]]; then
            host=$(openssl x509 -in "$cert" -noout -ext subjectAltName 2>/dev/null |
                tr ',' '\n' | sed -nE 's/^[[:space:]]*(DNS:|IP Address:)([a-zA-Z0-9:._-]+)[[:space:]]*$/\2/p' | head -n 1)
            if [[ -z "$host" ]]; then
                read -rp 'دامنه یا IP دقیق پنل که گواهی برای آن معتبر است: ' host
                [[ -n "$host" ]] || return 1
            fi
        fi
        [[ "$host" != *:* || "$host" == \[*\] ]] || host="[$host]"
    else
        scheme=http
        host=127.0.0.1
    fi

    printf '%s\n' 'در انتظار آماده‌شدن داشبورد…'
    deadline=$((SECONDS + 180))
    until curl --noproxy '*' -kfsSL --max-time 3 -o /dev/null "$scheme://$bind:$port$path" 2>/dev/null; do
        if (( SECONDS >= deadline )); then
            echo 'داشبورد پاسخ نداد. برای بررسی اجرا کنید: pasarguard logs -n' >&2
            return 1
        fi
        sleep 2
    done
    cli_command generate-temp-key
    printf '\nآدرس ورود به پنل: %s://%s:%s%s\n' "$scheme" "$host" "$port" "$path"
    if [[ "$scheme" == http ]]; then
        printf 'برای باز کردن این آدرس روی کامپیوتر خود، گزینهٔ زیر را به دستور SSH خود اضافه کنید و اتصال را باز نگه دارید:\n  -L 127.0.0.1:%s:%s:%s\n' "$port" "$bind" "$port"
    fi
}

if (( EUID == 0 )); then
    pg_setup
else
    sudo bash -c "$(declare -f pg_setup); pg_setup"
fi
)
