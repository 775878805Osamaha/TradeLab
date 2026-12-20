#!/usr/bin/env bash
set -euo pipefail
umask 077
case "${1:-}" in
  paths)
    : "${RUNNER_TEMP:?}" "${GITHUB_ENV:?}"
    [[ "$RUNNER_TEMP" = /* && "$RUNNER_TEMP" != *$'\n'* ]]
    APK_NAME=TradeLab-Engineering-Preview-38-arm64.apk
    OUTPUT_DIR="$RUNNER_TEMP/TradeLab-Engineering-Preview-38"
    APK_PATH="$OUTPUT_DIR/$APK_NAME"
    CHECKSUM_PATH="$APK_PATH.sha256"
    ENCRYPTED_ARTIFACT_PATH="$RUNNER_TEMP/TradeLab-EP38.cms"
    install -d -m 700 -- "$OUTPUT_DIR"
    printf 'APK_NAME=%s\nOUTPUT_DIR=%s\nAPK_PATH=%s\nCHECKSUM_PATH=%s\nENCRYPTED_ARTIFACT_PATH=%s\n' \
      "$APK_NAME" "$OUTPUT_DIR" "$APK_PATH" "$CHECKSUM_PATH" "$ENCRYPTED_ARTIFACT_PATH" >> "$GITHUB_ENV"
    ;;
  stage)
    : "${APK_PATH:?}" "${OUTPUT_DIR:?}"
    input="${2:?required built file}"
    [[ -f "$input" && ! -L "$input" && ! -e "$APK_PATH" && "${APK_PATH%/*}" = "$OUTPUT_DIR" ]]
    size="$(stat -c '%s' -- "$input")"
    (( size > 0 && size < 128 * 1024 * 1024 ))
    install -m 600 -- "$input" "$APK_PATH"
    cmp -- "$input" "$APK_PATH"
    ;;
  checksum)
    : "${APK_PATH:?}" "${OUTPUT_DIR:?}" "${APK_NAME:?}" "${CHECKSUM_PATH:?}"
    [[ -s "$APK_PATH" && ! -L "$APK_PATH" && "$APK_PATH" = "$OUTPUT_DIR/$APK_NAME" && "$CHECKSUM_PATH" = "$APK_PATH.sha256" ]]
    (cd "$OUTPUT_DIR"; sha256sum -- "$APK_NAME") | tee "$CHECKSUM_PATH"
    ;;
  seal)
    : "${APK_PATH:?}" "${OUTPUT_DIR:?}" "${APK_NAME:?}" "${CHECKSUM_PATH:?}" "${ENCRYPTED_ARTIFACT_PATH:?}" "${RUNNER_TEMP:?}"
    cert="${2:?certificate}"
    [[ -s "$APK_PATH" && ! -L "$APK_PATH" && -s "$CHECKSUM_PATH" && "$APK_PATH" = "$OUTPUT_DIR/$APK_NAME" && "$CHECKSUM_PATH" = "$APK_PATH.sha256" ]]
    [[ ! -e "$ENCRYPTED_ARTIFACT_PATH" && "${ENCRYPTED_ARTIFACT_PATH%/*}" = "$RUNNER_TEMP" ]]
    (cd "$OUTPUT_DIR"; sha256sum --strict -c "$CHECKSUM_PATH")
    clear="$(mktemp "$RUNNER_TEMP/ep38-clear.XXXXXXXX")"
    staged="$(mktemp "$RUNNER_TEMP/ep38-encrypted.XXXXXXXX")"
    trap 'rm -f -- "$clear" "$staged"' EXIT
    tar -C "$OUTPUT_DIR" -cf "$clear" .
    openssl cms -encrypt -binary -aes-256-gcm -outform DER \
      -in "$clear" -out "$staged" -recip "$cert" \
      -keyopt rsa_padding_mode:oaep -keyopt rsa_oaep_md:sha256
    openssl cms -cmsout -inform DER -in "$staged" -noout
    mv -- "$staged" "$ENCRYPTED_ARTIFACT_PATH"
    test -s "$ENCRYPTED_ARTIFACT_PATH"
    ;;
  *) exit 64;;
esac
