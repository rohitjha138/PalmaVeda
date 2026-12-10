# Releasing PalmaVeda for £1.99

The code is free on GitHub. The paid version is the same app, signed by ANANTA System and installed from the
App Store with automatic updates. That convenience is what people pay for.

## What it costs you

The Apple Developer Program is about £79 a year. Join the App Store Small Business Program so Apple takes
15% instead of 30%. At £1.99 (VAT included in the UK) you keep roughly £1.40 a sale, so about 60 sales a year
cover the membership.

## iPhone and iPad app (App Store)

1. Enrol at developer.apple.com. Use your legal name or a company; this is the name shown as the seller.
2. In Certificates, Identifiers & Profiles, register the bundle ID `io.github.rohitjha138.palmaveda`.
3. In App Store Connect, create the app with that bundle ID, primary language English (UK), category Utilities.
4. Pricing: £1.99, all territories you want.
5. App Privacy: choose "Data Not Collected". Privacy policy URL: the PRIVACY.md page of this repository.
6. Export compliance: the app uses standard encryption (CryptoKit). Answer the questions in App Store Connect;
   apps that only use standard algorithms for securing their own traffic normally qualify for the exemption.
   Check Apple's current guidance when you submit.
7. In Xcode, set your Team on the PalmaVeda target, then Product → Archive → Distribute App → App Store Connect.
8. Review notes: explain that the app needs the free Mac companion, link the Mac download, and attach a short
   screen recording of pairing and mirroring. Reviewers can't test it without a Mac, so the video matters.

Screenshots needed: 6.9" iPhone and 13" iPad.

## Mac app (direct download, not the Mac App Store)

The Mac app posts mouse and keyboard events, scripts System Events and runs `pmset`. The Mac App Store sandbox
doesn't allow that, so it ships as a notarized download, free, from GitHub Releases.

1. Create a "Developer ID Application" certificate in your developer account.
2. Build and sign: `SIGN_IDENTITY="Developer ID Application: <your name> (<team id>)" ./scripts/build-mac.sh`
3. Notarize: `xcrun notarytool submit dist/PalmaVeda.dmg --keychain-profile <profile> --wait`, then
   `xcrun stapler staple dist/PalmaVeda.dmg`.

## Android

There is no Android app. A Google Play release would be a separate app written for Android.
