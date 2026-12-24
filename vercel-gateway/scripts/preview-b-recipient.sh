#!/bin/sh
# Offline Termux recovery recipient. No network, no signing or APK keys.
set -eu
umask 077
dir="$HOME/.tradelab-preview-b"
mkdir "$dir" || { echo "Already exists or inaccessible. No overwrite." >&2; exit 1; }
cd "$dir"
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:3072 -aes-256-cbc -out recovery-private.pem
openssl pkey -in recovery-private.pem -pubout -out recovery-public.pem
openssl pkey -pubin -in recovery-public.pem -outform DER -out public.der
openssl dgst -sha256 public.der
cat recovery-public.pem
