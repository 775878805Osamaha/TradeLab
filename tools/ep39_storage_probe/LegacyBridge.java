package lab.guarded;
import android.content.Context;
import com.it_nomads.fluttersecurestorage.ciphers.DefaultStore;

final class LegacyBridge {
  static byte[] seal(Context context, byte[] value) throws Exception {
    return DefaultStore.reopen(context).encrypt(value);
  }
}
