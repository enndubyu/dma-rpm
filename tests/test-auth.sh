#!/bin/bash
# Test SMTP AUTH PLAIN over STARTTLS and implicit TLS inside the target container.
set -euo pipefail
shopt -s nullglob
checks=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
root=$(mktemp -d)
chmod 0755 "$root"
cert=$root/cert.pem
key=$root/key.pem
anchor=/etc/pki/ca-trust/source/anchors/dma-loopback-${root##*/}.crt
smtp_pid=
tls_pid=
fixture=

stop_fixture() {
    for pid in "$tls_pid" "$smtp_pid"; do
        if [[ -n $pid ]]; then
            kill -- "-$pid" 2>/dev/null || :
            wait "$pid" 2>/dev/null || :
        fi
    done
    smtp_pid=
    tls_pid=
}

cleanup() {
    local status=$?
    stop_fixture
    if [[ $status != 0 && -n $fixture ]]; then
        for log in "$fixture"/*.log "$fixture"/.fake-smtp/transcripts/*.txt; do
            printf '\n--- %s ---\n' "$log" >&2
            cat "$log" >&2 || :
        done
    fi
    if [[ -f $anchor ]]; then
        rm -f "$anchor"
        update-ca-trust || :
    fi
    rm -rf -- "$root"
}
trap cleanup EXIT

wait_for_listener() {
    local pid=$1 port=$2 endpoint
    endpoint=$(printf ':%04X' "$port")
    # Check the listening socket without opening a dummy SMTP session.
    for attempt in {1..100}; do
        if ! kill -0 "$pid" 2>/dev/null; then
            break
        fi
        if awk -v endpoint="$endpoint" '
            $2 ~ (endpoint "$") && $4 == "0A" { listening = 1 }
            END { exit !listening }
        ' /proc/net/tcp; then
            return 0
        fi
        sleep 0.05
    done
    echo "Fixture did not listen on port $port" >&2
    return 1
}

openssl req -x509 -newkey rsa:2048 -nodes -keyout "$key" -out "$cert" \
    -days 1 -subj /CN=localhost -addext subjectAltName=DNS:localhost >/dev/null 2>&1
chmod 0644 "$cert"
# The setgid dma executable uses the system trust store.
cp "$cert" "$anchor"
update-ca-trust

# Each target test runs in a fresh container with its own network namespace.
backend=2525
for mode in starttls implicit-tls; do
    port=8465
    if [[ $mode == starttls ]]; then
        port=8587
    fi
    fixture="$root/$mode-fixture"
    mkdir "$fixture"
    # Normalize Windows checkouts before running the bundled server in Linux.
    sed 's/\r$//' "$checks/fake-smtp/fake-smtp.sh" > "$fixture/fake-smtp.sh"
    (
        cd "$fixture"
        exec setsid bash ./fake-smtp.sh --port "$backend" --hostname localhost \
            --auth PLAIN --username test-user --password test-password --raw
    ) > "$fixture/smtp.log" 2>&1 &
    smtp_pid=$!
    wait_for_listener "$smtp_pid" "$backend"

    cat > "$fixture/stunnel.conf" <<EOF
foreground = yes
pid =
[dma-test]
accept = 127.0.0.1:$port
connect = 127.0.0.1:$backend
cert = $cert
key = $key
EOF
    if [[ $mode == starttls ]]; then
        echo 'protocol = smtp' >> "$fixture/stunnel.conf"
    fi
    setsid stunnel "$fixture/stunnel.conf" > "$fixture/stunnel.log" 2>&1 &
    tls_pid=$!
    wait_for_listener "$tls_pid" "$port"

    spool=$root/$mode-spool
    install -d -o root -g mail -m 2775 "$spool"
    cat > /etc/dma/dma.conf <<EOF
SMARTHOST localhost
PORT $port
SECURETRANSFER
VERIFYCERT
AUTHPATH /etc/dma/auth.conf
NULLCLIENT
SPOOLDIR $spool
EOF
    if [[ $mode == starttls ]]; then
        echo STARTTLS >> /etc/dma/dma.conf
    fi
    printf 'test-user|localhost:test-password\n' > /etc/dma/auth.conf

    SSL_CERT_FILE="$cert" timeout 45s dma -D -f sender@example.invalid recipient@example.invalid <<'EOF'
From: sender@example.invalid
To: recipient@example.invalid
Subject: local AUTH PLAIN regression

Test only.
EOF

    transcripts=("$fixture"/.fake-smtp/transcripts/*.txt)
    if [[ ${#transcripts[@]} != 1 ]]; then
        echo "Expected one SMTP transcript for $mode" >&2
        exit 1
    fi
    cat "${transcripts[0]}"
    # Require successful AUTH before MAIL/DATA and acceptance after the message.
    awk '
        /^C: AUTH PLAIN / && state == 0 { state = 1 }
        /^S: 235 2\.7\.0 Authentication successful$/ && state == 1 { state = 2 }
        /^C: MAIL FROM/ && state == 2 { state = 3 }
        /^C: DATA$/ && state == 3 { state = 4 }
        /^C: Test only\.$/ && state == 4 { state = 5 }
        /^C: \.$/ && state == 5 { state = 6 }
        /^S: 250 Message accepted for delivery$/ && state == 6 { state = 7 }
        END { if (state != 7) { print "Incomplete SMTP transaction"; exit 1 } }
    ' "${transcripts[0]}"
    stop_fixture
    echo "$mode: AUTH_PLAIN_TLS_OK; fake-smtp via stunnel; certificate verification enabled"
done
