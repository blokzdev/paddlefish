# Releasing

GitHub Actions builds both apps on every push. The files are under **Actions → the latest run → Artifacts**:

- `paddlefish-android`: install `app-arm64-v8a-release.apk` on almost any phone.
- `paddlefish-windows`: `Paddlefish-Setup.exe`, the installer.

## Publishing a version

1. Raise `version:` in `pubspec.yaml`, and say what's new in `docs/CHANGES.md`. Merge that into `main`.
2. Tag that commit and push the tag: `git tag v1.0.0 && git push origin v1.0.0`.

CI runs every check first and then publishes the release. The names of the files never change, so
`https://github.com/blokzdev/paddlefish/releases/latest/download/Paddlefish-Setup.exe` is always the newest. The Android
app is among them once there is a key (below).

The website shows the version it finds when it is built. To have it built after every release, make a deploy hook for
`main` in Vercel (**Settings → Git → Deploy Hooks**) and add its address on GitHub as the secret `SITE_HOOK`.

## Windows says it doesn't know the publisher

It does so for every installer without a paid certificate, until enough people have used it. The Microsoft Store signs
what it offers and is free to join, so that is the way to be rid of the warning.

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
