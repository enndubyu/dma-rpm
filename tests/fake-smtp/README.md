# fake-smtp.sh

`fake-smtp.sh` is a fake SMTP server in bash that can be used to test MTAs and MUAs.

## Features

- Doesn't attemtp to deliver mail
- Configurable for most SMTP flows (e.g. authentication failure, bounced message, temporary failures)
- Tests are repeatable
- Supports `PLAIN`, `LOGIN`, and `CRAM-MD5` SASL methods for authentication
- Session transcripts are written to disk
- Can be paired with `stunnel` to add support for implict TLS and STARTTLS

## Requirements

- `bash`
- `socat`
- `openssl`
- `base64`
- `awk`
- `coreutils` (specifically: date, hostname, tr)
- `stunnel` (if needed for implicit or STARTTLS support)

## Usage

```bash
./fake-smtp.sh [OPTION]...
```

### Options:
- `--port PORT` sets the listen port
- `--username USERNAME` sets the accepted SMTP auth username
- `--password PASSWORD` sets the accepted SMTP auth password
- `--auth METHODS` sets advertised auth methods as a space- or comma-separated list of `PLAIN`, `LOGIN`, and/or `CRAM-MD5`
- `--hostname HOSTNAME` sets the hostname used in SMTP greetings and EHLO responses
- `-h`, `--help` prints usage

### Examples:

```bash
./fake-smtp.sh --port 1025
./fake-smtp.sh --username alice --password secret
./fake-smtp.sh --auth PLAIN
./fake-smtp.sh --auth PLAIN,LOGIN --hostname smtp.test.local
```

### Defaults:
```
Port: 2525
Username: testuser
Password: testpass
```

## Transcript Files

Each connection gets its own log file in `.fake-smtp/transcripts/`, with client and server lines prefixed like:

```text
2026-04-02T12:00:00Z S: 220 host.example ESMTP ready
2026-04-02T12:00:01Z C: EHLO localhost
```
To make it easier to compare output across multiple runs or assert against specific output in integration tests, timestamps can be omitted by running the script wiht the the `--raw` option.

## TLS Testing With stunnel

The repository also includes `stunnel.conf` and `stunnel.pem` for wrapping the fake SMTP server with TLS locally.

With `fake-smtp.sh` listening on `127.0.0.1:2525`, the provided `stunnel.conf` exposes:

- `127.0.0.1:8465` for implicit TLS SMTP
- `127.0.0.1:8587` for SMTP with STARTTLS handling by `stunnel`

Example:

```bash
./fake-smtp.sh --port 2525
stunnel ./stunnel.conf
```

### Create a Local Root CA and Server Certificate

If you don't want to install radom certificates into your trust store, you can easily create your very own CA and server certificate for testing with `stunnel`.

1. Create a root CA key and self-signed certificate:

```bash
openssl genrsa -out rootCA.key 4096
openssl req -x509 -new -nodes \
  -key rootCA.key \
  -sha256 -days 3650 \
  -out rootCA.crt \
  -subj "/CN=fake-smtp Root CA"
```

2. Create a server key and certificate signing request:

```bash
openssl genrsa -out stunnel.key 2048
openssl req -new \
  -key stunnel.key \
  -out stunnel.csr \
  -subj "/CN=localhost"
```

3. Create an extensions file with the subject alternative names your client will use:

```bash
cat > stunnel.ext <<'EOF'
authorityKeyIdentifier=keyid,issuer
basicConstraints=CA:FALSE
keyUsage = digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName = @alt_names

[alt_names]
IP.1 = 127.0.0.1
IP.2 = ::1
DNS.1 = localhost
EOF
echo "DNS.2 = $(hostname -f)" >> stunnel.ext
```

4. Sign the server certificate with the root CA:

```bash
openssl x509 -req \
  -in stunnel.csr \
  -CA rootCA.crt \
  -CAkey rootCA.key \
  -CAcreateserial \
  -out stunnel.crt \
  -days 825 \
  -sha256 \
  -extfile stunnel.ext
```

5. Build the PEM file used by the included `stunnel.conf`:

```bash
cat stunnel.key stunnel.crt rootCA.crt > stunnel.pem
```

6. Start the fake SMTP server and `stunnel`:

```bash
./fake-smtp.sh --port 2525
stunnel ./stunnel.conf
```

For clients that verify certificates, configure them to trust `rootCA.crt` as a custom CA bundle or import it into the trust store used by your test environment.
