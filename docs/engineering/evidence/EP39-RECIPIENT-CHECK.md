# RETIRED · Do not use this challenge

The owner cannot access the EP38 recipient key. This route is closed for EP39. Keep historical data intact. See [the proposed replacement](recipient-v2/README.md). Do not send a private key or password.

<details><summary>Historical evidence only</summary>

# Inert recipient verification

Owner authorized the EP38 recipient after verification. Its public certificate was fetched from 2dd89f5b95b9b381bb607f68bd9d80b01e027ef0, SHA-256 386bf543688b45c03b72a08c14d947277d44d6df0563599c73c24eb1a2990c05. Valid 2026-12-20 11:24:38 UTC through 2027-01-19 11:24:38 UTC. Recheck at use. This is independent of the APK signer.

On the original private recipient workstation only, run from the directory containing [the inert ciphertext](ep39-recipient.cms.b64). Set RECIPIENT_KEY to the local key path privately. Never upload that key or print decrypted bytes. Return only the 64-character digest if the pipeline succeeds.

```bash
set -euo pipefail
file=ep39-recipient.cms.b64
test "$(openssl base64 -d -A < "$file" | openssl dgst -sha256 -r | cut -d' ' -f1)" = "69546d49a64e66b86cd8b0e2a891b6efd8223904ba1eb7f6a430aa275e396a81"
digest=$(openssl base64 -d -A < "$file" | openssl cms -decrypt -binary -inform DER -inkey "$RECIPIENT_KEY" | openssl dgst -sha256 -r | cut -d' ' -f1)
test "$(printf '%s' "$digest" | openssl dgst -sha256 -r | cut -d' ' -f1)" = "4c67e224a201e34a47d288feb680cc082934864236b6b28fbf655159d3050c3e"
printf '%s\n' "$digest"
```

The challenge contains a random nonce and no product data. Verify SHA-256 of the returned lowercase hex string without newline against 4c67e224a201e34a47d288feb680cc082934864236b6b28fbf655159d3050c3e. This demonstrates access to the recipient key for inert data, not owner approval of packaging. No private key belongs on a GitHub runner for this test.


</details>
