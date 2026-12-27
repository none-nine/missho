<div align="center">

<img src="images/readme/icon.png" alt="Missho icon" width="160">

<h1>Missho（密書）<br><sup><sub>Ninja Secret Letter</sub></sup></h1>

<img src="https://img.shields.io/badge/macOS-13%2B-1F2D4D?logo=apple&logoColor=white" alt="macOS 13 or later">
<img src="https://img.shields.io/badge/Android-13%2B-3DDC84?logo=android&logoColor=white" alt="Android 13 or later">
<img src="https://img.shields.io/badge/Swift-F05138?logo=swift&logoColor=white" alt="Swift">
<img src="https://img.shields.io/badge/Kotlin-7F52FF?logo=kotlin&logoColor=white" alt="Kotlin">
<a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL%20v3-blue" alt="License: GPL v3"></a>

Share copied text between your Android phone and your Mac.<br>Copy on one, paste on the other.

<hr>
<h3>🌐 English&nbsp;&nbsp;｜&nbsp;&nbsp;<a href="README.ja.md">日本語の説明はこちら</a></h3>
<hr>

<p>
  <img src="images/readme/android-register-en.png" alt="Pairing screen" height="400">
  <img src="images/readme/android-connected-en.png" alt="Connected screen" height="400">
</p>

</div>

## ✨ Features

### 🏠 Stays on your Wi-Fi

The two apps talk to each other directly. No online service, no account.

### 🔒 Encrypted

Everything is sent over TLS 1.3, and only between devices you have paired with a QR code.

### 📍 Only where you trust

Your Mac accepts connections only on networks you have marked as trusted.

### 📝 Text only

Images and files are not sent.

### 🔋 Easy on the battery

Your phone connects only while its screen is on and unlocked.

### 🔗 Reaches your Apple devices too

If you use Universal Clipboard between your Mac and your other Apple devices (iPhone, iPad and so on), text copied on Android can be pasted there too, with nothing extra to install. It also works the other way around.

Tested only with an iPad so far.

### 🥷 There is a ninja

*Missho* (密書) is Japanese for "secret letter". A ninja on your phone carries yours, and shows you how the connection is doing.

> [!IMPORTANT]
> **Missho is in beta**
>
> It has been tested on only a few devices, so testers are very welcome. These are the things I most want to know:
>
> - Does copying work on Android phones other than Pixel?
> - Does it run on macOS 27, or on an Intel Mac?
> - Does text reach an iPhone through the Mac, as it does with an iPad?
>
> Whether it worked or not, please let me know in [Issues](https://github.com/none-nine/missho/issues) or by message on X ([@NoneNine999](https://x.com/NoneNine999)). On Android, "Copy all" on the "About" screen gives you the version and phone model to paste in.
>
> **Please don't include copied text, Wi-Fi names or IP addresses.** Check that they don't appear in your screenshots either.
>
> - An update may require you to pair your devices again
> - There are no automatic updates. New versions are posted in [Releases](https://github.com/none-nine/missho/releases)
> - This is one person's hobby project. Replies may be slow, and I can't promise to add every request
> - This page was translated from Japanese. Corrections to the English are welcome too

## 📋 Requirements

|         | Requires            | Tested on                                                 |
| ------- | ------------------- | --------------------------------------------------------- |
| Mac     | macOS 13 or later   | macOS 26.5 (Apple silicon)                                |
| Android | Android 13 or later | Pixel 8a (Android 17), Android emulators (Android 13–16)  |

The Mac app is also built for Intel, but it has not been tested on a real Intel Mac.

Both apps are available in English and Japanese, and follow the language of your device.

> [!WARNING]
> Android (Missho:A) uses Android's Accessibility feature to notice when you copy something. As a security measure, some apps refuse to run while Accessibility is on for an app installed from outside a store. If that happens, turn off Accessibility for Android (Missho:A) while you use that app.
>
> **Turning off the sharing switch in Missho is not enough.**

## 🚀 Installation

### 💻 1. Install on your Mac (Missho:M)

1. Download `MisshoM.dmg` from [Releases](https://github.com/none-nine/missho/releases)
2. Open it and drag `MisshoM.app` to the Applications folder
3. Open `MisshoM.app`

macOS shows a warning the first time. See "If macOS shows a warning" below. The reason for the warning is explained near the end, in "Why the app isn't signed".

Once it is running, a scroll icon appears in the menu bar. If macOS asks about the following, please allow them.

- Incoming connections: depending on your firewall settings, macOS may ask the first time you open the app. Your phone can't connect unless you allow it. After you do, connecting can take about 10 seconds
- Access to your local network: without this, your phone can't find your Mac after the Mac's IP address changes

#### If macOS shows a warning

Only open a copy you downloaded from the Releases page above.

macOS 15 or later:

1. Open `MisshoM.app`. When you see "“MisshoM.app” Not Opened", click "Done" (not "Move to Trash")
2. Go to System Settings → Privacy & Security, scroll down, and click "Open Anyway"
3. If you are asked again, click "Open Anyway" (again, not the blue "Move to Trash" button), then approve with your Mac password or Touch ID

"Open Anyway" is shown only for about an hour after step 1. If you can't find it, start again from step 1.

macOS 13 and 14: in Finder, Control-click `MisshoM.app` and choose "Open", then "Open" again.

<details>
<summary><b>If it still won't open</b></summary>

If "Open Anyway" doesn't appear, or the app was moved to the Trash:

1. Download it again from Releases and put `MisshoM.app` in the Applications folder (don't open it yet)
2. Open Terminal and run the command below
3. Open `MisshoM.app`

```bash
xattr -dr com.apple.quarantine /Applications/MisshoM.app
```

macOS marks downloaded files as "needs checking". This command removes that mark from `MisshoM.app` only, and changes no other setting on your Mac. Because it skips a macOS check, use it only on a copy downloaded from the Releases page above.

</details>

You only need to do this once. You may have to do it again after installing a new version.

### 📱 2. Install on your phone (Missho:A)

On your phone, open [Releases](https://github.com/none-nine/missho/releases), then download and open the file named like `missho-0.9.1.apk` (the number is the version).

You may see these messages along the way.

- "Your phone currently isn't allowed to install unknown apps from this source": tap "Settings" and allow the app you downloaded with
- Google Play Protect recommends scanning the app: scanning sends the app to Google. To install without sending it, tap "More details" → "Install without scanning"

### 🤝 3. Pair them

First, connect your phone to Wi-Fi on the same network as your Mac.

**① On your Mac (Missho:M): show the QR code**

1. Click the scroll in the menu bar and open "Settings…"
2. Click "Trust Network and Pair Phone". A QR code appears

**② On Android (Missho:A): scan the QR code**

1. Open the app and tap "Scan QR code"
2. Point the camera at the QR code on your Mac

**③ On Android (Missho:A): turn on Accessibility**

1. Tap "Open settings" in the app. Android's Accessibility settings open
2. Choose "Missho:A" from the list and turn it on
3. If Android asks whether to allow Missho:A to have full control of your device, tap "Allow"

Android shows that same question for every app that uses Accessibility. Android (Missho:A) uses it only to notice when you copy something. It does not read what is on your screen.

When your phone says "Connected", you're done.

A QR code expires after 3 minutes. If yours has expired, show a new one on your Mac. Don't trust networks that strangers also use, such as those in cafés.

### If you can't turn on Accessibility

Android blocks Accessibility for apps installed from a file. Follow these steps on your phone to allow it. The same steps are in the app, under "Can't turn it on?".

1. In the Accessibility settings, tap "Missho:A" (you can tap it even if it is grayed out). When you see "Restricted setting" or "App was denied access", close the message
2. Open "App info" for Missho:A, tap "⋮" at the top right, and tap "Allow restricted settings"
3. Go back to the Accessibility settings, open "Missho:A" again, and turn it on

"⋮" doesn't appear until you have been refused once in step 1. On Android 13, it may also be missing depending on how you got there. If so, open Missho:A from the list under "Apps" in your phone's settings. Names may differ between Android versions and phones.

## 📖 Using Missho

Once paired, just copy and paste as usual.

If your devices aren't connected when you copy, the text is delivered the next time they connect, as long as that is within 2 minutes. You can change this time in the Mac's settings (0 means no limit).

### Mac (Missho:M)

| Icon                                                                             | Meaning                                                     |
| -------------------------------------------------------------------------------- | ----------------------------------------------------------- |
| <img src="images/readme/menu-on.png" alt="" width="32"> Filled scroll            | Ready to receive                                            |
| <img src="images/readme/menu-off.png" alt="" width="32"> Outlined scroll         | Stopped or starting up                                      |
| <img src="images/readme/menu-attention.png" alt="" width="32"> With a "!"        | Needs your attention. The reason is at the top of the menu  |

| To do this                                       | Do this                                                         |
| ------------------------------------------------ | --------------------------------------------------------------- |
| Choose whether Mac copies are sent automatically | "Send Automatically" in the menu                                |
| Send what you have copied now                    | "Send to Phone" in the menu                                     |
| Pause or resume                                  | "Stop" or "Start" in the menu                                   |
| Use Missho in another place                      | "Add Current Network" in Settings                               |
| Add or remove phones                             | "Pair Phone" or "View List…" in Settings (up to 10 phones)      |
| See the log                                      | "Open Log" in Settings                                          |

The Settings window:

<img src="images/readme/mac-settings-en.png" alt="Settings window of Missho:M on the Mac" width="380">

### Android (Missho:A)

| To do this                                      | Do this                                                                              |
| ----------------------------------------------- | ------------------------------------------------------------------------------------ |
| Pause or resume sharing                         | The large switch on the screen. You can also add a tile to Quick Settings            |
| Change to another Mac, or pair again            | "Pair with Mac again" in the menu                                                    |
| Stop using this Mac                             | "Unpair" in the menu                                                                 |
| See the log                                     | "Show log" in the menu                                                               |
| Hide Android's clipboard access messages        | "Clipboard access messages" in the menu. This hides them for every app               |

You can pair with one Mac. If you get a new phone, pair it again (pairing is not carried over).

## ❓ Troubleshooting

| Message or problem                             | What to check                                                                                                                                                         |
| ---------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| "Mac isn't responding"                         | Is the Mac asleep, or did you choose "Stop" in the menu? Once it is back, your phone reconnects by itself while you are using it (it tries about every 10 seconds)     |
| "Mac not found"                                | Is your phone on Wi-Fi on the same network as your Mac?                                                                                                               |
| "Can't verify Mac"                             | This is not the Mac you paired with, or the pairing is out of date. Scan the QR code again                                                                            |
| "Connected to a network you haven't trusted"   | You changed your router or moved somewhere else. If you trust this place, use "Add Current Network" in Settings                                                       |
| "Not allowed to read the clipboard"            | Choose "Allow in System Settings…" in the menu                                                                                                                        |
| "The certificate file is damaged"              | Choose "Recreate Certificate…" in the menu, then scan the QR code again on your phone                                                                                 |
| "Port … is in use by another app"              | Change the port number in Settings                                                                                                                                    |
| No message, but it won't connect               | Is Mac (Missho:M) blocked in the macOS firewall settings? If your phone uses a VPN, turn it off and try again                                                         |

## 🔒 Security

Copied text is encrypted and travels only between your Mac and the phones you have paired. It is not sent to anyone else, including the developer.

### How a connection is made

```
1. Mac   : checks that the connection comes from inside a trusted network
              ↓
2. Both  : encrypt the connection with TLS 1.3
              ↓
3. Phone : checks that the certificate fingerprint matches the paired one
              ↓
4. Mac   : checks that the phone has the right key
              ↓
5. Phone : checks that the Mac has the right key
              ↓
           Text can now be shared
```

If any one of these fails, the connection is closed before any text is sent.

### Pairing

- The QR code contains the address to connect to, the fingerprint (SHA-256) of the Mac's certificate, and a one-time secret (128 random bits). It does not contain the key used for everyday connections
- The secret expires after 3 minutes and works only once. Showing a new QR code cancels the previous one
- The Mac creates a separate key (256 random bits) for each phone and hands it over inside the encrypted connection. If you lose a phone, you can unpair just that one

### Connections

- **Encryption**: only TLS 1.3 is accepted; older versions are refused. New encryption keys are made for every connection, so even if someone records your traffic and later obtains the certificate's private key, past connections can't be decrypted
- **Checking the Mac**: the phone compares the Mac's certificate with the fingerprint from the QR code every time, and disconnects at once if it differs
- **Checking each other**: every time, the phone and the Mac prove to each other that they hold the key from pairing (HMAC-SHA256). The key itself is never sent. The calculation includes fresh random numbers and the certificate fingerprint, so neither replaying an old connection nor relaying one from the middle will work

### Who can connect

- The Mac accepts only connections from inside the same network, and only while it is on a trusted network. Anything else is refused before encryption even starts
- Each address can make up to 30 connections per minute
- Until a phone has been verified, the Mac accepts only the short messages needed to do so (up to 64 bytes each), and disconnects if that takes longer than 15 seconds. This keeps strangers from sending large amounts of data or holding connections open
- The phone only makes connections. It never waits for incoming ones
- The announcement that lets your phone find your Mac does not include the Mac's name or your user name

### Keys and pairing data

- **Mac**: the certificate, the phones' keys and the list of trusted networks are stored encrypted with AES-GCM. The key for this is tied to the Mac's Secure Enclave (a dedicated chip that never lets keys out), so the files can't be opened on another Mac (on Macs that have a Secure Enclave)
- **Phone**: the key is kept in the Android Keystore. It can be used for calculations, but not even the app itself can take it out
- Pairing data and settings of Android (Missho:A) are left out of backups and phone-to-phone transfers
- Touch ID or your Mac password is required before pairing or unpairing, changing the port number, or recreating the certificate ("Protect Important Changes" in Settings). macOS handles the password; Missho never sees it

### Copied text

- Copies marked as private are not sent. Many password managers add this mark
- Text that was copied too long ago (2 minutes by default) is not delivered
- Copied text is not saved to a file. The normal log keeps only things like times, results and character counts, never the text itself

### Permissions

- Accessibility lets Android (Missho:A) notice that the clipboard has changed. It receives only notices from Android's own system screens, and does not ask for permission to read what is on your screen
- The camera is used only to scan the QR code
- There are no ads, no usage tracking and no accounts

### Please keep in mind

- Passwords copied from an app that doesn't mark them as private are shared like any other text
- If you use Apple's Universal Clipboard, text that reaches your Mac may also reach your iPhone or iPad
- Trust only networks where you know who is using them, such as your home

If you find a security problem, please don't post it in a public Issue. Report it on GitHub under "Security" → "Report a vulnerability".

## 🧹 Uninstalling

**Mac**: turn off "Launch at Login" in Settings, quit the app, and delete these:

- `MisshoM.app` in the Applications folder (`~/Applications/MisshoM.app` if you built it yourself)
- `~/Library/Application Support/Missho` (pairing data)
- `~/Library/Preferences/io.github.none-nine.missho.plist` (settings)
- `~/Library/Logs/MisshoReceiver.log` (log)

**Phone**: uninstall Android (Missho:A).

## 🔧 For developers

| Folder     | Contents                                                                                                              |
| ---------- | --------------------------------------------------------------------------------------------------------------------- |
| `mac/`     | Mac (Missho:M), written in Swift. No external libraries                                                               |
| `android/` | Android (Missho:A), written in Kotlin. The only external library is ZXing, for QR codes (`android/lib/README.md`)     |

Comments in the code are in Japanese.

### Build and install

On the Mac, you need Xcode or the Command Line Tools. This installs to `~/Applications/MisshoM.app`.

```bash
./mac/build.sh install
```

For Android, you need Android Studio, plus Platform 35 and Build-Tools 35.0.0 from the Android SDK. Turn on USB debugging on your phone, connect it to your Mac, and run:

```bash
./android/app/build.sh install
```

### Tests

```bash
# These don't touch your Mac's real settings, files or clipboard
(cd mac && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --scratch-path .build/xcode)
(cd mac && swift build && ./build.sh trial)
python3 mac/Tests/link_test.py        # Connection. Python plays the phone
python3 mac/Tests/app_test.py         # Menu and settings
./android/app/build.sh test           # When the phone tries to reconnect
```

`./mac/build.sh universal` builds an app that runs on both Apple silicon and Intel (`mac/.build/universal/MisshoM.app`).

To look into a problem, `tools/debug.sh on` turns on a detailed log (off by default). **It also keeps the beginning of copied text**, so run `tools/debug.sh off` when you're finished. That deletes the detailed log too.

## 🍎 Why the app isn't signed

Missho is a free app made by one person without a budget. Signing by Apple and its check before release (notarization) require paid membership in the Apple Developer Program, so Missho doesn't have them. That is why macOS shows a warning the first time you open it.

The warning means "Apple hasn't checked this app". It doesn't mean malware was found. All the source code is public, so you can inspect it or build the app yourself.

## 📄 License

Copyright (C) 2026 NoneNine

| What                                                        | Terms                                                                                                                             |
| ----------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------- |
| Code and documents                                          | [GNU General Public License v3](LICENSE). If you share a modified version, you must also provide its source under the same terms  |
| The ninja and scroll artwork                                | [Separate terms](LICENSE-ART.md) (in Japanese). **If you share a modified version, replace the artwork with your own**            |
| ZXing (reads QR codes) and the Kotlin standard library      | [Apache License 2.0](android/app/assets/apache-2.0.txt)                                                                           |

There is no warranty.

<p align="center">
  <img src="images/readme/ninja.gif" alt="A ninja catching a scroll and waving" width="120">
</p>
