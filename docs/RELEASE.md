# Releasing

GitHub Actions builds both apps on every push. The files are under **Actions → the latest run → Artifacts**:

- `paddlefish-android`: install `app-arm64-v8a-release.apk` on almost any phone.
- `paddlefish-windows`: unzip anywhere and run `paddlefish.exe`.

## Signing the Android app

Without a key, builds are signed with a throwaway debug key. They install, but Android will refuse to update one over
another from a different machine, and Google Play won't take them. Make a key once and keep it safe; losing it means
losing the ability to update the app.

```bash
keytool -genkey -v -keystore paddlefish.jks -keyalg RSA -keysize 4096 -validity 10000 -alias paddlefish
```

To build locally, put `android/key.properties` in place (git ignores it):

```
storeFile=/full/path/to/paddlefish.jks
storePassword=...
keyAlias=paddlefish
keyPassword=...
```

Never commit the key or its passwords.

## Google Play

Play wants one bundle instead of an app per processor:

```bash
flutter build appbundle --release    # build/app/outputs/bundle/release/app-release.aab
```

Raise both parts of `version:` in `pubspec.yaml` for every upload, such as `1.0.1+2`. Everything to fill in is in
[the store listing](STORE.md).
