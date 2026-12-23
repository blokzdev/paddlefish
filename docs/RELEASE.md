# Releasing

GitHub Actions builds both apps on every push. The files are under **Actions → the latest run → Artifacts**:

- `paddlefish-android`: install `app-arm64-v8a-release.apk` on almost any phone.
- `paddlefish-windows`: unzip anywhere and run `paddlefish.exe`.

## Signing the Android app

Without a key, builds are signed with a throwaway one. They install, but Android will refuse to update one over another
from a different machine, and Google Play won't take them. Make a key once and keep it safe; losing it means losing the
ability to update the app.

```bash
keytool -genkey -v -keystore paddlefish.jks -keyalg RSA -keysize 4096 -validity 10000 -alias paddlefish
```

It comes with Java and Android Studio. Choose a long password of letters and digits, and use it for both the store and the
key if it asks twice. Never commit the key or its password.

**On GitHub**, add two secrets under **Settings → Secrets and variables → Actions**:

- `ANDROID_KEY`: what `base64 -w0 paddlefish.jks` prints. On Windows, in PowerShell:
  `[Convert]::ToBase64String([IO.File]::ReadAllBytes("$PWD/paddlefish.jks"))`.
- `ANDROID_KEY_PASSWORD`: the password.

From then on every build of `main` is signed with it.

**On your own computer**, put `android/key.properties` in place (git ignores it):

```
storeFile=/full/path/to/paddlefish.jks
storePassword=...
keyAlias=paddlefish
keyPassword=...
```

## Google Play

Play wants one bundle instead of an app per processor. With the key in place, the run on `main` has it as
`paddlefish-google-play`. To build it yourself: `flutter build appbundle --release`.

Raise both parts of `version:` in `pubspec.yaml` for every upload, such as `1.0.1+2`. Everything to fill in is in
[the store listing](STORE.md).
