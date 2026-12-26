# EP39 offline owner recovery

This helper is independent from the Android source. Receiver revision a2b83282132ba5255735da3ed8f331e77081a699. SHA-256 of receive39.py is c65c4e471c22e6aa434c4513494ff06d8d40d7693a13a77d83a5bfb71a918564.

Only after a successful protected run, keep the original ciphertext-only ZIP intact. Supply four arguments to receive39.py using isolated Python (-I -S -B) with trusted Termux binaries and umask 077. Arguments in order are the ZIP path, exact APK byte count, APK_SHA256 and MANIFEST_SHA256 authenticated separately from the ZIP. Keep the phone offline. The password prompt is local. Stop on any mismatch. Never copy the private folder, keystore, passphrase or decrypted bytes into chat.

The helper reconstructs the pinned canonical receipt, checks the recipient and ciphertext, decrypts inside a private temporary directory and checks the approved plaintext hash before an exclusive link into Termux home. It never starts installation. Only after verification, open the local file with the Android installer and choose Update. Cancel if asked to remove existing data or uninstall EP38.

No signed package has been tested by this helper at this checkpoint.
