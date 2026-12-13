# NovaCall

Offline Flutter call journal for Android (API 23+) and iOS (14+). This is a test build. Use sample data until you have tested on your own hardware.

## Usage

- Android users can tap Import, review the explanation and grant call history access. Android or the installer may restrict this permission. Each import reads up to 1,000 recent incoming, outgoing, missed and rejected calls. Repeat imports preserve local edits. Entries deleted permanently can reappear on reimport.
- On either platform, tap Log call to enter a number, name, type, date, duration and notes. Tap a row to edit it. Star, search, filter and review totals or top callers. The phone button opens the system dialing flow.
- Standard journal edits, Trash and restore affect the journal only. No recovery of previously erased device data, live caller identification, background monitoring or iOS system history access.
- The menu exports a password-protected .nova file using AES-256-GCM and PBKDF2-HMAC-SHA256 with 600,000 iterations. Backups include Trash. Restore replaces the journal. Store the password separately. Losing it makes recovery impossible. Local JSON is in the app sandbox without additional app-level encryption. No app server or analytics. Device backups and external file providers may retain copies. Journal limit is 5.9 MB of JSON.

## Build and validation

Use Flutter 3.35.7, Android SDK 36, JDK 17 or 21. For iOS use macOS and Xcode with a valid signing team.

    flutter pub get
    flutter analyze
    flutter test
    flutter build apk --release --target-platform android-arm64
    flutter build ios --release --no-codesign

Android release configuration uses development signing. Configure your own private signing key before distribution. The separately supplied ARM64 test APK was assembled with Flutter AOT, Kotlin, Android SDK packaging tools and a temporary test key after Gradle plugin resolution failed. It may need uninstalling before switching signing keys. Back up first.

Before launch test permission denial and revocation, duplicate imports, low storage, restart persistence, file picker cancellation, restore with correct and wrong passwords, large text, incoming calls and dialing on real devices. Verify signing, iOS provisioning, privacy disclosures and Google Play call-log eligibility. A permission prompt alone does not establish Play eligibility. See [Play policy](https://support.google.com/googleplay/android-developer/answer/10208820).

## Android 1.1.0

Open the three-dot menu and choose Phone history. Review read access and tap a visible number. Change number, time, duration or type, review the original and proposed values, then choose Update phone. Android must grant restricted read and write permissions. The installer or device may prevent access. This is a test build, not an approved Play default handler.

Updates target a single existing row using its device ID and original values. The app reads the record back before reporting success. It cannot change carrier records or another device. Journal backup does not undo phone edits. Use a nonessential test call and verify it in the system Phone app. Reimporting after a phone edit may create a separate journal entry.
