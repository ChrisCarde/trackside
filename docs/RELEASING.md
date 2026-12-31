# Release a version

Releases are built, signed and notarized on the maintainer's Mac. No signing keys are stored on GitHub.

## Each release

1. On `main`, give the top section of `CHANGELOG.md` the new version number. It becomes the release notes. Push, and wait for CI to pass.
2. Run:

   ```sh
   scripts/release.sh 0.2.0
   ```

   It tests, builds, signs and notarizes the app, tags the version, and leaves a **draft** on GitHub. Add `--dry-run` to build everything without committing, tagging or uploading.
3. Download the DMG from the draft and open the app once.
4. Press **Publish**. From then on, Trackside offers the update to everyone.

If a release turns out bad, publish a fixed one with a higher number. Deleting it doesn't help those who already have it.

## Version numbers

[SemVer](https://semver.org). Until 1.0, a new feature raises the middle number and a fix the last one. The version lives only in `Resources/Info.plist`, and the script sets it, together with a build number that goes up by one.

## Once per Mac

- **Certificate:** a "Developer ID Application" certificate in the keychain.
- **Notarization:** `xcrun notarytool store-credentials trackside` asks for the Apple Account, team and an [app-specific password](https://support.apple.com/102654).
- **Update key:** `security add-generic-password -a trackside -s "Trackside update key" -T "" -w` asks for the key and stores it. The matching public key is in `Info.plist`. Keep a backup outside the Mac, and never in this repository.

macOS asks each time a release uses the update key. Choose **Allow**, not Always Allow: every program running under your account could then sign updates, including the shell jobs of a GitLab Runner. Safest is a macOS account of its own for releases, without a runner.

If the certificate changes, keep the update key, and the other way round. Installed copies accept a change of one of them, not of both at once. After a change of the update key, they can take up to 20 days to accept updates again.
