package com.example.tradelab_flutter;

import java.io.*;
import java.nio.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.nio.file.attribute.PosixFilePermissions;
import java.security.*;
import java.security.spec.*;
import java.util.*;
import java.util.function.BooleanSupplier;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;

/** Imports exactly one independently signed, owner-selected public history archive. */
final class PreviewHistoryAdmission {
    static final String STORE = "trusted-history-v1";
    private static final int MAX_ARCHIVE = 28 * 1024 * 1024;
    private static final byte[] DOMAIN =
        "TradeLab Android owner history v1\0".getBytes(StandardCharsets.US_ASCII);
    private static final byte[] HMAC_DOMAIN =
        "TradeLab read-only historical archive v1\0".getBytes(StandardCharsets.US_ASCII);

    static PublicKey readKey(byte[] der) throws GeneralSecurityException {
        if (der.length == 0 || der.length > 256) throw new GeneralSecurityException();
        PublicKey key = KeyFactory.getInstance("EC").generatePublic(new X509EncodedKeySpec(der));
        AlgorithmParameters p256 = AlgorithmParameters.getInstance("EC");
        p256.init(new ECGenParameterSpec("secp256r1"));
        var expected = p256.getParameterSpec(ECParameterSpec.class);
        var actual = ((java.security.interfaces.ECPublicKey) key).getParams();
        if (!actual.getCurve().equals(expected.getCurve()) ||
            !actual.getGenerator().equals(expected.getGenerator()) ||
            !actual.getOrder().equals(expected.getOrder()) ||
            actual.getCofactor() != expected.getCofactor()) throw new GeneralSecurityException();
        return key;
    }

    private static void check(boolean condition) throws IOException {
        if (!condition) throw new IOException("archive rejected");
    }

    static synchronized void install(Path root, InputStream selected, PublicKey pinnedKey,
                                     BooleanSupplier cancelled)
        throws IOException, GeneralSecurityException {
        Path store = root.resolve(STORE);
        check(!Files.exists(store, LinkOption.NOFOLLOW_LINKS));
        var input = new DataInputStream(new BufferedInputStream(selected, 65536));
        int length = input.readInt();
        check(length > 0 && length <= 1024);
        byte[] metadata = new byte[length];
        input.readFully(metadata);
        int signatureLength = input.readUnsignedShort();
        check(signatureLength >= 8 && signatureLength <= 80);
        byte[] signed = new byte[signatureLength];
        input.readFully(signed);
        Signature verifier = Signature.getInstance("SHA256withECDSA");
        verifier.initVerify(pinnedKey);
        verifier.update(DOMAIN);
        verifier.update(metadata);
        check(verifier.verify(signed));
        String[] fields = new String(metadata, StandardCharsets.US_ASCII).split("\n", -1);
        check(fields.length == 9 && fields[0].equals("TLANDROID1") &&
            fields[1].matches("(BTCUSDT|ETHUSDT)") &&
            fields[2].matches("(?:[1-9][0-9]{0,8})") &&
            fields[3].matches("(?:[1-9][0-9]{0,15})") &&
            fields[4].matches("(?:[0-9]{1,16})(?:\\.[0-9]{1,32})?") &&
            fields[5].matches("[a-f0-9]{64}") && fields[6].matches("[a-f0-9]{64}") &&
            fields[7].matches("[a-f0-9]{64}") && fields[8].matches("[1-9][0-9]{0,7}"));
        long timeframe = Long.parseLong(fields[2]);
        long closedAt = Long.parseLong(fields[3]);
        check(timeframe >= 60000 && timeframe % 60000 == 0 &&
            closedAt < (1L << 53) && closedAt % timeframe == 0 &&
            new java.math.BigDecimal(fields[4]).signum() > 0);
        int size = Integer.parseInt(fields[8]);
        check(size > 44 && size <= MAX_ARCHIVE && !cancelled.getAsBoolean());
        // A crash can leave at most one private incomplete generation. Fixed names;
        // no provider-supplied path, storage permission or ZIP extraction.
        Path staged = root.resolve(STORE + ".pending");
        Path data = staged.resolve("archive.tlh");
        Path activation = staged.resolve("approved.meta");
        if (Files.isDirectory(staged, LinkOption.NOFOLLOW_LINKS)) {
            Files.deleteIfExists(data);
            Files.deleteIfExists(activation);
            Files.delete(staged);
        }
        Files.createDirectory(staged, PosixFilePermissions.asFileAttribute(
            PosixFilePermissions.fromString("rwx------")));
        try {
            Files.createFile(data, PosixFilePermissions.asFileAttribute(
                PosixFilePermissions.fromString("rw-------")));
            MessageDigest digest = MessageDigest.getInstance("SHA-256");
            try (var out = new FileOutputStream(data.toFile())) {
                byte[] block = new byte[65536];
                int remaining = size;
                while (remaining > 0) {
                    check(!cancelled.getAsBoolean());
                    int n = Math.min(block.length, remaining);
                    input.readFully(block, 0, n);
                    digest.update(block, 0, n);
                    out.write(block, 0, n);
                    remaining -= n;
                }
                check(input.read() == -1 && MessageDigest.isEqual(digest.digest(), hex(fields[7])));
                out.getFD().sync();
            }
            verifyFooter(data, size, fields);
            Files.createFile(activation, PosixFilePermissions.asFileAttribute(
                PosixFilePermissions.fromString("rw-------")));
            try (var out = new FileOutputStream(activation.toFile())) {
                out.write(metadata);
                out.write('\n');
                out.write(MessageDigest.getInstance("SHA-256").digest(pinnedKey.getEncoded()));
                out.getFD().sync();
            }
            check(!cancelled.getAsBoolean());
            // No replacement is authorized; only this signed Activity can publish.
            check(!Files.exists(store, LinkOption.NOFOLLOW_LINKS));
            Files.move(staged, store, StandardCopyOption.ATOMIC_MOVE);
        } finally {
            Files.deleteIfExists(data);
            Files.deleteIfExists(activation);
            Files.deleteIfExists(staged);
        }
    }

    private static void verifyFooter(Path data, int size, String[] fields)
        throws IOException, GeneralSecurityException {
        try (var file = new RandomAccessFile(data.toFile(), "r")) {
            file.seek(size - 44L);
            byte[] tag = new byte[32];
            check(file.readLong() == 0x544c484953543100L); // TLHIST1 + NUL
            int length = file.readInt();
            check(length > 0 && length <= 1024 * 1024 && length < size - 44);
            file.readFully(tag);
            file.seek(size - 44L - length);
            byte[] raw = new byte[length];
            file.readFully(raw);
            var hmac = Mac.getInstance("HmacSHA256");
            hmac.init(new SecretKeySpec(hex(fields[6]), "HmacSHA256"));
            hmac.update(HMAC_DOMAIN);
            check(MessageDigest.isEqual(tag, hmac.doFinal(raw)) &&
                MessageDigest.isEqual(MessageDigest.getInstance("SHA-256").digest(raw), hex(fields[5])));
        }
    }

    private static byte[] hex(String value) {
        byte[] bytes = new byte[value.length() / 2];
        for (int i = 0; i < bytes.length; i++)
            bytes[i] = (byte) Integer.parseInt(value.substring(i * 2, i * 2 + 2), 16);
        return bytes;
    }
}
