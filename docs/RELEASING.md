# Releasing UsageTracker

Everything here is manual. Nothing in this repo publishes, uploads, or creates a
release for you.

## 0. Before your first release

Two things are already decided in this repo: confirm they are what you want,
and do not change them casually once `v0.1.0` is out.

1. **License.** MIT, with `Copyright (c) 2026 rxssula` in `LICENSE`. The app's
   `NSHumanReadableCopyright` defaults to `Copyright © 2026 rxssula. All rights
   reserved.` in `scripts/build-app.sh` (override with `COPYRIGHT`). Keep the
   two consistent if you ever edit them, and change the license before tagging
   `v0.1.0` rather than after — changing it later is awkward for anyone who
   already downloaded.
2. **Bundle identifier.** Already set: `com.rxssula.UsageTracker` is the default
   in `scripts/build-app.sh` (`BUNDLE_ID="${BUNDLE_ID:-...}"`), so a plain
   `scripts/package.sh` ships under it. The env var still overrides it if you
   ever fork the app under another identity.

   **Do not change it after the first public release.** The id is how macOS
   identifies the app: changing it makes the system treat a new build as a
   different app, so LaunchServices registers a second copy, the system's per-app
   state (window state, login item, notification settings) starts over, and users
   can end up with both versions side by side. The app itself keeps no
   preferences — providers are detected from existing sign-ins on every launch —
   so nothing in-app is lost, but the churn is still worth avoiding. Treat the id
   as permanent once `v0.1.0` is out.

The icon is generated, not hand-drawn: `Resources/AppIcon.icns` is built from
`scripts/make-icon.swift`, and `scripts/build-app.sh` copies it to
`Contents/Resources/AppIcon.icns` and sets `CFBundleIconFile` to `AppIcon`.
To change the icon, edit the drawing code and re-run:

```sh
swift scripts/make-icon.swift
```

That regenerates every iconset size, rebuilds the `.icns` with `iconutil`, and
overwrites `Resources/AppIcon.icns`. Commit the new `.icns` along with the
script change. (Add `swift scripts/make-icon.swift --preview <path.png>` to
also write a contact sheet with the 1024/128/32/16 renders on light and dark
backgrounds.)

## 1. Versioning

- `VERSION` at the repo root holds the marketing version (`CFBundleShortVersionString`).
  It starts at `0.1.0`. Bump it before each release (see `## 7`).
- `CFBundleVersion` defaults to the git commit count, so every release gets a
  strictly increasing build number for free. Override with `BUILD_NUMBER` if you
  need a specific value (do not reuse one for a different build of the same
  version).
- `LSMinimumSystemVersion` is read from `Package.swift` so the bundle and the
  package can never disagree.

## 2. Apple Developer Program

Notarization requires a **paid** Apple Developer Program membership
(99 USD/year, <https://developer.apple.com/programs/>). A free Apple ID can sign
ad-hoc only, which cannot be notarized. Skip to `## 8` if you are shipping
unsigned for now.

## 3. Create a Developer ID Application certificate

1. In Xcode: **Settings → Accounts**, add your Apple ID, select the team, then
   **Manage Certificates… → + → Developer ID Application**. That puts the
   certificate and its private key in your login Keychain.
   (Or on <https://developer.apple.com/account/resources/certificates/list>:
   **+ → Developer ID Application**, upload a CSR from Keychain Access
   → Certificate Assistant → *Request a Certificate From a Certificate
   Authority*, download the `.cer`, and double-click it.)
2. Confirm it is usable for signing:

   ```sh
   security find-identity -v -p codesigning
   ```

   You want a line like
   `"Developer ID Application: Your Name (TEAMID)"`.
3. That exact string, quotes included, is your `DEVELOPER_ID`.

## 4. Store notarization credentials once

Create an app-specific password for your Apple ID at
<https://appleid.apple.com> → **Sign-In and Security → App-Specific Passwords**
(not your normal account password), then:

```sh
xcrun notarytool store-credentials "usagetracker-notary" \
  --apple-id "you@example.com" \
  --team-id "TEAMID" \
  --password "abcd-efgh-ijkl-mnop"
```

`usagetracker-notary` is the profile name; call it whatever you like and use the
same value for `NOTARY_PROFILE`. Verify the profile works:

```sh
xcrun notarytool history --keychain-profile "usagetracker-notary"
```

The password is stored in your login Keychain, so the environment variables below
only need the profile name, never the password.

## 5. Set the environment for a signed release

Put these in your shell profile or export them in the terminal you release from:

```sh
export DEVELOPER_ID="Developer ID Application: Your Name (TEAMID)"
export NOTARY_PROFILE="usagetracker-notary"
# BUNDLE_ID is already com.rxssula.UsageTracker; export it only to override
```

`DEVELOPER_ID` changes signing behaviour in `scripts/build-app.sh`:

| `DEVELOPER_ID` | What it does |
| --- | --- |
| unset | ad-hoc signature (`codesign -s -`). Fine for running locally. Not distributable. |
| set | `codesign --options runtime --timestamp` with the hardened runtime, which is what notarization requires. |

No entitlements file is used, and none is needed. The hardened runtime only
restricts things this app does not do: it loads no plugins or JIT code
(`com.apple.security.cs.*` exceptions unneeded), it is not sandboxed
(`com.apple.security.network.client` etc. unnecessary), and it reads the
Keychain by running `/usr/bin/security` as a separate Apple-signed process
rather than through the Keychain API (so no `keychain-access-groups`). Add an
entitlements file only if the app later starts using AppleEvents, an embedded
helper binary, or the Keychain API directly.

## 6. Build, package, notarize

```sh
scripts/package.sh     # builds, writes dist/UsageTracker-<version>.zip and .dmg
scripts/notarize.sh    # submits, waits, staples, signs the dmg, submits again, verifies
```

`package.sh` produces:

- `dist/UsageTracker-<version>.zip` — `ditto -c -k --keepParent --norsrc
  --noextattr`. Build products carry a `com.apple.provenance` extended
  attribute, and `ditto` turns xattrs into AppleDouble `._*` entries, which
  break the signature for anyone who extracts the zip with `unzip` instead of
  `ditto` ("a sealed resource is missing or invalid"). The script runs
  `xattr -cr` first as **best effort only** — on current macOS provenance is
  re-applied after it is removed. The real guarantee is `--noextattr`;
  **do not drop that flag.** A check after zipping fails the build if any
  `._*` entry appears, so both steps are covered by a backstop.
- `dist/UsageTracker-<version>.dmg` — read-only compressed image containing the
  app and an `/Applications` symlink for drag-to-install.

Both are printed with their sizes and SHA-256 digests.

`notarize.sh` refuses to run unless `DEVELOPER_ID` and `NOTARY_PROFILE` are set
and the app is actually Developer ID signed. Gatekeeper checks the app and the
disk image separately, so notarization takes **two submissions**:

1. submit the zip, which contains the app:
   `xcrun notarytool submit dist/UsageTracker-<version>.zip --keychain-profile "$NOTARY_PROFILE" --wait`
2. `xcrun stapler staple build/UsageTracker.app`
3. re-create both artifacts from the stapled app
   (`SKIP_BUILD=1 scripts/package.sh`), so the distributed copies carry the
   ticket. Re-zipping a stapled app is fine: the ticket is a file inside the
   bundle (`Contents/CodeResources`), not part of the code signature, and
   repackaging does not invalidate it. `notarize.sh` re-validates it with
   `stapler validate` after repackaging.
4. sign the disk image itself, since an image has its own signature:
   `codesign --force --timestamp --sign "$DEVELOPER_ID" dist/UsageTracker-<version>.dmg`
5. submit the dmg, then `xcrun stapler staple` it — without its own submission
   the staple, `spctl -t open` and `stapler validate` on the image would all
   fail
6. validate everything: `codesign --verify --strict` and
   `spctl -a -t exec` on the app, `spctl -a -t open --context
   context:primary-signature` on the dmg, and `xcrun stapler validate` on both

The SHA-256 digests printed last are the final, discoverable artifacts — the zip
from step 1 was rebuilt in step 3, so only these digests match what you upload.

If notarization is rejected, read the log it links to:

```sh
xcrun notarytool log <submission-id> --keychain-profile "$NOTARY_PROFILE"
```

The most common cause is signing without `--options runtime`, which notarization
requires. This repo signs the app that way whenever `DEVELOPER_ID` is set, and
`notarize.sh` refuses a build that is not Developer ID signed, so a plain
`scripts/package.sh` followed by `scripts/notarize.sh` in the same shell is
enough. If you edit the `codesign` call in `scripts/build-app.sh`, keep
`--options runtime` and `--timestamp`.

## 7. Tag the release

```sh
# bump VERSION first, e.g. 0.1.0 -> 0.1.1
printf '0.1.1\n' > VERSION
git add VERSION
git commit -m "Release 0.1.1"
git tag -a v0.1.1 -m "UsageTracker 0.1.1"
git push origin main --follow-tags
```

Then rebuild and re-notarize: the version inside the bundle must match the tag.

## 8. Create the GitHub release (by hand)

With the GitHub CLI, after `git push`:

```sh
gh release create v0.1.1 \
  dist/UsageTracker-0.1.1.zip \
  dist/UsageTracker-0.1.1.dmg \
  --title "UsageTracker 0.1.1" \
  --notes "First public release."
```

Or in the web UI: **Releases → Draft a new release**, choose the tag, and attach
both files from `dist/`. Paste the SHA-256 lines from `package.sh` into the
notes so people can verify their download.

**Check the artifacts you are about to upload**, run from the repo root:

```sh
shasum -a 256 -c <<'EOF'
<sha256>  dist/UsageTracker-0.1.1.zip
<sha256>  dist/UsageTracker-0.1.1.dmg
EOF
```

**Check a download instead**, run from the folder it landed in (`cd ~/Downloads`),
with the `dist/` prefix removed from the paths:

```sh
cd ~/Downloads
shasum -a 256 -c <<'EOF'
<sha256>  UsageTracker-0.1.1.zip
<sha256>  UsageTracker-0.1.1.dmg
EOF
```

`notarize.sh` does not touch GitHub; publishing stays a deliberate step.

## 9. If you skip notarization

An ad-hoc signed, quarantined download looks broken to normal users. When they
open the dmg and drag the app to Applications, macOS 15+ says:

> "UsageTracker" is damaged and can't be opened. You should move it to the Trash.

Nothing is damaged; the quarantine flag plus no notarization ticket produces that
message. Users have to do one of:

- **System Settings → Privacy & Security**, scroll down, click **Open Anyway**
  for UsageTracker, then confirm. (Right-click → **Open** on the app also works
  on some versions, but the "damaged" wording usually defeats it.)
- Or in Terminal, after copying the app to `/Applications`:

  ```sh
  xattr -dr com.apple.quarantine /Applications/UsageTracker.app
  ```

That is a bad first-run experience and worth the 99 USD/year if you expect
strangers to install this. If you publish unsigned anyway, say so plainly in the
release notes and include the `xattr` line.

## 10. Optional Homebrew cask

Once a notarized dmg is on a release, a cask is a few lines. Test locally first:

```ruby
# Casks/usagetracker.rb
cask "usagetracker" do
  version "0.1.1"
  sha256 "REPLACE_WITH_DMG_SHA256"

  url "https://github.com/USER/REPO/releases/download/v#{version}/UsageTracker-#{version}.dmg"
  name "UsageTracker"
  desc "Menu bar app showing AI usage limits"
  homepage "https://github.com/USER/REPO"

  app "UsageTracker.app"
end
```

```sh
brew install --cask ./Casks/usagetracker.rb
```

Replace `USER/REPO`, the version, and the digest (take it from `package.sh`
output) every release. Homebrew expects unsigned/not-notarized casks to be
installed with `--no-quarantine`; shipping a notarized dmg avoids the caveat
entirely. To publish it, open a pull request against
<https://github.com/Homebrew/homebrew-cask> — for that they require a notarized
app and a versioned download URL that stays stable, which this layout gives you.

## 11. Release checklist

- [ ] `LICENSE` holder and `NSHumanReadableCopyright` still agree (`rxssula`, 2026)
- [ ] bundle id unchanged (`com.rxssula.UsageTracker`) — never changed after a public release
- [ ] `VERSION` bumped, committed, tagged `v<version>`
- [ ] `DEVELOPER_ID` and `NOTARY_PROFILE` exported
- [ ] `scripts/package.sh` ran and printed both artifacts + digests
- [ ] `scripts/notarize.sh` finished with `spctl` saying **accepted** and
      `source=Notarized Developer ID`
- [ ] dmg mounted, app launched from it once, menu bar item appears
- [ ] release created by hand with both files and the digests in the notes

## What remains local

`build/` and `dist/` are gitignored. `.opencode/` (agent session data) is
gitignored. Never commit either.
