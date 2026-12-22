"""Extract a digest-pinned test fixture only. Never writes to Pub cache or the app."""
import hashlib
from pathlib import Path
import sys
import tarfile

PACKAGE = "com.it_nomads.fluttersecurestorage.ciphers"
SOURCE = "android/src/main/java/" + PACKAGE.replace(".", "/") + "/"
PIN = "9cad52d75ebc511adfae3d447d5d13da15a55a92c9410e50f67335b6d21d16ea"


def once(text, old, new):
    if text.count(old) != 1:
        raise ValueError("Source contract changed")
    return text.replace(old, new)


def stage(archive, out):
    if hashlib.sha256(archive.read_bytes()).hexdigest() != PIN:
        raise ValueError("Unexpected plugin input")
    out.mkdir()
    with tarfile.open(archive) as src:
        (out/"LICENSE.txt").write_bytes(src.extractfile("LICENSE").read())
        for name in ["StorageCipher", "KeyCipher", "RSACipher18Implementation", "StorageCipher18Implementation"]:
            text = src.extractfile(SOURCE + name + ".java").read().decode()
            if name == "RSACipher18Implementation":
                text = once(text, "import androidx.annotation.RequiresApi;", "")
                text = once(text, "@RequiresApi(api = Build.VERSION_CODES.M)", "")
                text = once(text, "RSACipher18Implementation(Context context)",
                            "RSACipher18Implementation(Context context, boolean fresh)")
                text = once(text, "createRSAKeysIfNeeded(context);", """
        if (fresh) {
            KeyStore initial = KeyStore.getInstance(KEYSTORE_PROVIDER_ANDROID);
            initial.load(null);
            if (initial.containsAlias(keyAlias)) throw new java.security.GeneralSecurityException();
            createRSAKeysIfNeeded(context);
        } else {
            getPrivateKey();
        }""")
            elif name == "StorageCipher18Implementation":
                text = once(text, "Context context, KeyCipher rsaCipher)", "Context context, KeyCipher rsaCipher, boolean fresh)")
                text = once(text, "if (aesKey != null) {", """
        if (fresh == (aesKey != null)) throw new java.security.GeneralSecurityException();
        if (aesKey != null) {""")
                text = once(text, 'Log.e("StorageCipher18Impl", "unwrap key failed", e);',
                            'throw new java.security.GeneralSecurityException("Existing key unavailable", e);')
                text = once(text, "secretKey = rsaCipher.unwrap(encrypted, KEY_ALGORITHM);",
                            """secretKey = rsaCipher.unwrap(encrypted, KEY_ALGORITHM);
                if (secretKey == null) throw new java.security.GeneralSecurityException();""")
            (out/(name+".java")).write_text("// Modified for isolated EP39 probe only. See LICENSE.txt.\n"+text)


if __name__ == "__main__":
    stage(Path(sys.argv[1]), Path(sys.argv[2]))
