package com.example.tradelab_flutter;

import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.PrivateKey;
import java.security.PublicKey;
import java.security.Signature;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Base64;
import java.util.HashMap;
import java.util.Map;
import java.util.Objects;
import javax.crypto.Cipher;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/** Private protocol for the EP40 Android host. No generic signing or arbitrary storage. */
final class Ep40Protocol {
    static final String APP = "com.tradelab.integratedpreview.ctrader";
    static final String ORIGIN = "https://tradelab-ctrader-preview-ro.vercel.app";
    private static final int IV_BYTES = 12;
    static final int MAX_BLOB = IV_BYTES + 16 + 33;

    // The Android adapter is the only runtime implementation. A null challenge
    // means existing key only. Keystore failures must never regenerate a key.
    interface Backend {
        boolean hasSigningKey() throws Exception;
        byte[] read() throws Exception;
        void write(byte[] sealed) throws Exception;
        Identity identity(byte[] initialChallenge) throws Exception;
        SecretKey wrappingKey(boolean allowCreate) throws Exception;
    }

    static final class Identity {
        final PrivateKey signing;
        final PublicKey verify;
        final byte[][] chain;
        final String id;

        Identity(PrivateKey signing, PublicKey verify, byte[][] chain) throws Exception {
            this.signing = signing;
            this.verify = verify;
            this.chain = chain;
            this.id = encode(MessageDigest.getInstance("SHA-256").digest(verify.getEncoded()));
        }
    }

    private Ep40Protocol() {}

    static void require(boolean ok) {
        if (!ok) throw new IllegalStateException("device_unavailable");
    }

    private static String encode(byte[] value) {
        return Base64.getUrlEncoder().withoutPadding().encodeToString(value);
    }

    private static String opaque(Object raw) {
        require(raw instanceof String && ((String) raw).length() == 43);
        String value = (String) raw;
        byte[] bytes = Base64.getUrlDecoder().decode(value);
        require(bytes.length == 32 && encode(bytes).equals(value));
        return value;
    }

    private static Map<?, ?> fields(Object args, String... names) {
        require(args instanceof Map);
        Map<?, ?> map = (Map<?, ?>) args;
        require(map.size() == names.length && map.keySet().containsAll(Arrays.asList(names)));
        return map;
    }

    private static Object proof(Backend local, Object args) throws Exception {
        Map<?, ?> map = fields(args, "operation", "challenge", "appChallenge");
        String op = (String) map.get("operation");
        boolean pair = "pair".equals(op);
        require(pair || "resume".equals(op) || "disconnect".equals(op));
        String challenge = opaque(map.get("challenge"));
        String app = opaque(map.get("appChallenge"));
        require(!challenge.equals(app));
        require(pair == (load(local) == null));
        if (pair) require("fresh".equals(installation(local)));
        if (op.equals("resume")) require(!retiring(local));
        Identity id = local.identity(pair ? Base64.getUrlDecoder().decode(challenge) : null);
        require(id.chain.length >= 2 && id.chain.length <= 8);
        int total = 0;
        ArrayList<String> chain = new ArrayList<>();
        for (byte[] cert : id.chain) {
            require(cert.length > 0 && cert.length <= 8192);
            total += cert.length;
            require(total <= 24576);
            chain.add(encode(cert));
        }
        byte[] message = ("tradelab.ep40.device.v1\n" + ORIGIN + "\n" + op + "\n"
                + challenge + "\n" + app).getBytes(StandardCharsets.UTF_8);
        Signature signer = Signature.getInstance("SHA256withECDSA");
        signer.initSign(id.signing);
        signer.update(message);
        byte[] signature = signer.sign();
        // Only an internal key-pair consistency check. All attestation,
        // revocation and nonce checks belong to the independent server.
        Signature verifier = Signature.getInstance("SHA256withECDSA");
        verifier.initVerify(id.verify);
        verifier.update(message);
        require(verifier.verify(signature));
        Map<String, Object> result = new HashMap<>();
        result.put("signature", encode(signature));
        result.put("keyId", id.id);
        result.put("chain", chain);
        return result;
    }

    private static byte[] domain(Backend local) throws Exception {
        return ("tradelab.ep40.resume.v1\n" + APP + "\n" + ORIGIN + "\n" +
                local.identity(null).id).getBytes(StandardCharsets.UTF_8);
    }

    private static String load(Backend local) throws Exception {
        return state(local, false);
    }

    // A key cannot acquire a second attestation challenge. Treat an interrupted
    // first proof separately from an authenticated disconnect or an active grant.
    private static String installation(Backend local) throws Exception {
        if (local.read() == null) return local.hasSigningKey() ? "incomplete" : "fresh";
        return load(local) == null ? "disconnected" : "bound";
    }

    private static boolean retiring(Backend local) throws Exception {
        return state(local, true) != null;
    }

    private static String state(Backend local, boolean onlyPending) throws Exception {
        byte[] blob = local.read();
        if (blob == null) return null;
        require(blob.length == MAX_BLOB || blob.length == MAX_BLOB - 32);
        Cipher decoder = Cipher.getInstance("AES/GCM/NoPadding");
        decoder.init(Cipher.DECRYPT_MODE, local.wrappingKey(false),
                new GCMParameterSpec(128, blob, 0, IV_BYTES));
        decoder.updateAAD(domain(local));
        byte[] plain = decoder.doFinal(blob, IV_BYTES, blob.length - IV_BYTES);
        try {
            if (plain.length == 1 && plain[0] == 0) return null;
            require(plain.length == 33 && (plain[0] == 1 || plain[0] == 2));
            if (onlyPending && plain[0] != 2) return null;
            return encode(Arrays.copyOfRange(plain, 1, 33));
        } finally {
            Arrays.fill(plain, (byte) 0);
        }
    }

    // Compare with the previous local reference while holding the same
    // monitor as every other device operation. A stale reply cannot clear a
    // newer session. Only the caller with a confirmed server retirement clears.
    private static boolean change(Backend local, Object args, String method) throws Exception {
        boolean clear = method.equals("clear"), pending = method.equals("retire");
        Map<?, ?> map = clear || pending ? fields(args, "expected") : fields(args, "expected", "reference");
        String expected = !clear && !pending && map.get("expected") == null ? null : opaque(map.get("expected"));
        String next = clear ? null : pending ? expected : opaque(map.get("reference"));
        if (!Objects.equals(load(local), expected)) return false;
        // An old exchange callback must not resurrect a disconnected grant.
        if (expected == null && local.read() != null) return false;
        if (retiring(local)) return pending || (clear && persist(local, expected, null, false));
        if (clear) return false;
        require(pending || !Objects.equals(expected, next));
        return persist(local, expected, next, pending);
    }

    private static boolean persist(Backend local, String expected, String next, boolean pending) throws Exception {
        byte[] aad = domain(local);
        Cipher encoder = Cipher.getInstance("AES/GCM/NoPadding");
        encoder.init(Cipher.ENCRYPT_MODE, local.wrappingKey(expected == null));
        encoder.updateAAD(aad);
        byte[] iv = encoder.getIV();
        require(iv != null && iv.length == IV_BYTES);
        // A tombstone preserves the installation and storage key on disconnect.
        byte[] plain = next == null ? new byte[]{0} : ByteBuffer.allocate(33).put((byte) (pending ? 2 : 1))
                .put(Base64.getUrlDecoder().decode(next)).array();
        byte[] sealed;
        try {
            sealed = encoder.doFinal(plain);
        } finally {
            Arrays.fill(plain, (byte) 0);
        }
        require(sealed.length == plain.length + 16);
        local.write(ByteBuffer.allocate(IV_BYTES + sealed.length).put(iv).put(sealed).array());
        require(Objects.equals(load(local), next) && retiring(local) == pending);
        return true;
    }

    // One Android process hosts this channel. The separate research and
    // Replay services cannot register it. Encryption is not a rollback fence,
    // so the server must still retire spent handles and recheck revocation.
    static synchronized Object invoke(Backend local, String method, Object args) throws Exception {
        switch (method) {
            case "proof": return proof(local, args);
            case "installation": require(args == null); return installation(local);
            case "load": require(args == null); return load(local);
            case "retiring": require(args == null); return retiring(local);
            case "retire":
            case "store":
            case "clear": return change(local, args, method);
            default: throw new IllegalArgumentException("unsupported_operation");
        }
    }
}
