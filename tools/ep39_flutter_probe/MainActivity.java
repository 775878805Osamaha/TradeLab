package com.tradelab.storageprobe.flutter;

import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;
import com.google.crypto.tink.*;
import com.google.crypto.tink.aead.AeadConfig;
import com.google.crypto.tink.integration.android.AndroidKeystoreKmsClient;
import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;
import java.io.ByteArrayOutputStream;
import java.security.*;
import java.util.*;
import javax.crypto.KeyGenerator;
import static java.nio.charset.StandardCharsets.UTF_8;

public final class MainActivity extends FlutterActivity {
  private static final String ID = "com.tradelab.storageprobe.flutter";
  private static final String ALIAS = ID+".synthetic";
  private static final String RSA = ID+".FlutterSecureStoragePluginKey";
  private static final byte[] DATA = "synthetic-chart-session".getBytes(UTF_8);
  private static final byte[] AAD = "probe/v1".getBytes(UTF_8);
  private static void require(boolean ok) {
    if (!ok) throw new IllegalStateException();
  }
  private static String b64(byte[] bytes) { return Base64.encodeToString(bytes, Base64.NO_WRAP); }
  private static byte[] bytes(String s) { return Base64.decode(s, Base64.NO_WRAP); }
  private static void reject(Aead value, byte[] encrypted, byte[] aad) throws Exception {
    try { value.decrypt(encrypted,aad); }
    catch (GeneralSecurityException expected) { return; }
    throw new IllegalStateException();
  }
  private String runProbe(String op, String arg) throws Exception {
    require(ID.equals(getPackageName()) && android.os.Build.VERSION.SDK_INT == 33);
    KeyStore ks=KeyStore.getInstance("AndroidKeyStore");
    ks.load(null);
    require(ks.containsAlias(RSA));
    String pin = b64(MessageDigest.getInstance("SHA-256").digest(ks.getCertificate(RSA).getEncoded()));
    AeadConfig.register();
    boolean fresh = op.equals("create");
    if (fresh) {
      require(arg == null && !ks.containsAlias(ALIAS));
      KeyGenerator gen=KeyGenerator.getInstance("AES","AndroidKeyStore");
      gen.init(new KeyGenParameterSpec.Builder(ALIAS,KeyProperties.PURPOSE_ENCRYPT|KeyProperties.PURPOSE_DECRYPT)
          .setKeySize(256).setBlockModes("GCM").setEncryptionPaddings("NoPadding").build());
      gen.generateKey();
    } else require(op.equals("verify") && ks.containsAlias(ALIAS) && arg!=null);
    Aead wrapping = new AndroidKeystoreKmsClient().getAead("android-keystore://"+ALIAS);
    if (fresh) {
      KeysetHandle handle=KeysetHandle.generateNew(KeyTemplates.get("AES256_GCM"));
      ByteArrayOutputStream out=new ByteArrayOutputStream();
      handle.write(BinaryKeysetWriter.withOutputStream(out), wrapping);
      return pin+":"+b64(out.toByteArray())+":"+b64(handle.getPrimitive(Aead.class).encrypt(DATA,AAD));
    }
    String[] parts=arg.split(":");
    require(parts.length==3 && parts[0].equals(pin));
    KeysetHandle handle=KeysetHandle.read(BinaryKeysetReader.withBytes(bytes(parts[1])),wrapping);
    Aead value=handle.getPrimitive(Aead.class);
    byte[] ciphertext=bytes(parts[2]);
    require(Arrays.equals(value.decrypt(ciphertext,AAD),DATA));
    reject(value,ciphertext,new byte[]{1});
    byte[] damaged=ciphertext.clone();
    damaged[damaged.length-1]^=1;
    reject(value,damaged,AAD);
    require(Arrays.equals(value.decrypt(ciphertext,AAD),DATA));
    return "verified";
  }
  @Override public void configureFlutterEngine(FlutterEngine engine) {
    super.configureFlutterEngine(engine);
    new MethodChannel(engine.getDartExecutor().getBinaryMessenger(),"synthetic.storage")
        .setMethodCallHandler((call,result)->{
          try { result.success(runProbe(call.method,(String)call.arguments)); }
          catch (Exception e) { result.error("probe",e.getClass().getSimpleName(),null); }
        });
  }
}
