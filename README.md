# Hatband

A privacy-first business card exchange application. No account, no server, no data collection.

It shows your contact details as a QR code, from the iPhone Lock Screen if you like, and remembers where you met the people you scan.

Named for the card Bloom keeps in his hatband in *Ulysses*, bearing the name of his other self, Henry Flower.

## Status

1.1.0, in TestFlight. 1.0.1 is on the App Store. The format library, its vectors, the iPhone app and the site at hatband.link all exist, and the app has run on a phone and been through TestFlight. What device testing showed is under Validation.

## Layout

| Path | Contents | License |
|---|---|---|
| `Packages/HatbandCore` | Model, HB1 codec, crypto, QR encoder. Swift package; builds on Linux and Apple platforms. | Apache-2.0 |
| `spec` | Test vectors for the wire format, which is specified below: `cards.json` is generated, `invalid.json` is the hand-written catalogue of maps every decoder must refuse. | CC-BY-4.0 |
| `site` | The static page at hatband.link. | GPL-3.0-or-later; the Jost faces it carries are OFL 1.1, `site/fonts/Jost-OFL.txt` |
| `Hatband`, `HatbandWidgets`, `HatbandMessages` | The iOS app, its Live Activity extension and its Messages extension. | GPL-3.0-or-later, see `COPYING.iOS` |

## Build and test

```
swift test --package-path Packages/HatbandCore          # core, Linux or macOS
brew install xcodegen && xcodegen generate              # writes Hatband.xcodeproj
xcodebuild test -project Hatband.xcodeproj -scheme Hatband \
  -destination "$(scripts/ios-destination.sh)"        # newest simulator that exists
node --test site/test/*.test.mjs                        # site
sh scripts/lint-boundaries.sh --no-stubs
sh scripts/lint-boundaries.sh --self-test               # the lint still catches a marker
sh scripts/bump-version.sh --self-test                  # the version patterns stay narrow
sh scripts/screenshots.sh                               # nine App Store screenshots, ~6 min
```

The app needs Xcode 27.3 and runs on iOS 26 and later. CI selects that Xcode by path on GitHub's `xcode-27` image and prints its version, rather than taking whatever the image defaults to, and builds with warnings as errors in every target. `project.yml` is the only source of the project: `Hatband.xcodeproj`, every `Info.plist` and every entitlements file are generated and never committed. CI lints the boundaries, generates, tests, and refuses any package beyond swift-crypto and swift-asn1. It also runs every Monday whether or not anything was pushed, so a runner image that moves under an idle repository is found by CI and not by the next release; Dependabot proposes action updates weekly, each pinned to a commit. The screenshot run has a scheme of its own so CI never takes it: it drives the app on a 6.9" simulator through the same UI anyone else uses, and the people it shows arrive as cards do, by URL and through the review sheet, so the app carries no seeding seam. The last two photograph the Messages extension rather than the app, because an iMessage app is listed separately on the store; its drawer only exists inside a conversation, and the simulator's own sample conversations survive the erase and supply one. `ITSAppUsesNonExemptEncryption` is false, on the publicly-available-source exemption.

## Releasing

One app record, one build stream. Every upload lands in TestFlight; a release is that same binary attached to an App Store version. There is no separate beta artefact to keep in step, and so no release branch — `main` is the only branch, and the version string is what separates testers from the public.

```
scripts/bump-version.sh 1.0.1                        # MARKETING_VERSION and the test that pins it
gh workflow run release.yml                          # a TestFlight build, and nothing else
git push -f origin HEAD:testflight                   # the same, for a pusher that cannot dispatch
git tag -s v1.0.1 -F notes.txt && git push --tags    # build, attach, submit for review
```

App Store screenshots go up the same way, by a push: `scripts/screenshots.sh` makes them on a Mac, and a commit that adds them under `appstore-screenshots/`, pushed to the `screenshots` branch, has `screenshots.yml` replace the version's iPhone and iMessage sets through `scripts/upload-screenshots.sh`. The PNGs live only on that branch.

`main` carries the version in flight until it ships. While a version is in review a dispatched build is a straight replacement for the one under review, so the bump waits; the moment a commit lands that is not part of that release, bump. If a version in review is rejected after `main` has moved on, withdraw it and submit the next one rather than patching it — version numbers are free and branches are not.

A tag whose name disagrees with `MARKETING_VERSION` is refused in the first seconds of the run, and so is a tag pushed while App Review already holds a submission, and so is one with no release note. The note is the tag message's **body**, so the file `-F` reads needs a subject line, a blank line, and then the note customers read — a one-paragraph file is all subject and no body, and would be refused. App Store Connect refuses a note on an app's first version and requires one on every version after. The build number is the commit count, raised to one above App Store Connect's highest whenever a branch or a shallow checkout would make the count fall short. Release is manual, so an approval does not ship itself.

Automatic signing on a fresh runner makes an Apple Development certificate each run. `release.yml` revokes the ones the API made before it archives, because the account holds only so many and the archive fails at the limit (2026-12-17); a development certificate signs nothing that ships, and one made by a signed-in Xcode is left alone.

`release.yml` archives with the same pinned Xcode that `ios.yml` tests with, and uploads with `xcrun altool`. `scripts/asc.sh` is the App Store Connect client the rest of it runs on: an ES256 JWT signed with `openssl`, because the machinery carries no more third-party code than the app does. `scripts/submit-release.sh --preflight 1.0.1` asks only whether a submission would be accepted, and `--dry-run` walks the whole chain and sends nothing.

A rejection leaves the submission holding unresolved issues, which is the developer's turn rather than Apple's, so it does not block the next release. Resolve what App Review asked for and re-run with `--resubmit` to send the same submission back; a tag naming a different version cancels the stuck one and opens a fresh submission by itself.

A new marketing version needs a fresh Beta App Review before external testers see it. The internal group never waits.

The one case that wants a branch is an urgent fix to a released version while `main` holds work that must not ship: `git switch -c release/1.0.x v1.0.0`, cherry-pick, bump, tag, merge back.

## App

- **Card.** Your selected persona as a QR code. Brightness rises while it shows and returns when you leave the card; the code hides while the screen is recorded. Share it as a hatband.link URL or a `.hatband` file, or print it as SVG, PNG or a PDF card. "What's in this QR" lists every field and the code's size on screen.
- **Profile and personas.** Fields commit through the library's normalizers, so nothing unnormalized is stored. A persona shares a subset of your profile under its own derived key and colour, or is an alias with a profile of its own. Key indices are never reused. `seq` rises only when a card's content changes.
- **Lock Screen.** "Share my card" runs a Live Activity for 30 minutes, 2 hours or 8, counting down and saying when it ends. Only the Lock Screen presentation carries the QR; the Dynamic Island, Watch, CarPlay and paired Mac show a hat glyph or a timer at most. The Home Screen widget is opt-in, comes small (and so in StandBy) or medium, switches persona with a tap, and reads one file in the App Group container: every persona's compact card, unsigned, under the same file protection.
- **Quicker ways in.** "Scan a card" sits above the tab bar on every tab. Siri, Shortcuts and the Action button can show your card (any persona), start a scan, or share to the Lock Screen; Control Center and the Lock Screen get Scan and Share my card buttons, and a Lock Screen widget opens the scanner. A Focus filter lends a persona while that Focus is on and gives your own choice back when it ends. None of these expose the people you have scanned.
- **Messages.** Hatband appears in the Messages `+` menu. The card goes into the conversation as a bubble rather than a link, so nothing truncates it. A recipient with the app lands on the review sheet; one without gets hatband.link.
- **Scanning.** The camera reads QR codes: a Hatband card, or a vCard or MECARD contact, which is kept marked "Not signed" and never merged with a signed card. A screenshot goes through Vision, and so does a photographed paper card, read on the phone and then discarded. Every payload is screened field by field before you see it, and any field can be switched off before saving. Saving notes one reduced-accuracy fix, about a city. Forget deletes at once, with ten seconds to undo.
- **People and Where.** People sorts by recent, name, company or last met, groups by tag, company or event, and filters by tag or by a follow-up date that has come due; the follow-up date is kept on the phone and nothing notifies. Where groups meetings by day or by place. *Event mode* takes an event name once, and every card saved while it is on gets that place and tag filled in, still editable; a banner on the Card tab ends it.
- **Trust.** A person is pinned to the first key seen for their persona id. A later card updates the record only under that key with a higher `seq`; a different key is a warning and replaces nothing unless you accept it. A GPG certificate is kept only when it hashes to the card's fingerprint. A contact read from a vCard or MECARD QR or a paper card has no signature: it is kept as "Not signed", with where it came from, and never updates or is updated by a signed card, in either direction.
- **Storage and lock.** One SwiftData store in a Class A directory. Your own card is plaintext, so showing it never prompts; each scanned person is AES-GCM sealed under a Keychain key bound to their persona id. App lock, on by default, puts that key behind Face ID or the passcode. A record that will not open is skipped and named rather than hiding everyone; a database key that is gone for good leaves Settings able to remove the rows it sealed, and Erase never needs the key. Two files sit outside it in the App Group container, for the widget and the Messages extension; both are excluded from backups and both go when you erase. Neither extension can sign a card, because the seed never leaves the app.
- **Changing phones.** Two ways across, both off until you turn them on, asked about at onboarding and once after updating from 1.0. *Include in backup* puts the store, the database key, the seed and the persona-index counter into iCloud and encrypted computer backups (and Quick Start), so a restored phone has your card, its keys and your people; before 1.1 the seed stayed behind whatever the setting said. *Keep my identity in iCloud Keychain* writes one synchronizable item, `identity`: the seed, your profile, your personas with their key indices, your settings and the counter, with no people. Syncing the seed alone would not do: a persona recreated by hand gets a new index, so a new key, and everyone who has your card sees a key change. A new phone signed in to the same Apple Account offers "Continue as <name>" with the same keys. The seed and counter keep their own items on the phone, which is what it signs with; the synced item is a copy, kept current on every save, never overwritten unasked when it holds another phone's identity, and deleted from iCloud Keychain when you turn the option off or erase. A phone that arrives with your card but not your seed is offered Restore from export or a new identity that keeps your people, with the key-change warning that brings.
- **Export, import, erase.** A `.hatband-export` holds the seed, your card and every person, sealed under six EFF words or a passphrase of your own; Settings shows when the last one was made. Restore replaces; merge keeps the local seed and pins and takes the higher `seq`, and an imported card that does not verify, is unsigned under a pin, or carries another key is not taken. People, all of them or those with one tag, also export as a single unencrypted `.vcf`, behind a warning that says so. Erase deletes each Keychain key on its own, the iCloud Keychain copy included, then the activities, the widget file, the share-sheet temporaries and the store, and reports any key it could not delete.
- **What leaves the phone.** Nothing, unless you tap a button that names its host, with one exception you opt into: with *Keep my identity in iCloud Keychain* on, the `identity` item syncs through iCloud Keychain, end-to-end encrypted, whenever your card changes. With *Include in backup* on, your data rides in the backups iOS makes. The buttons: WKD, keys.openpgp.org, GitHub and Mastodon for key and link checks; Safari for a tapped link; Apple's map tiles when the Where tab opens. One ephemeral session: no cookies, 15 seconds, TLS 1.2, same-host redirects, 256 KB. `scripts/lint-boundaries.sh` keeps networking, storage, pasteboard, screen and location behind one file each and forbids `UserDefaults`, so `PrivacyInfo.xcprivacy` declares nothing.

## Validation

Measured on an iPhone 15 Pro, iOS 26.6.1, Xcode 26.6. Lock Screen symbols were read from a display calibrated against a ruler at the Live Activity's geometry: a 136 pt panel, 6 pt of padding, a two-module quiet zone.

| Card | Version | Module | Read at |
|---|---|---|---|
| Name only, the default | 5 | 0.50 mm | 10 cm |
| Two channels | 8 | 0.39 mm | 10 cm |
| The most the trim loop allows | 10 | 0.34 mm | 10 cm |
| The same with the URL prefix dropped | 9 | 0.36 mm | 10 cm |

The Camera app and Hatband's scanner read all four at 10 cm and none at 20. You hold the card out; it does not read across a table. The version-10 ceiling is never reached in practice, so dropping the URL prefix — the fallback the plan reserved — stays unused: it buys one version, no distance, and would cost the Camera app.

The codes carry the hat in a cleared square, 3.4 to 3.9 per cent of the symbol against the 15 per cent medium correction recovers. Every vector still decodes with it there, checked by hand on a phone: the automated cross-check cannot reach it, because zbar runs against the library and the hole is cut app-side, and Vision has no barcode detector in the simulator. What CI holds is the geometry, to the same 3.4–3.9 per cent printed here. Distance was measured before the hat existed and is not settled until it is measured again.

The Live Activity renders on the Lock Screen and under Always-On, the widget renders while locked, the Dynamic Island carries no card, and a universal link opens the app and its review sheet.

A 32 KB card is 52,452 characters as a URL, and both decoders read one back. Pasted as plain text it does not survive: the system's data detectors linkify `hatband.link` and drop the fragment. "Share as link" shares a `URL` rather than a string, which the receiving app keeps whole.

Google Safe Browsing listed hatband.link as a phishing site four days after the domain was registered, so Chrome and Safari both put an interstitial in front of every card link. Nothing on the page is what it was flagged for; a new domain that decodes a stranger's name, photo and telephone number out of an opaque blob in the URL and hands over a `data:` vCard is a shape a classifier knows, and it is not wrong about the shape. The domain was verified in Search Console and the listing reported on 2026-09-09; it has since been lifted, and card links load clean. The page carries a description and no longer asks not to be indexed.

Two faults only a phone found, both of them a thing that looked like chrome. A share sent as a file was refused by Signal's share extension for a PNG, an SVG and a PDF while it accepted a `.hatband` through the same code, so shares hand over their bytes instead: every one of them already held those bytes, and the file was a second copy of something the app had. And the hat above and to the left of a code in a Messages balloon is Messages drawing this app's icon there, over the top-left finder pattern — the mark a scanner looks for first, and not something error correction recovers. The balloon's image now carries a blank down its leading edge wider than that badge, which clears a disc in the corner at any height and costs the symbol no modules at all.

Not tested: iPhone 12 through 14, and scanning a Lock Screen end to end, which needs a second camera.

## Wire format (HB1)

A card is a CBOR map with small integer keys, encoded deterministically (RFC 8949 §4.2.1). It travels three ways:

- **QR**: `https://hatband.link/#1<base32>` — a format tag and unpadded Base32 of the map. The fragment never reaches the host; the page at hatband.link decodes it in the browser.
- **File**: `.hatband`, the map behind the magic bytes `HB1\0`.
- **Lock Screen**: the same URL form, restricted to the compact tier — name, up to two channels, persona id, key fingerprint — so it fits about QR version 10 at 23 mm.

Three forms sit behind those three ways. The Lock Screen tier is unsigned and carries a key fingerprint instead of a key. The in-app full QR is signed and drops the photo and the GPG certificate. The file form is signed and carries everything; its bytes travel as a `.hatband` file or in the URL fragment, which is why the table below marks the heavy fields "file and URL only".

| Key | Field | Type | Notes |
|---|---|---|---|
| 0 | flags | uint | bit 0 compact tier, bit 1 photo available, bit 2 alias card, bit 3 website is http |
| 1 | name | text | |
| 2 | company | text | |
| 3 | phone | text | E.164 |
| 4 | email | text | |
| 5 | website | text | host and path, no scheme |
| 6 | github | text | username |
| 7 | linkedin | text | slug after `/in/` |
| 8 | mastodon | text | `user@instance` |
| 9 | signal | bytes or text | 48-byte username link, or E.164 |
| 10 | calendly | text | path after `calendly.com/` |
| 11 | ssh | bytes | kind byte then raw key; RSA carries kind then SHA-256 fingerprint |
| 12 | gpg fingerprint | bytes | 20 (v4) or 32 (v6) |
| 13 | custom | array | `[label, value, kind]`; kind 0 text, 1 url, 2 email, 3 phone, 4 key |
| 14 | public key | bytes 32 | Ed25519, per persona |
| 15 | signature | bytes 64 | over the map without key 15, domain `hatband-card-v1` |
| 16 | persona id | bytes 8 | random; identifies re-scans |
| 17 | issued day | uint | days since 2020-01-01 |
| 18 | color | uint | palette index |
| 19 | key fingerprint | bytes 8 | compact tier only |
| 20 | photo | bytes | JPEG; file and URL only |
| 21 | seq | uint | update counter; a recipient accepts only a higher one |
| 22 | min reader | uint | lowest reader version that may show the card; this one is 1 |
| 23 | gpg key | bytes | binary certificate; file and URL only; must hash to key 12 |
| 24 | pronouns | text | free text; not on the Lock Screen tier |
| 25 | title | text | title or role at the company; not on the Lock Screen tier |

Readers ignore unknown keys but carry them through unchanged, so a signature over a newer card still verifies, and a new key never needs key 22: a 1.0 reader shows a 1.1 card without its pronouns and title and still verifies it. Key 22 is for a card an older reader would get wrong, and a reader refuses one above its own version (1) with "update Hatband". Keys 26 and up are reserved. Every form is signed over exactly its own content. A full card is about 256 bytes; the ceiling for any form is 32 KB. Vectors live in `spec/vectors`.

## Core

`Packages/HatbandCore` is the whole format and holds no UI. It builds on Linux, where its tests run first.

- **Codec.** Deterministic CBOR, decoded strictly: shortest forms, ordered keys, no tags or floats, text compared by bytes. Unpadded Base32. `Budget` reports the QR version a card needs — version 10 at medium correction is the Lock Screen ceiling, 25 the full-screen one, and a name-only card is version 5.
- **Crypto.** One 32-byte seed. Persona keys are HKDF-SHA256 of it, salt `hatband`, info `hatband/v1/persona/<index>`, derived on demand and never stored. Signing covers `hatband-card-v1` plus the canonical map; verification refuses small-order and non-canonical public keys. Exports are PBKDF2-HMAC-SHA256 at 600,000 rounds into ChaCha20-Poly1305, in a CBOR container whose header is authenticated. CryptoKit randomises Ed25519 signatures, so compare them by verifying, not by bytes.
- **QR.** An ISO 18004 encoder written for this project: segments, Reed–Solomon, every function pattern, masks scored by the reference N1–N4 rules. The URL prefix goes in a byte segment and the Base32 fragment in an alphanumeric one, at 5.5 bits per character.
- **Interop.** `Normalize` turns pasted input into stored forms and `CanonicalURI` renders them back as links. `SSHPublicKey` reads OpenSSH lines and writes `authorized_keys`, `allowed_signers` and randomart. `VCard` builds vCard 3.0. `ForeignContact` reads the cards other apps put in a QR code, vCard 2.1 to 4.0 (quoted-printable, character sets and all) and MECARD, and `PaperCardGuess` ranks guesses at the name, title, company, phones, emails and URLs in the text recognised off a paper card. Neither verifies anything: what they return is bounded, never repaired, and goes through the same `FieldValidator` screening as a scanned card. Everything parses Unicode scalars rather than grapheme clusters, so a combining mark or joiner can neither hide a delimiter nor ride into a stored value. Hostnames follow IDNA 2008's shape.
- **Validate.** Every scanned field passes `FieldValidator` under `Limits.qr` or `Limits.file` and comes back `ok`, `warning` or `reject`. Nothing is repaired. Rejected: controls, bidi controls, format and default-ignorable characters, values with no visible base, IP addresses in any spelling, `mailto` headers other than subject and body, and links outside https, http, mailto, tel, acct and OPENPGP4FPR. Hosts are judged label by label: a label whose every letter has an ASCII twin is a homograph and is refused naming the ASCII it imitates; a label keeping a letter no ASCII host has is an honest IDN and is only warned. That is the app. The page at hatband.link carries no confusables table, so it takes a blunter rule instead: any `xn--` host is shown exactly as written and is never a link. An honest internationalised domain is therefore not tappable there either — it still displays, and a reader can see what it says.
- **Vectors.** `spec/vectors/cards.json` holds ten cards with their CBOR, URL, file bytes, signing bytes, keys and signatures, generated from the seed `00…1f` by `scripts/gen-vectors.sh`. Run it on Linux only; CI regenerates it there and fails on drift. `spec/vectors/invalid.json` is the other half: thirty-one malformed maps every decoder must refuse and the error each must name, read by this package and by the site, so a reason added to one implementation and not the other fails a test rather than drifting quietly. It is hand-written and nothing generates it — malformed bytes are a specification, not a derivation.

## Security

- **Assets.** Your card; the people you scanned and where you met them; your signing seed.
- **Adversaries.** A bystander photographing your Lock Screen. A thief with your phone, locked or unlocked. A contact who turns hostile. A hostile card. Anyone who can read a backup.
- **Mitigations.** The Lock Screen shows a compact card, name only by default, that expires; mirrored views carry no card at all. Received cards live in a Class A store, sealed under a key the app lock guards, and stay out of backups unless you opt in. Every scanned payload is parsed strictly and screened for hidden characters, look-alike domains and disallowed links before you see it; nothing opens by itself. An update is accepted only when signed by the pinned key with a higher sequence number, and an unsigned contact is kept apart from signed cards. Nothing leaves the phone unless you tap a button that names where it goes, with one exception you opt into: *Keep my identity in iCloud Keychain* syncs your seed, profile, personas and settings, never your people, end-to-end encrypted through iCloud Keychain. With it on, anyone who controls your Apple Account and a trusted device can sign as you; that is the price of a new phone continuing as you, and it is off until you choose it.
- **Non-goals.** A jailbroken or already compromised phone. Someone who photographs your card and keeps it: that is what a card is for.

Report a vulnerability privately at https://github.com/davidemerson/hatband/security/advisories/new. The site's `security.txt` points here.

## Privacy

Hatband collects nothing. There is no Hatband server, no account, and no analytics,
cookies, trackers or third-party SDKs; the app links no code it did not write except
Apple's own. Nothing about you reaches the developer, who has no way to learn that you
installed it.

Your card, your signing seed, the people you have scanned and where you met them stay on
your phone. Received cards live in a Class A store sealed under a key the app lock
guards. Nothing leaves the phone unless you tap a button that names where it goes, with
one exception you choose: "Keep my identity in iCloud Keychain" keeps your card, your
personas, your settings (an event name, while event mode is on) and your signing seed in iCloud Keychain, end-to-end encrypted by Apple and
updated whenever your card changes, so a new iPhone can continue as you. The people you
have scanned never go there. Separately, "Include in backup" lets your card, your seed,
the people you have scanned and the key that opens them into your iCloud and computer
backups; Apple can read an iCloud backup unless Advanced Data Protection is on. Both are
off until you turn them on.

Four permissions, each asked for at the moment it is used and none of them required:

- **Camera**, to read a card's QR code or the text of a paper card. Frames and photos are read on the phone and discarded.
- **Contacts**, write-only, when you add someone you scanned. Hatband writes the card in
  front of you and never reads your contacts.
- **Location**, reduced accuracy, when you save a scanned card and choose to note where
  you met. It stays on the phone.
- **Face ID**, to unlock the people you have scanned.

hatband.link carries the card after the `#`, which browsers never send to a server. The
page reads it with JavaScript in your browser and can fetch nothing: its
Content-Security-Policy forbids it. What the host sees is what any web server sees — an
address, a user agent, a time — never the card, never who is on it. Access logging is off.

Crash and performance reports from MetricKit stay on the phone; About lists them and you
choose whether to share one. The App Store's own download and crash reporting is Apple's,
not Hatband's, and is aggregate.

Questions: d@nnix.com.

## Site

hatband.link is two static pages, the card reader and `contribute`. The reader decodes the card from the URL fragment, which browsers never send, verifies the signature with WebCrypto and offers Add to contacts as a vCard. It is a port of the core's rules, not a looser cousin: it refuses the same malformed maps (`spec/vectors/invalid.json`), small-order and non-canonical Ed25519 keys, IP-address hosts in any spelling, and anything hidden behind percent-encoding, and it shows an ECDSA SSH key only when the point is on its curve. Its vCard is the app's, less one thing: an `xn--` host goes into the note as text rather than becoming a link. It loads nothing from anywhere: the script, the styles and the Jost typeface are all in the file, and the Content-Security-Policy admits the first two by hash and the rest only as `data:`. The host sees a request's address, user agent and time, never the card.

Hosting is a private S3 bucket behind CloudFront with logging off, described in `infra/site.yaml`.

```
node site/build.mjs                             # inlines site/src, writes the CSP hashes
infra/deploy-stack.sh                           # creates the stack
TEAMID=JKXH9239G4 sh scripts/deploy-site.sh     # uploads and invalidates
```

The build output is committed, and CI checks it is current. The page fetches nothing at all: the script, the styles, the Jost faces and the hat in the tab are every one of them inline, and the Content-Security-Policy admits no other source.

## License

GPL-3.0-or-later for the app, with the App Store permission in `COPYING.iOS`. Components carry their own license as listed above. Contributions are accepted under the Developer Certificate of Origin: sign off your commits.
