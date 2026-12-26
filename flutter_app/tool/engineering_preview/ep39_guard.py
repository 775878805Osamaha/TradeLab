"""Apply only to a disposable EP39 host. Preserve the pinned archive and Pub cache."""
import hashlib
from pathlib import Path
import sys
import tarfile

PIN = "9cad52d75ebc511adfae3d447d5d13da15a55a92c9410e50f67335b6d21d16ea"
SOURCE = "android/src/main/java/com/it_nomads/fluttersecurestorage/"


def once(text, old, new):
    if text.count(old) != 1:
        raise ValueError("guarded source drift")
    return text.replace(old, new)


def edit(root, name, change):
    path = root / (name + ".java")
    text = change(path.read_text())
    path.write_text("// Modified for TradeLab guarded default storage. See upstream LICENSE.\n" + text)


def caller(text):
    text = once(text, "boolean resetOnError = false;", "")
    text = once(text, "resetOnError = secureStorage.getResetOnError();", "")
    return text[:text.index("            } catch (FileNotFoundException e)")] + """
            } catch (Exception unavailable) {
                result.error("storage_unavailable", "Retry without resetting storage", null);
            }
        }
    }
}
"""


def backend(text):
    # MethodRunner already runs on its HandlerThread. Do not acknowledge
    # scheduled writes. A failed commit can still alter the in-process map,
    # so require a process restart before reading that cache again.
    if text.split("    private void ensureInitialized()")[0].count("editor.apply();") != 3:
        raise ValueError("unexpected preference mutation paths")
    text = text.replace("editor.apply();", "persist(editor);")
    # This profile only supports the existing default namespace and algorithms.
    start = text.index("    private void ensureInitialized()")
    end = text.index("    private String decodeRawValue")
    return text[:start] + """
    private static volatile boolean uncertainDiskState;

    private static synchronized void persist(SharedPreferences.Editor editor) {
        if (uncertainDiskState) throw new IllegalStateException("storage_unavailable");
        boolean durable = false;
        try {
            durable = editor.commit();
            if (!durable) throw new IllegalStateException("storage_unavailable");
        } finally {
            if (!durable) uncertainDiskState = true;
        }
    }

    private void ensureInitialized() {
        if (uncertainDiskState) throw new IllegalStateException("storage_unavailable");
        ensureOptions();
        if (getResetOnError() || getUseEncryptedSharedPreferences()
            || !"".equals(options.get("preferencesKeyPrefix"))
            || !"FlutterSecureStorage".equals(SHARED_PREFERENCES_NAME)
            || !"RSA_ECB_PKCS1Padding".equals(options.get("keyCipherAlgorithm"))
            || !"AES_CBC_PKCS7Padding".equals(options.get("storageCipherAlgorithm")))
            throw new IllegalStateException("Unsupported storage configuration");
        try {
            SharedPreferences source = applicationContext.getSharedPreferences(
                SHARED_PREFERENCES_NAME, Context.MODE_PRIVATE);
            StorageCipherFactory factory = new StorageCipherFactory(source, options);
            if (factory.requiresReEncryption()) throw new GeneralSecurityException();
            if (storageCipher == null) {
                storageCipher = factory.getCurrentStorageCipher(applicationContext);
            }
            storageCipherFactory = factory;
            preferences = source;
        } catch (Exception failure) {
            throw new IllegalStateException("storage_unavailable", failure);
        }
    }

""" + text[end:]


def rsa(text):
    return once(text, "        createRSAKeysIfNeeded(context);", """
        synchronized (RSACipher18Implementation.class) {
            KeyStore current = KeyStore.getInstance(KEYSTORE_PROVIDER_ANDROID);
            current.load(null);
            boolean present = current.containsAlias(keyAlias);
            boolean wrapped = !context.getSharedPreferences("FlutterSecureKeyStorage",
                    Context.MODE_PRIVATE).getAll().isEmpty();
            if (present != wrapped) throw new java.security.GeneralSecurityException();
            if (present) {
                getPrivateKey();
            } else {
                java.io.File started = new java.io.File(context.getNoBackupFilesDir(),
                    "tradelab-storage-initialized");
                if (!context.getSharedPreferences("FlutterSecureStorage",
                        Context.MODE_PRIVATE).getAll().isEmpty() || !started.createNewFile())
                    throw new java.security.GeneralSecurityException();
                createRSAKeysIfNeeded(context);
                fresh = true;
            }
        }""").replace("    protected final String keyAlias;", """    boolean fresh;
    protected final String keyAlias;""")


def aes(text):
    text = once(text, "if (aesKey != null) {", """
        boolean fresh = ((RSACipher18Implementation)rsaCipher).fresh;
        if (fresh == (aesKey != null)) throw new java.security.GeneralSecurityException();
        if (aesKey != null) {""")
    text = once(text, "secretKey = rsaCipher.unwrap(encrypted, KEY_ALGORITHM);",
                """secretKey = rsaCipher.unwrap(encrypted, KEY_ALGORITHM);
                if (secretKey == null) throw new java.security.GeneralSecurityException();""")
    text = once(text, 'Log.e("StorageCipher18Impl", "unwrap key failed", e);',
                'throw new java.security.GeneralSecurityException("Existing key unavailable", e);')
    return once(text, "editor.apply();", "if (!editor.commit()) throw new java.io.IOException();")


def stage(archive, target):
    if hashlib.sha256(archive.read_bytes()).hexdigest() != PIN:
        raise ValueError("plugin pin mismatch")
    target.mkdir()
    with tarfile.open(archive) as source:
        for member in source:
            if not member.isfile() or not (member.name.startswith("android/") or member.name == "LICENSE"):
                continue
            if ".." in Path(member.name).parts or Path(member.name).is_absolute():
                raise ValueError("unexpected plugin member")
            out = target / member.name
            out.parent.mkdir(parents=True, exist_ok=True)
            with out.open("xb") as dest:
                dest.write(source.extractfile(member).read())
    base = target / SOURCE
    edit(base, "FlutterSecureStoragePlugin", caller)
    edit(base, "FlutterSecureStorage", backend)
    edit(base, "ciphers/RSACipher18Implementation", rsa)
    edit(base, "ciphers/StorageCipher18Implementation", aes)
    build = target / "android/build.gradle"
    build.write_text("// TradeLab candidate dependency update\n" + once(build.read_text(),
        "com.google.crypto.tink:tink-android:1.9.0", "com.google.crypto.tink:tink-android:1.24.0"))


if __name__ == "__main__":
    stage(*map(Path, sys.argv[1:]))
