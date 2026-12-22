"""Stage the guarded default read path and MethodRunner from the pinned archive."""
from pathlib import Path
import tarfile
from stage_fixture import once, SOURCE


def caller(archive, out):
    # check_source calls stage() first to authenticate these bytes.
    with tarfile.open(archive) as src:
        def read(name):
            return src.extractfile(SOURCE.removesuffix("ciphers/") + name + ".java").read().decode()
        storage = read("FlutterSecureStorage")
        plugin = read("FlutterSecureStoragePlugin")
    prefix = "// Modified for disposable default-storage tests only. See LICENSE.txt.\n"
    storage = "\n".join(line for line in storage.splitlines()
                        if not line.startswith("import androidx.") and "StorageCipherFactory" not in line)
    storage = storage[:storage.index("    private void ensureInitialized()")] + """
    private void ensureInitialized() {
        ensureOptions();
        if (getUseEncryptedSharedPreferences() || getResetOnError() ||
            !"FlutterSecureStorage".equals(SHARED_PREFERENCES_NAME))
            throw new IllegalStateException();
        try {
            storageCipher = com.it_nomads.fluttersecurestorage.ciphers.DefaultStore.reopen(applicationContext);
            preferences = applicationContext.getSharedPreferences(SHARED_PREFERENCES_NAME, Context.MODE_PRIVATE);
        } catch (Exception failure) {
            throw new IllegalStateException("storage_unavailable", failure);
        }
    }
""" + storage[storage.index("    private String decodeRawValue"):]
    storage = once(storage, "storageCipherFactory.storeCurrentAlgorithms(editor);",
                   'throw new UnsupportedOperationException("No bulk deletion in fixture");')
    (out/"FlutterSecureStorage.java").write_text(prefix + storage)
    keys = plugin[plugin.index('    private String getKeyFromCall'):plugin.index('    /**\n     * MethodChannel.Result')]
    runner = plugin[plugin.index('    class MethodRunner'):]
    runner = once(runner, 'boolean resetOnError = false;', '')
    runner = once(runner, 'resetOnError = secureStorage.getResetOnError();', '')
    runner = runner[:runner.index('            } catch (FileNotFoundException e)')] + """
            } catch (Exception unavailable) {
                result.error("storage_unavailable", "Retry without resetting storage", null);
            }
        }
    }
}
"""
    template = Path(__file__).with_name("AndroidCaller.java.in").read_text()
    (out/"AndroidCaller.java").write_text(prefix + template + keys + runner)
