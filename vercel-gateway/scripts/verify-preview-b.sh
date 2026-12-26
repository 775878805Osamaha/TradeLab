# Run with bash in Termux. Only ciphertext is staged on disk.
set +x
set -euo pipefail
umask 077
[[ $# == 2 && $2 =~ ^[0-9a-f]{64}$ && -f $1 ]]
private="$HOME/.tradelab-preview-b/recovery-private.pem"
[[ -f $private ]]
tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
sed -n 's/.*"wrapped":"\([A-Za-z0-9+/=]*\)".*/\1/p' "$1" | tr -d '\n' | openssl base64 -d -A >"$tmp"
[[ $(wc -c <"$tmp") -eq 384 ]]
label=$(printf %s 'tradelab-ctrader-preview-ro/ep39-preview-b/v1' | od -An -tx1 | tr -d ' \n')
actual=$(openssl pkeyutl -decrypt -inkey "$private" -in "$tmp" \
  -pkeyopt rsa_padding_mode:oaep -pkeyopt rsa_oaep_md:sha256 \
  -pkeyopt rsa_mgf1_md:sha256 -pkeyopt rsa_oaep_label:"$label" | sha256sum | cut -d' ' -f1)
[[ $actual == "$2" ]] || { echo 'CHECK FAILED'; exit 1; }
echo 'PREVIEW B RESTORE PASS'
