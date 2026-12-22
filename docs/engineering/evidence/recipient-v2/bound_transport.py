"""Offline handoff only. No build, signing, network, CLI or recipient override."""
from pathlib import Path
from tempfile import TemporaryDirectory
import phone_receiver as phone
import ep39_delivery as sender

SOURCE = "b80486f9cf147aefc411a05a4ff90e6ac213d627"
SENDER = "828a7bad10235d8cde2c156f49c1d802f70e7abb4aeec52442e862d872b0b034"
BINDING = "af2cc152a3f23333b586203c1c6aab4186b0015f55a0c4d26b08dbc198699dc0"


def commitment(pem):
    return sender.sha(("EP39/592001/" + SOURCE).encode("ascii") + b"\0" + pem)


def recipient(cert, source):
    sender.require(source == SOURCE == phone.SOURCE)
    sender.require(sender.sha(Path(sender.__file__).read_bytes()) == SENDER)
    sender.require(not cert.is_symlink() and cert.is_file())
    pem = cert.read_bytes()
    sender.require(commitment(pem) == BINDING)
    pin = sender.sha(pem)
    phone.check_cert(cert, pin)
    return pem


def handoff(cert, source, output, *, sample=None, signed=None, sdk=None):
    """Source from protected build provenance. Signed path requires separate approval."""
    pem = recipient(cert, source)
    fixture = sample is not None
    if fixture:
        sender.require(signed is None and sdk is None and type(sample) is bytes
                       and len(sample) == 48 and sample.startswith(phone.PREFIX))
    else:
        sender.require(signed is not None and sdk is not None)
    if not fixture:
        sender.require(signed.is_absolute() and signed.resolve(strict=True) == signed
                       and signed.parent.stat().st_mode & 0o077 == 0)
    with TemporaryDirectory(dir=None if fixture else signed.parent) as work:
        snapshot = Path(work) / "public.pem"
        snapshot.write_bytes(pem)
        if fixture:
            raw = sample
        else:
            sender.require(signed.name == sender.APK and not signed.is_symlink()
                           and signed.is_file())
            # Verify and seal the same private snapshot.
            raw = signed.read_bytes()
            copy = Path(work) / sender.APK
            copy.write_bytes(raw)
            sender.require(sender.verify_apk(copy, sdk) == sender.sha(raw))
        cipher, record = sender.seal(raw, snapshot, sender.sha(pem), source, fixture=fixture)
        sender.require(record["source"] == SOURCE and record["recipient"] == sender.sha(pem)
                       and record["sha256"] == sender.sha(raw) and record["bytes"] == len(raw))
        return sender.write_transport(output, cipher, record, fixture=fixture)
