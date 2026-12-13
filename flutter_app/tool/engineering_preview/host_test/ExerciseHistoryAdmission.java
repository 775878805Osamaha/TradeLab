package com.example.tradelab_flutter;
import java.nio.file.*;
import java.io.*;
import java.security.*;
import java.util.concurrent.atomic.AtomicInteger;

final class ExerciseHistoryAdmission {
    interface Operation { void run() throws Exception; }
    static void reject(Operation operation) throws Exception {
        try { operation.run(); throw new AssertionError("unexpected admission"); }
        catch (IOException | GeneralSecurityException expected) { }
    }
    public static void main(String... args) throws Exception {
        Path root = Files.createDirectory(Path.of(args[0]).resolve("private"));
        byte[] raw = Files.readAllBytes(Path.of(args[1]));
        var correct = PreviewHistoryAdmission.readKey(Files.readAllBytes(Path.of(args[2])));
        var wrong = KeyPairGenerator.getInstance("EC").generateKeyPair().getPublic();
        reject(() -> PreviewHistoryAdmission.install(root, new ByteArrayInputStream(raw), wrong, () -> false));
        byte[] bad = raw.clone(); bad[bad.length-1] ^= 1;
        reject(() -> PreviewHistoryAdmission.install(root, new ByteArrayInputStream(bad), correct, () -> false));
        reject(() -> PreviewHistoryAdmission.install(root, new ByteArrayInputStream(raw,0,raw.length-1), correct, () -> false));
        byte[] trailing = java.util.Arrays.copyOf(raw, raw.length + 1);
        reject(() -> PreviewHistoryAdmission.install(root, new ByteArrayInputStream(trailing), correct, () -> false));
        AtomicInteger checkpoints = new AtomicInteger();
        reject(() -> PreviewHistoryAdmission.install(root, new ByteArrayInputStream(raw), correct,
            () -> checkpoints.incrementAndGet() > 1));
        try (var contents = Files.list(root)) {
            if (contents.count() != 0) throw new AssertionError("partial published");
        }
        PreviewHistoryAdmission.install(root, new ByteArrayInputStream(raw), correct, () -> false);
        reject(() -> PreviewHistoryAdmission.install(root, new ByteArrayInputStream(raw), correct, () -> false));
        var stored = root.resolve(PreviewHistoryAdmission.STORE).resolve("archive.tlh");
        if (!Files.getPosixFilePermissions(stored).equals(
            java.nio.file.attribute.PosixFilePermissions.fromString("rw-------"))) throw new AssertionError("mode");
        System.out.println("Signed admission, wrong key, tampering, truncation, trailing bytes, cancellation, no replacement, private mode: PASS");
    }
}
