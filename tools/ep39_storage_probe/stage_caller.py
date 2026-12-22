"""Compile the product guard in a second namespace beside the existing fixture."""
from pathlib import Path
from ep39_guard import stage, SOURCE


def caller(archive, out):
    root = out.parent / "guarded"
    stage(archive, root)
    base = root / SOURCE
    template = Path(__file__).with_name("AndroidCaller.java.in").read_text()
    for path in base.rglob("*.java"):
        text = path.read_text()
        name = path.name
        if name == "FlutterSecureStoragePlugin.java":
            keys = text[text.index("    private String getKeyFromCall"):text.index("    /**\n     * MethodChannel.Result")]
            text = template + keys + text[text.index("    class MethodRunner"):]
            name = "AndroidCaller.java"
        # Do not package the Flutter engine. Only the channel envelopes are test doubles.
        text = "\n".join(line for line in text.splitlines()
                         if not line.startswith("import androidx.") and "@RequiresApi" not in line)
        text = text.replace("com.it_nomads.fluttersecurestorage", "lab.guarded")
        (out / name).write_text(text)
