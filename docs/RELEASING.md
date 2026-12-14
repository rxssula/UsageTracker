# Releasing UsageTracker

Everything here is manual. Nothing in this repo publishes, uploads, or creates a
release for you.

The default release is **free**: an ad-hoc signed, unnotarized build published on
GitHub Releases. Section 2 is the whole flow. Section 3 explains what users see.
Section 4 is the optional paid notarized route, which changes only that first-launch
experience.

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
  It starts at `0.1.0`. Bump it before each release.
- `CFBundleVersion` defaults to the git commit count, so every release gets a
  strictly increasing build number for free. Override with `BUILD_NUMBER` if you
  need a specific value (do not reuse one for a different build of the same
  version).
- `LSMinimumSystemVersion` is read from `Package.swift` so the bundle and the
  package can never disagree.

## 2. Release a version

The free path. Nothing below needs an Apple account.

```sh
# 1. bump the version
printf '0.1.1\n' > VERSION

# 2. build, assemble, sign, package; writes the zip, the dmg and SHA256SUMS
scripts/package.sh

# 3. check exactly what is about to be published (see below)
(cd dist && shasum -a 256 -c SHA256SUMS)

# 4. commit and tag
git add VERSION
git commit -m "Release 0.1.1"
git tag -a v0.1.1 -m "UsageTracker 0.1.1"

# 5. publish
git push origin main --follow-tags
gh release create v0.1.1 \
  dist/UsageTracker-0.1.1.zip \
  dist/UsageTracker-0.1.1.dmg \
  dist/SHA256SUMS \
  --title "UsageTracker 0.1.1" \
  --notes-file dist/release-notes.md
```

If the repo has no remote yet, add one first (this is the only step that needs the
real owner and repository name):

```sh
git remote add origin git@github.com:USER/REPO.git
```

The notes file is written by hand. It goes in `dist/` because that directory is
gitignored, so it cannot be committed by accident. It needs two things:

- the digest block from `dist/SHA256SUMS`, so people can verify what they downloaded;
- the first-launch instructions, or a link to **Install** in `README.md`, because
  macOS will block the app until the user approves it.

In the web UI the same step is **Releases → Draft a new release**, choose the tag, and
attach the zip, the dmg and `SHA256SUMS`.

### What `package.sh` produces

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
- `dist/SHA256SUMS` — the two lines above, with paths relative to `dist/`, so
  `cd dist && shasum -a 256 -c SHA256SUMS` works as-is. This is the file users
  download next to the artifacts.

All three are printed with their sizes and SHA-256 digests at the end of the run.

### Check before you publish

```sh
# the checksums match the files on disk
(cd dist && shasum -a 256 -c SHA256SUMS)
```

The signature check that matters is on the app after extraction, because that is
what a user ends up with. Extract the zip twice — once with `ditto`, once with
`unzip`, since some tools use the latter — and verify both:

```sh
T=$(mktemp -d)
ditto -x -k dist/UsageTracker-0.1.1.zip "$T/a"
unzip -q dist/UsageTracker-0.1.1.zip -d "$T/b"
codesign -dv "$T/a/UsageTracker.app" | grep -E 'Format|Signature'
codesign --verify --strict "$T/a/UsageTracker.app"
codesign --verify --strict "$T/b/UsageTracker.app"
rm -rf "$T"
```

`Format=app bundle with Mach-O universal (x86_64 arm64)` and `Signature=adhoc` are
what you want. Both `--verify` calls must pass; if the `unzip` one fails, the
AppleDouble guard in `package.sh` has regressed.

`spctl -a -vv -t exec` on the app prints **rejected**. That is correct for this
release model, not a bug — see the next section.

## 3. What users get from an unnotarized build

This build is ad-hoc signed (`codesign --sign -`) and not notarized. Apple's notary
service only accepts Developer ID signatures, so an ad-hoc build cannot be notarized
at all (<https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution>).

Once the zip or dmg is downloaded it carries `com.apple.quarantine`, and macOS
refuses to launch it the first time. The dialog has no Open button. Since macOS
Sequoia (15) there is also no Control-click or right-click override: Apple removed it
(*"users will no longer be able to Control-click to override Gatekeeper when opening
software that isn't signed correctly or notarized"*, Apple Developer News, 6 August
2024). The only route is **System Settings → Privacy & Security → Open Anyway**,
then authenticating — the button stays for about an hour after the blocked attempt
(<https://support.apple.com/guide/mac-help/mh40616/>).

Two details worth knowing when you write release notes:

- **"is damaged and can't be opened" is not what this build produces.** That message
  means the code signature is broken — a corrupt download, or an archive whose
  AppleDouble entries overwrote files during extraction. A valid ad-hoc build is
  refused with a "cannot be verified" / "not notarized" style warning instead. If a
  user reports "damaged", ask them to re-download or extract with `ditto`; it is not
  fixed by Open Anyway.
- **The approval is per build.** The exception is recorded against the build's code
  directory hash in the system policy database, so a new release is a new hash and
  macOS may ask again. Say so in the release notes.

The other route, for anyone who would rather not touch System Settings:

```sh
xattr -dr com.apple.quarantine /Applications/UsageTracker.app
```

That removes the attribute that triggers the check, so the app launches with no
prompt. It is a genuine Gatekeeper bypass and worth being explicit about in the docs
rather than hiding: it skips the first-run malware check for a download the user has
not verified. `README.md` presents it as the fallback, not the instructions.

A checksum is the only provenance a user can check without building the app, which is
why `SHA256SUMS` is published with every release.

To confirm the quarantine claim yourself, on a copy (never the only copy) of
`build/UsageTracker.app`:

```sh
cp -R build/UsageTracker.app /tmp/t.app
xattr -w com.apple.quarantine "0081;$(printf %x $(date +%s));Safari;" /tmp/t.app
gktool scan /tmp/t.app     # fails: "not signed by a distributor that meets ... requirements"
xattr -dr com.apple.quarantine /tmp/t.app
gktool scan /tmp/t.app     # "Scan completed and software is allowed by system policy."
```

`gktool` is the check that tracks the launch decision. `spctl -a` reports the
distribution policy instead and keeps saying `rejected` either way, which is why it is
not a useful signal for this release model.

## 4. Optional: notarized releases (99 USD/year)

Notarization does not change anything about the app; it only removes the first-launch
warning. Skip this section entirely if the free path is good enough.

You need a **paid** Apple Developer Program membership (99 USD/year,
<https://developer.apple.com/programs/>). A free Apple ID can sign ad-hoc only, and
that cannot be notarized. Apple's fee waiver does not help here either: it requires a
nonprofit, accredited educational institution or government entity and explicitly
excludes individuals and sole proprietors
(<https://developer.apple.com/support/fee-waiver/>).

### 4.1 Create a Developer ID Application certificate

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

### 4.2 Store notarization credentials once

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

### 4.3 Set the environment for a signed release

Put these in your shell profile or export them in the terminal you release from:

```sh
export DEVELOPER_ID="Developer ID Application: Your Name (TEAMID)"
export NOTARY_PROFILE="usagetracker-notary"
# BUNDLE_ID is already com.rxssula.UsageTracker; export it only to override
```

`DEVELOPER_ID` changes signing behaviour in `scripts/build-app.sh`:

| `DEVELOPER_ID` | What it does |
| --- | --- |
| unset | ad-hoc signature (`codesign -s -`). Free path. Fine for local use and for GitHub Releases. |
| set | `codesign --options runtime --timestamp` with the hardened runtime, which is what notarization requires. |

No entitlements file is used, and none is needed. The hardened runtime only
restricts things this app does not do: it loads no plugins or JIT code
(`com.apple.security.cs.*` exceptions unneeded), it is not sandboxed
(`com.apple.security.network.client` etc. unnecessary), and it reads the
Keychain by running `/usr/bin/security` as a separate Apple-signed process
rather than through the Keychain API (so no `keychain-access-groups`). Add an
entitlements file only if the app later starts using AppleEvents, an embedded
helper binary, or the Keychain API directly.

### 4.4 Build, package, notarize

```sh
scripts/package.sh     # builds, writes dist/UsageTracker-<version>.zip, .dmg and SHA256SUMS
scripts/notarize.sh    # submits, waits, staples, signs the dmg, submits again, verifies
```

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

Step 4 rewrites the dmg after `package.sh` wrote `SHA256SUMS`, so `notarize.sh`
re-writes `dist/SHA256SUMS` once the image is stapled. The digests printed last are
the final, discoverable artifacts — the zip from step 1 was rebuilt in step 3, so only
these digests match what you upload.

Then use the same publish steps as section 2 (`git tag`, `gh release create` with the
zip, the dmg and `SHA256SUMS`). `spctl` should now say **accepted** with
`source=Notarized Developer ID`, and users see no first-launch prompt.

### 4.5 If notarization is rejected

Read the log it links to:

```sh
xcrun notarytool log <submission-id> --keychain-profile "$NOTARY_PROFILE"
```

The most common cause is signing without `--options runtime`, which notarization
requires. This repo signs the app that way whenever `DEVELOPER_ID` is set, and
`notarize.sh` refuses a build that is not Developer ID signed, so a plain
`scripts/package.sh` followed by `scripts/notarize.sh` in the same shell is
enough. If you edit the `codesign` call in `scripts/build-app.sh`, keep
`--options runtime` and `--timestamp`.

## 5. Homebrew

**There is no useful Homebrew distribution for an unnotarized build.** Three
separate changes say so:

- Homebrew applies macOS quarantine attributes to cask downloads itself, so Gatekeeper
  still checks the app: *"Homebrew applies macOS quarantine attributes to Cask
  downloads so Gatekeeper performs these checks instead of Homebrew bypassing them"*
  (<https://docs.brew.sh/Homebrew-Security-and-Supply-Chain>). A cask therefore
  reproduces the same first-launch prompt, with extra steps.
- The `--no-quarantine` escape hatch is gone. It was deprecated in Homebrew 5.0.0
  (*"as Homebrew does not wish to easily provide circumvention to macOS security
  features"*, <https://brew.sh/2025/11/12/homebrew-5.0.0/>) and is now rejected:
  `brew install --cask --no-quarantine …` fails with `Error: invalid option:
  --no-quarantine`.
- `homebrew/cask` will not take the cask. Official casks must pass Gatekeeper checks
  on a default macOS configuration (<https://docs.brew.sh/Acceptable-Casks>), and
  Homebrew 5.0.0 announced it would *"disable all Homebrew/homebrew-cask casks that
  fail Gatekeeper checks in September 2026"* — so an ad-hoc build is not eligible,
  and existing casks that failed those checks were scheduled for disabling from that
  date.

A personal tap (`USER/homebrew-tap`) is technically allowed, because third-party taps
are not audited the same way. It buys nothing and costs steps: since Homebrew 6.0.0
(11 June 2026) a non-official tap must be explicitly trusted before its code is loaded
(`brew tap USER/tap && brew trust USER/tap`, or install fully qualified —
<https://docs.brew.sh/Tap-Trust>), and the app is still quarantined, so the user still
has to approve it. A plain download is simpler and no less safe.

Local cask files are no longer installable either (`brew install --cask ./Casks/x.rb`
fails with *"No Cask with this name exists"*), so there is no local dry run worth
documenting.

If you later ship a **notarized** dmg, that changes: a cask is then a few lines,
`spctl` passes, and a pull request to `homebrew/cask` becomes viable.

```ruby
# Only for notarized releases.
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

## 6. Release checklist

Free release:

- [ ] `LICENSE` holder and `NSHumanReadableCopyright` still agree (`rxssula`, 2026)
- [ ] bundle id unchanged (`com.rxssula.UsageTracker`) — never changed after a public release
- [ ] `VERSION` bumped and committed
- [ ] `scripts/package.sh` ran and printed the zip, the dmg and `SHA256SUMS`
- [ ] `(cd dist && shasum -a 256 -c SHA256SUMS)` passes
- [ ] app extracted with both `ditto` and `unzip` passes `codesign --verify --strict`
- [ ] `codesign -dv` shows `Signature=adhoc` and `Mach-O universal (x86_64 arm64)`
- [ ] tagged `v<version>`, pushed with `--follow-tags`
- [ ] release created by hand with the zip, the dmg, `SHA256SUMS`, the digests in the
      notes, and the first-launch instructions (or a link to the README's **Install**)
- [ ] dmg mounted and the app dragged to `/Applications` on a clean account, to see the
      real first-launch flow the docs describe

Notarized release, in addition:

- [ ] `DEVELOPER_ID` and `NOTARY_PROFILE` exported
- [ ] `scripts/notarize.sh` finished with `spctl` saying **accepted** and
      `source=Notarized Developer ID`
- [ ] `dist/SHA256SUMS` regenerated after stapling the dmg (the script does this)
- [ ] `xcrun stapler validate` passes on both the app and the dmg
- [ ] dmg mounted, app launched from it once, no first-launch prompt appears

## What remains local

`build/` and `dist/` are gitignored, including `dist/SHA256SUMS`. `.opencode/` (agent
session data) is gitignored. Never commit either.