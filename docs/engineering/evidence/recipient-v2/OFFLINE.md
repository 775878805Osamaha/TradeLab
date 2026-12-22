# Phone enrollment review at dd5d9b0bfd9022db534ec28163523ea1e55ffa87

The complete [receiver](phone_receiver.py) and [enrollment check](enroll_check.py) match the d6aa4eb2 files byte for byte. The sender and tests do not run on the phone.

- The two entry points require a terminal and reject getpass echo fallback. Enrollment takes the passphrase twice. Existing enrollment calls the round trip without generating a replacement.
- The only child executable is openssl. No shell, network client, cloud path, telemetry or scheduled task. genpkey and req consume stdin, cms consumes a separate pipe. No password in process arguments or environment. Secrets do exist in local process memory.
- The private home directory .tradelab-ep39-receiver is created exclusively with 0700. OpenSSL writes encrypted RSA-3072 PEM with umask 077. The public certificate lasts 30 days. Local sample and ciphertext use a temporary subdirectory. Only a random inert sample is written in plaintext. The separate proof command reads the receipt and ciphertext and prints a digest.
- Enrollment prints the public certificate file verbatim. Trust only a clean private directory and share only the single certificate block. Stop on unexpected existing files, altered output or warnings. Never send a directory, terminal log or passphrase.
- Download into a new private directory before entry. Disable connectivity, use trusted Termux binaries, a trusted keyboard, a minimal environment and Python -I -S -B. Default PATH, Python site hooks and inherited OpenSSL variables are outside the two files. Linux test restrictions are not automatically applied on Android. No claim about compromised runtime, input methods, backups or device security.

[15/15 Linux synthetic tests](https://github.com/775878805Osamaha/TradeLab/actions/runs/51145656191/job/157952558862) at dc968257547e6b7a037d734aef813f3e4a4cb41a. Socket control killed by SIGSYS. PTY enrollment, incorrect passphrase rejection and recovery preserved both files. No Samsung evidence.

Reproduce in this directory with python3 test_offline.py -v on Linux with libseccomp.so.2. The synthetic terminal child closes inherited nonstandard descriptors and installs a fatal syscall filter before exec. The control creates a socket without connecting. The other test checks echo flags, output, permissions, file inventory and unchanged hashes. The filter covers the calls enumerated in test_offline.py and is not a packet capture or universal sandbox.

Compare the public certificate fingerprint on the phone before issuing a fresh private inert challenge. Verify the one-time proof and recipient binding. No APK approval.
