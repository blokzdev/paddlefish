# Releasing

GitHub Actions builds both apps on every push. The files are under **Actions → the latest run → Artifacts**:

- `paddlefish-android`: install `app-arm64-v8a-release.apk` on almost any phone.
- `paddlefish-windows`: `Paddlefish-Setup.exe`, the installer.

## Publishing a version

1. Raise `version:` in `pubspec.yaml`, and say what's new in `docs/CHANGES.md`, in 500 characters. Then read the store's
   texts against it (`docs/STORE.md`, and `store/translations.txt` for the other languages) and raise the version there too;
   the build stops without that. Merge into `main`.
2. On GitHub: [**Actions → Build**](https://github.com/blokzdev/paddlefish/actions/workflows/build.yml) → **Run
   workflow** → **Run workflow**.
3. Look at what came out: every file downloads, its SHA-256 is the one in `release.json`, and `apksigner verify
   --print-certs` names `CN=Paddlefish` for both Android files.
4. Have the website built again (below), and follow its download buttons to the new files.

Claude does all of this by default, and says so: which version goes out with the link to its run, then that it is out and
the buttons work. It also sends the link to the download for Google Play and says which texts or pictures changed there. A
failed check, a file that isn't right, or any doubt about what the version contains is a reason to stop
and ask.

It runs every check first, then makes the tag and publishes the release. A version that is out already is refused. The names
of the files never change, so `https://github.com/blokzdev/paddlefish/releases/latest/download/Paddlefish-Setup.exe` is
always the newest. The Android app is among them once there is a key (below).

The website shows the version it finds when it is built. To have it built after every release, make a deploy hook for
`main` in Vercel (**Settings → Git → Deploy Hooks**) and add its address on GitHub as the secret `SITE_HOOK`. Without that,
choose **Redeploy** in Vercel after a release.

## Windows says it doesn't know the publisher

It does so for every installer without a paid certificate, until enough people have used it. The Microsoft Store signs
what it offers and is free to join, so that is the way to be rid of the warning.

## Signing the Android app

Android only installs signed apps, and only updates one that was signed with the same key. Without a key of our own, builds
get a throwaway one: fine for trying them, useless for publishing. So the website offers no Android app until there is one.

**One key for the website and Google Play.** With two, someone who got the app here couldn't update it from Play, or the
other way round, without removing it first. Whoever has the key can publish updates in our name, so make it on your own
computer, and never send it to anyone, put it in a chat or commit it.

1. `keytool` comes with Java. If typing it does nothing, get Java with `winget install EclipseAdoptium.Temurin.21.JDK` and
   open a new window. Then, in PowerShell:

   ```
   keytool -genkeypair -keystore paddlefish.jks -storetype PKCS12 -keyalg RSA -keysize 4096 -validity 10000 -alias paddlefish -dname "CN=Paddlefish"
   ```

   Choose a long password of letters and digits. The name in the key (`CN=Paddlefish`) can be read by anyone who has the app
   and stays there for good, so it holds no person, company or place. Nobody checks it; what counts is the key.
2. Keep two copies, such as one in a password manager and one on a USB stick, each with the password. **If the key is lost,
   the app from the website can never be updated again.** Google Play could go on with its own copy (below).
3. On GitHub, add two secrets under **Settings → Secrets and variables → Actions**:
   - `ANDROID_KEY`: this command copies it, ready to be pasted:
     `[Convert]::ToBase64String([IO.File]::ReadAllBytes("$PWD/paddlefish.jks")) | Set-Clipboard`
     (on a Mac or Linux, `base64 -w0 paddlefish.jks` prints it).
   - `ANDROID_KEY_PASSWORD`: the password.

From then on, every build of `main` and every release is signed with it.

To sign on your own computer too, put `android/key.properties` in place (git ignores it):

```
storeFile=/full/path/to/paddlefish.jks
storePassword=...
keyAlias=paddlefish
keyPassword=...
```

## Google Play

Play wants one bundle instead of an app per processor. With the key in place, every run on `main` has a download named
`paddlefish-google-play` (**Actions → the run of the release → Artifacts**) with all that the Play Console asks for:

- `Paddlefish-1.0.1.aab`, the app, for **Test and release → Create new release**
- the texts, one file each, ready to paste. `docs/STORE.md` has them too, with a button to copy each
- the translations in one file, for **Import translations with AI** in the store listing
- the logo, the banner, and a folder of pictures for every kind of screen

**Give Play the same key.** By default, Google makes a key of its own. In the Play Console, open the settings of Play App
Signing for the app, choose **Change key** and provide a copy of ours, before the first release to open testing or
production. After that it's too late
([Google's instructions](https://support.google.com/googleplay/android-developer/answer/9842756)).

Google is starting to ask for a verified developer behind every app, also outside of Play. As of December 2026 that
concerns a few stores in a few countries, not downloads from a website; the rest of the world is announced for 2027. Add the
package name and the key to the verified account by then ([details](https://developer.android.com/developer-verification)).

Raise both parts of `version:` in `pubspec.yaml` for every upload, such as `1.0.2+3`. The number after the `+` is the one
Android compares. It's the same in our APKs and in the bundle, so that people can change over to Play. Everything to fill
in is in [the store listing](STORE.md).
