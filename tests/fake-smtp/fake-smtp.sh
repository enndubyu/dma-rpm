#!/usr/bin/env bash

PORT=2525
USERNAME="testuser"
PASSWORD="testpass"
AUTH_METHODS="PLAIN LOGIN CRAM-MD5"
HOSTNAME=$(hostname -f)
TTY=$(tty 2>/dev/null) || TTY=/dev/null

usage() {
  echo "Usage: $0 [OPTION]...

Options:
  -p, --port PORT           Port to listen on (default: 2525)
  -u, --username USERNAME   Username for authentication (default: testuser)
  -x, --password PASSWORD   Password for authentication (default: testpass)
  -a, --auth METHODS        Comma-separated list of auth methods to advertise (default: PLAIN,LOGIN,CRAM-MD5)
  -n, --hostname HOSTNAME   Hostname to use in SMTP greetings and CRAM-MD5 challenge (default: system hostname)
  -c, --new-challenge       Don't reuse previous CRAM-MD5 challenge
  -r, --raw                 Omit timestamps from session transcripts 
  -h, --help            Display this messageto 
  "
 
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -p|--port)
      if [[ $# -lt 2 ]]; then
        echo "Missing value for --port" >&2
        usage >&2
        exit 1
      fi
      PORT="${2:-}"
      shift 2
      ;;
    -u|--username)
      if [[ $# -lt 2 ]]; then
        echo "Missing value for --username" >&2
        usage >&2
        exit 1
      fi
      USERNAME="${2:-}"
      shift 2
      ;;
    -x|--password)
      if [[ $# -lt 2 ]]; then
        echo "Missing value for --password" >&2
        usage >&2
        exit 1
      fi
      PASSWORD="${2:-}"
      shift 2
      ;;
    -a|--auth)
      if [[ $# -lt 2 ]]; then
        echo "Missing value for --auth" >&2
        usage >&2
        exit 1
      fi
      AUTH_METHODS="${2^^}"
      AUTH_METHODS="${AUTH_METHODS//,/ }"
      shift 2
      ;;
    -n|--hostname)
      if [[ $# -lt 2 ]]; then
        echo "Missing value for --hostname" >&2
        usage >&2
        exit 1
      fi
      HOSTNAME="${2:-}"
      shift 2
      ;;
    -c|--new-challenge)
      NEW_CHALLENGE=true
      shift
      ;;
    -r|--raw)
      LOG_RAW=true
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

STATE_DIR="$(pwd)/.fake-smtp"
LOG_DIR="${STATE_DIR}/transcripts"
CHALLENGE_FILE="${STATE_DIR}/cram_challenge"

mkdir -p "$STATE_DIR" "$LOG_DIR"

# CRAM-MD5 challenge is saved so that test inputs are repeatable 
if [[ -z "$NEW_CHALLENGE" ]] && [[ -f "$CHALLENGE_FILE" ]]; then
  CRAM_RAW=$(cat "$CHALLENGE_FILE")
else
  CRAM_RAW="<$(date +%s).$$@$HOSTNAME>"
  echo "$CRAM_RAW" > "$CHALLENGE_FILE"
fi

CRAM_CHALLENGE=$(printf "%s" "$CRAM_RAW" | base64)

BASE64_USER=$(printf "%s" "$USERNAME" | base64)
BASE64_PASS=$(printf "%s" "$PASSWORD" | base64)

ts() {
  date -u +"%Y-%m-%d %H:%M:%S"
}

auth_enabled() {
  case " $AUTH_METHODS " in
    *" $1 "*) return 0 ;;
    *) return 1 ;;
  esac
}

handle_client() {
  SESSION_ID="$(date +%s)"
  LOG_FILE="${LOG_DIR}/smtp-${SESSION_ID}.txt"

  echo "Client connected [via $SOCAT_PEERADDR:$SOCAT_PEERPORT]" > "$TTY"
  echo "Session transcript: $LOG_FILE" > "$TTY"

  if [[ -z "$LOG_RAW" ]]; then
    LOG_TS=true
  fi

  log_s() {
    echo "${LOG_TS:+[$(ts)] }S: $1" >> "$LOG_FILE"
  }

  log_c() {
    echo "${LOG_TS:+[$(ts)] }C: $1" >> "$LOG_FILE"
  }

  send() {
    log_s "$1"
    echo -e "$1\r"
  }

  read_client() {
    IFS= read -r line || return 1

    # Remove carriage return from CRLF
    line="${line%$'\r'}"

    log_c "$line"
    REPLY_LINE="$line"
    return 0
  }

  send "220 $HOSTNAME ESMTP ready"

  while read_client; do
    line="$REPLY_LINE"

    case "$line" in
      EHLO*|HELO*)
        send "250-$HOSTNAME"
        if [[ -n "$AUTH_METHODS" ]]; then
          send "250-AUTH $AUTH_METHODS"
        fi
        send "250 OK"
        ;;

      AUTH\ LOGIN)
        if ! auth_enabled "LOGIN"; then
          send "504 5.5.4 Unrecognized authentication type"
          continue
        fi

        send "334 VXNlcm5hbWU6"
        read_client || break
        user="$REPLY_LINE"

        send "334 UGFzc3dvcmQ6"
        read_client || break
        pass="$REPLY_LINE"

        if [[ "$user" == "$BASE64_USER" && "$pass" == "$BASE64_PASS" ]]; then
          AUTHED="yes"  
          send "235 2.7.0 Authentication successful"
        else
          send "535 5.7.8 Authentication failed"
        fi
        ;;

      AUTH\ PLAIN*)
        if ! auth_enabled "PLAIN"; then
          send "504 5.5.4 Unrecognized authentication type"
          continue
        fi

        AUTH_DATA=$(echo "$line" | awk '{print $3}')

        if [[ -z "$AUTH_DATA" ]]; then
          send "334 "
          read_client || break
          AUTH_DATA="$REPLY_LINE"
        fi

        DECODED=$(echo "$AUTH_DATA" | base64 --decode 2>/dev/null | tr '\0' '0')
        EXPECTED=$(printf "0%s0%s" "$USERNAME" "$PASSWORD")

        if [[ "$DECODED" == "$EXPECTED" ]]; then
          AUTHED="yes"  
          send "235 2.7.0 Authentication successful"
        else
          send "535 5.7.8 Authentication failed"
        fi
        ;;

      AUTH\ CRAM-MD5)
        if ! auth_enabled "CRAM-MD5"; then
          send "504 5.5.4 Unrecognized authentication type"
          continue
        fi

        send "334 $CRAM_CHALLENGE"

        read_client || break
        response="$REPLY_LINE"

        DECODED=$(echo "$response" | base64 --decode)
        USER=$(echo "$DECODED" | awk '{print $1}')
        DIGEST=$(echo "$DECODED" | awk '{print $2}')

        EXPECTED_DIGEST=$(printf "%s" "$CRAM_RAW" \
          | openssl dgst -md5 -hmac "$PASSWORD" \
          | awk '{print $2}')

        if [[ "$USER" == "$USERNAME" && "$DIGEST" == "$EXPECTED_DIGEST" ]]; then
          AUTHED="yes"  
          send "235 2.7.0 Authentication successful"
        else
          send "535 5.7.8 Authentication failed"
        fi
        ;;

      MAIL\ FROM*)
        if [[ ! -v AUTHED ]]; then
          send "535 5.7.0 Authentication required"
        else
          send "250 OK"
        fi
        ;;

      RCPT\ TO*)
        send "250 OK"
        ;;

      DATA)
        send "354 End data with <CR><LF>.<CR><LF>"

        while read_client; do
          [[ "$REPLY_LINE" == "." ]] && break
        done

        send "250 Message accepted for delivery"
        ;;

      QUIT)
        send "221 Bye"
        break
        ;;

      *)
        send "500 Command not recognized"
        ;;
    esac
  done
  
  echo "$SOCAT_PEERADDR disconnected" > "$TTY"
}

export -f handle_client ts auth_enabled
export USERNAME PASSWORD AUTH_METHODS HOSTNAME TTY BASE64_USER BASE64_PASS CRAM_CHALLENGE CRAM_RAW LOG_DIR LOG_RAW

echo "Listening on localhost:$PORT"
echo "Advertising AUTH methods: ${AUTH_METHODS:-none}"
#echo "Transcripts stored in: $LOG_DIR"

socat TCP-LISTEN:"$PORT",reuseaddr,fork EXEC:"bash -c handle_client"
