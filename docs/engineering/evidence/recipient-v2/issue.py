"""Create a fresh, non-installable challenge only. Never run on GitHub with real recipients."""
import os
from pathlib import Path
import secrets
import sys
import ep39_delivery as sender
import phone_receiver as phone


def issue(cert, confirmed_pin, folder):
    phone.check_cert(cert, confirmed_pin)
    nonce = phone.PREFIX + secrets.token_bytes(32)
    sealed, record = sender.seal(nonce, cert, confirmed_pin, phone.SOURCE, fixture=True)
    receipt = sender.write_transport(folder, sealed, record, fixture=True)
    proof = phone.digest(phone.DOMAIN + bytes.fromhex(confirmed_pin)
                         + bytes.fromhex(receipt) + nonce)
    # Return a commitment only. Require a fresh challenge for each attempt.
    return receipt, phone.digest(proof.encode("ascii"))


if __name__ == "__main__":
    os.umask(0o077)
    if len(sys.argv) != 4:
        sys.exit("Usage: issue.py public.pem confirmed-pin fresh-private-directory")
    receipt, commitment = issue(Path(sys.argv[1]),sys.argv[2],Path(sys.argv[3]))
    print("Independent receipt SHA-256", receipt)
    print("Verifier commitment (keep separate)", commitment)
