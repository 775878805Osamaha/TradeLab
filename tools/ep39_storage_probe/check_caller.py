"""Compile the pinned MethodRunner dispatch in an isolated JVM double. No app input."""
import hashlib
from pathlib import Path
import subprocess
import sys
import tarfile
from stage_fixture import PIN, once

here = Path(__file__).resolve().parent


def exercise(archive, work):
    if hashlib.sha256(archive.read_bytes()).hexdigest() != PIN:
        raise ValueError("Unexpected plugin archive")
    work.mkdir()
    with tarfile.open(archive) as src:
        original = src.extractfile(
            "android/src/main/java/com/it_nomads/fluttersecurestorage/FlutterSecureStoragePlugin.java"
        ).read().decode()
        (work/"LICENSE.txt").write_bytes(src.extractfile("LICENSE").read())
    keys = original[original.index('    private String getKeyFromCall'):original.index('    /**\n     * MethodChannel.Result')]
    runner = original[original.index('    class MethodRunner'):]
    runner = once(runner, 'boolean resetOnError = false;', '')
    runner = once(runner, 'resetOnError = secureStorage.getResetOnError();', '')
    # Preserve the exact dispatch body. Replace the reset and unreported exception paths.
    runner = runner[:runner.index('            } catch (FileNotFoundException e)')] + """
            } catch (Exception unavailable) {
                result.error("storage_unavailable", "Retry without resetting storage", null);
            }
        }
    }
}
"""
    code = (here/"CallerFixture.java.in").read_text() + keys + runner
    target = work/"CallerFixture.java"
    target.write_text(code)
    subprocess.run(["java", "-m", "jdk.compiler/com.sun.tools.javac.Main", "-proc:none",
                    "-d", work, target], check=True)
    subprocess.run(["java", "-cp", work, "CallerFixture"], check=True)


if __name__ == "__main__":
    exercise(*map(Path, sys.argv[1:]))
