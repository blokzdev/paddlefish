# Releasing

GitHub Actions builds both apps on every push. The files are under **Actions → the latest run → Artifacts**:

- `paddlefish-android`: install `app-arm64-v8a-release.apk` on almost any phone.
- `paddlefish-windows`: `Paddlefish-Setup.exe`, the installer.

## What a change needs

Every change goes to `main` through a pull request with green checks. What else it needs depends on what it touches:

| Changed | Goes along, in the same pull request | Reaches people with |
| --- | --- | --- |
| The app: a fix or a feature | tests; a line in `docs/CHANGES.md` for the next version; the website's guide, if it describes this | a release |
| A text in the app | the same key in every `lib/l10n/app_*.arb` (a test notices), and `test/screens/languages_test.dart` | a release |
| How a screen looks | new pictures for the website (`tool/site/pictures.sh`) and the store (the top of `tool/store/render.js` says how), if it is on one | a release |
| The store's texts | `docs/STORE.md` **and** every language in `store/translations.txt` | Google Play, by hand; no release needed |
| The icon | `node tool/brand/render.js` makes every size, for the app, the installer and the store | a release, and Google Play by hand |
| The website | a look at it on a phone and a wide screen, light and dark | the merge itself |
| Permissions, or anything that touches the network or what is kept | `docs/PRIVACY.md` with its date, which is the page in the app and on the website, and **Data safety** in `docs/STORE.md` | a release, and Google Play by hand |
| What people may rely on, or who provides what | `docs/TERMS.md` with its date | the merge itself for the website, a release for the app |
| Flutter or a package | the whole test run, the app used by hand (`tool/try/try.sh`), and `tool/licenses.py` if PDFium or an Android library has a new version (a test notices) | a release |

When something is broken in a published version, it is fixed the same way, with a version of its own. A release is never
changed or taken back afterwards: people have it, and its number is used up.

## Publishing a version

**Before**

1. Raise `version:` in `pubspec.yaml`, both parts, such as `1.0.2+3`, and the version in `settings_page.dart` (a test
   compares them).
2. Say what's new in `docs/CHANGES.md`, in 500 characters, in words of the people who use it.
3. Read `docs/STORE.md` and `store/translations.txt` against what's new, and raise the version in `STORE.md`. The build
   stops without that.
   Then `python3 tool/guide_names.py`: it lists buttons that the website's guides name and the app no longer has. What the
   website and `docs/PRIVACY.md` say about new things goes in with this last change, since merging publishes it.
4. Merge into `main`, and wait until its own run is green.

**Publish**

5. On GitHub: [**Actions → Build**](https://github.com/blokzdev/paddlefish/actions/workflows/build.yml) → **Run
   workflow** → **Run workflow**. Say which version goes out, with the link to this run.
6. Have the website built again (below).

**After**

7. `python3 tool/check_release.py` takes every file as people get it, and checks that it is whole, signed with our key
   and of this version, and that the website names the version and leads to the files. All of it has to be right.
8. `python3 tool/store/changed.py v1.0.1`, with the version before, says which texts and pictures for Google Play
   changed. Those, and only those, are replaced in the owner's `Google Play/Store listing` folder and in the Play
   Console.
9. Hand over the bundle (`.aab`), which `check_release.py` left in `build/published/google-play`. It belongs in the
   owner's `Google Play/App bundles` folder, named after its version, and in the Play Console.
10. Say that it is out, that the buttons work, and what to upload to Google Play.

Claude does all of this by default, except what happens in the Play Console, which is the owner's. A failed check, a
file that isn't right, or any doubt about what the version contains is a reason to stop and ask.

The run repeats every check first, then makes the tag and publishes the release. A version that is out already is
refused. The names of the files never change, so
`https://github.com/blokzdev/paddlefish/releases/latest/download/Paddlefish-Setup.exe` is always the newest. The Android
app is among them once there is a key (below).

The website shows the version it finds when it is built. To have it built after every release, make a deploy hook for
`main` in Vercel (**Settings → Git → Deploy Hooks**) and add its address on GitHub as the secret `SITE_HOOK`. Without
that, choose **Redeploy** in Vercel after a release.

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

Play wants one bundle instead of an app per processor, and sends each device only the parts it needs. CI uses the app in
those parts too, on Android 16. With the key in place, every run on `main` has a download named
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

Every upload needs a higher number after the `+` of `version:` in `pubspec.yaml`. That is the one
Android compares. It's the same in our APKs and in the bundle, so that people can change over to Play. Everything to fill
in is in [the store listing](STORE.md).
