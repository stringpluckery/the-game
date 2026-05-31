# SETUP_MOBILE.md — one-time Android export setup

These steps run **once** on the PC. After they're done, building an APK is
a one-click operation in the Godot editor (or one command on the CLI).

## What you need

1. **Java JDK 17** (Adoptium Temurin or Oracle)
2. **Android SDK Platform Tools + Build Tools + Platform 34**
3. **Android export template** (Godot)
4. **A debug keystore** (Godot can generate one for you)
5. **USB debugging on your phone** (in Developer Options)

## Step 1 — Install Java JDK 17

Download Temurin 17 from <https://adoptium.net/temurin/releases/?version=17>
and run the installer. Default options are fine. The JDK ends up at
something like `C:\Program Files\Eclipse Adoptium\jdk-17.0.x.7-hotspot\`.

Verify:

```pwsh
java -version
```

Should print `openjdk version "17...".

## Step 2 — Install Android SDK

You have two reasonable options:

**Option A — Android Studio (heavy, easy):**
1. Download from <https://developer.android.com/studio>
2. Install with defaults — it bundles the SDK.
3. SDK ends up at `C:\Users\<you>\AppData\Local\Android\Sdk`.

**Option B — Command-line tools only (lighter):**
1. Download `commandlinetools-win-*.zip` from
   <https://developer.android.com/studio#command-line-tools-only>
2. Unzip to `C:\Android\cmdline-tools\latest\` (the `latest\` subfolder
   matters — Android tools insist on it).
3. Open a terminal in that folder, accept licenses + install SDK packages:

```pwsh
.\bin\sdkmanager.bat --sdk_root="C:\Android" --licenses
.\bin\sdkmanager.bat --sdk_root="C:\Android" "platform-tools" "build-tools;34.0.0" "platforms;android-34"
```

Either way, **note the SDK root path** (`C:\Users\...\Sdk` or `C:\Android`).

## Step 3 — Point Godot at the JDK + SDK

Open the editor at `tools\Godot_v4.6.3-stable_win64.exe`.

`Editor → Editor Settings → Export → Android`:

- **Java SDK Path** → the JDK install root (e.g.
  `C:\Program Files\Eclipse Adoptium\jdk-17.0.x.7-hotspot`)
- **Android SDK Path** → the SDK root from Step 2

Save settings.

## Step 4 — Generate a debug keystore (one-time)

Godot 4 needs a keystore to sign debug APKs. Open a PowerShell in any
folder and run:

```pwsh
& "C:\Program Files\Eclipse Adoptium\jdk-17.0.x.7-hotspot\bin\keytool.exe" `
  -keyalg RSA -genkeypair -alias androiddebugkey `
  -keypass android -keystore debug.keystore -storepass android `
  -dname "CN=Android Debug,O=Android,C=US" -validity 9999 -deststoretype pkcs12
```

Save `debug.keystore` somewhere persistent (e.g. `D:\Claude Projects\The Game\keystore\debug.keystore`).

Back in Godot: `Editor Settings → Export → Android → Debug Keystore` →
point at `debug.keystore`. Keystore user: `androiddebugkey`. Password:
`android`.

## Step 5 — Install Godot Android export template

In Godot editor: `Editor → Manage Export Templates → Download and Install`.

This grabs the templates that match your Godot version (4.6.3).

## Step 6 — Verify the Android preset exists

Open `Project → Export`. There should already be an **Android** preset
(committed in `export_presets.cfg`). It targets `arm64-v8a` and exports
to `build/the-game-debug.apk`.

Click **Export Project** → save to the path above.

If everything is configured, an APK appears in `build/`.

## Step 7 — Enable USB debugging on the phone

On your Android phone:
1. `Settings → About phone` → tap **Build number** 7 times to unlock
   developer options.
2. `Settings → System → Developer options` → enable **USB debugging**.
3. Plug into the PC; tap **Allow** on the popup that appears.

Verify:

```pwsh
# Path may vary — point at the SDK's platform-tools folder
& "C:\Android\platform-tools\adb.exe" devices
```

Your phone should show as `device`, not `unauthorized`.

## Step 8 — Install the APK on the phone

```pwsh
& "C:\Android\platform-tools\adb.exe" install -r .\build\the-game-debug.apk
```

App appears in your phone's launcher as **The Game** (renameable in the
export preset's `package/name` field).

## After all this is done

Future builds are:

```pwsh
.\tools\Godot_v4.6.3-stable_win64.exe --path . --export-debug "Android" build\the-game-debug.apk
& "C:\Android\platform-tools\adb.exe" install -r .\build\the-game-debug.apk
```

Or all-in-one Godot CLI flag: `--export-debug "Android"` will build and
optionally install if you pair it with adb.

## Known caveats

- The project uses **Forward+ on PC** and **Mobile renderer on Android**
  (configured in `project.godot`). Mobile renderer disables SDFGI and
  some volumetric fog features, but everything else (PBR + normal maps +
  shaders + GPUParticles3D) carries.
- The **[T] hotkey** for deck switching has a touch-friendly equivalent:
  the **DECK** button in the bottom control strip.
- HUD font sizes are not yet bumped for mobile — readable on phones ≥
  6" screens, might be tight on smaller ones. Adjust in
  `scripts/BottomPanel.gd` (`_mk_label` font sizes) if needed.
- The Vulkan + Forward+ shader (post-process) may behave differently on
  mobile GPUs; if you see render artifacts, that's likely it.

## Troubleshooting

- **"Java not found"** → `JAVA_HOME` not set. In Editor Settings →
  Export → Android, the Java SDK Path takes priority. Set it there.
- **"Cannot find SDK"** → check Android SDK Path in editor settings.
- **APK fails to install** → either signed with the wrong keystore, or
  USB debugging not enabled. Check `adb devices`.
- **App crashes on launch** → check Godot's editor output for the export
  step. Usually missing template version.
