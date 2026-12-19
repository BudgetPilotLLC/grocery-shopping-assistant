# PantryCents beta

Use the PantryCents scheme on the iMac. The current identifier is
com.budgetpilot.pantrycents. Confirm it belongs to the intended Apple team
before registering the app. Set PANTRYCENTS_TEAM_ID in the ignored
ios/Config/LocalAuth.xcconfig with the public Supabase key. Keep provider
and admin secrets out of Xcode. Release uses email authentication.

Select a generic iOS device, archive with automatic signing and validate
in Organizer. Confirm version and build number against App Store Connect.
Review privacy disclosures, export compliance, support contact and beta
review access before uploading. The unsigned rehearsal is for inspection only.

### Archive checks

From the iOS folder, run `python3 Tools/check_archive.py /path/to/PantryCents.xcarchive`
on the signed archive. For a rehearsal with CODE_SIGNING_ALLOWED=NO, append
`--unsigned-rehearsal`. The script checks packaged settings, assets, privacy
manifests, symbols and client key type. It cannot prove Apple team ownership,
test live credentials or replace Organizer validation. Keep Config/Release-Info.plist
aligned with PantryCents/Info.plist except for development sign-in providers.

## What to test

Send feedback through TestFlight or email support@edgebusinessventures.com. Include your iPhone model, iOS version and steps to reproduce the problem. Remove personal details from screenshots. Never send passwords or sign-in codes.

Sign up with email. Try signing in again, recovering your password and syncing a list on two devices. In Settings, select Demo and compare milk, eggs and chicken. A store missing an item should not win. Live Kroger prices depend on your ZIP and availability.

In Scan, try a barcode and a receipt with sharing off. Include the store, date and prices. Keep private information out of scans. If you want to contribute prices, enable automatic sharing and try a recent receipt from a listed Florida store. Scan it twice. Check that repeat lines are recognized and that free items do not appear as regular prices. Turn sharing off afterward. Use Done to clear the draft.

## App Store Connect handoff

- Feedback Email — support@edgebusinessventures.com
- Support URL — https://budgetpilotllc.github.io/grocery-shopping-assistant/support.html
- Privacy Policy URL — https://budgetpilotllc.github.io/grocery-shopping-assistant/privacy.html
- Terms — https://budgetpilotllc.github.io/grocery-shopping-assistant/terms.html

Beta description

Plan a shopping list, sync it across devices and estimate your grocery bill.
Check supported Kroger prices by ZIP or explore sample store comparisons in Demo.
Scan barcodes and receipts on your iPhone. Optional price sharing supports
a limited Florida pilot. Community prices may need review before appearing.

Review notes

Sign in with the email and password supplied in the private review fields.
A fresh account requires an email code. The review account is already verified.
Scanning requires camera access or a photo selected by the user. Leave sharing
off to test locally. A receipt scan can succeed even when no price is shared.
Avoid personal accounts and supply a separate disposable account for deletion tests.
Select Supabase in Settings. Enter ZIP 45202 and compare a dozen eggs and a gallon
of whole milk. Results depend on the local store. Verify the number of matched
items and the subtotal in Stores. No checkout is offered. Use Settings, Account,
Delete account to remove the test account and its lists.

Before distribution

- Confirm the development team owns com.budgetpilot.pantrycents and check
  0.1.0 build 1 against existing builds. Check the program membership, signing
  certificate and profile. Validate the signed archive in Xcode Organizer.
- Confirm the feedback email above and supply a reviewer contact. Confirm the public
  privacy, terms and support pages match the bundled text and load without login.
- Enter the privacy answers below in App Store Connect after confirming the signed
  build matches this review. Confirm export compliance separately.
- Smoke-test the signed build on an iPhone, including email recovery and sync.

## Internal testing checklist

- In App Store Connect use the Edge Business Ventures LLC team. Supply actual
  review contact details and a tested, non-admin login in private fields only.
  Do not submit the review notes until that login works. Leave export compliance
  unanswered until the release and SDK encryption use has been reviewed.
- Verify that the public site matches the bundled disclosures for recurring
  sharing and private matching. Account deletion must clear the sharing setting.
  Confirm Email Address, User ID, Other User Content, Purchase History, Coarse
  Location and Search History in the App Privacy questionnaire.
- Try denying camera access, choosing a photo, a missing branch, expired receipts,
  a network failure and a second account on the same phone. Use synthetic data.
  Verify no sharing under a different account. Reviewers use Scan > Manage prices
  > Receipt matching. A regular account should never see that link.
- A repeat count refers to price observations. It is not proof that an entire
  receipt was read. Identical lines for one store on one date may be combined.
  Check three paid/free pairs against the synthetic fixture in the iOS tests.

## Price coverage after beta

Keep the first pilot within the Supabase Free project. Start with staff-entered
shelf observations from one Florida market where collection is permitted.
Record store, date, UPC, package size, cents, promotion conditions and expiry.
Keep observations separate from live retailer results and private lists.
Review duplicates and mismatched sizes, label the observation date and exclude
expired or unverified prices from savings claims. Avoid collecting receipt images,
payment details or loyalty IDs. Check storage and request usage before expanding.

## Preflight on December 18, 2026

- The iMac last showed a Personal Team. Refresh Xcode accounts after membership
  activation and verify Edge Business Ventures LLC before changing the team.
  Do not distribute the unsigned rehearsal. Check the build number in App Store Connect.
- The public privacy, terms and support pages matched the reviewed source over HTTPS.
- Test a failed cloud load with a disposable account. The app should never
  automatically upload an empty or cached list in that state. Automatic saves
  resume after a successful load or explicit save. Preserve offline edits before
  manually loading the remote list. Verify that clearing a loaded list still syncs.

## App Store Connect privacy answers for 0.1.0 build 1

Reviewed December 18, 2026 for the email-only Release configuration. Select Yes
for data collection. Select App Functionality, linked to identity and no tracking
for each row. The privacy policy URL is listed above. There is no separate
privacy choices web portal. Leave the optional choices URL blank.

| Apple data type | What this build processes |
| --- | --- |
| Email Address | Account access, verification and recovery |
| User ID | Account, list ownership and submission limits |
| Other User Content | Synced list text, checked state and shared product labels |
| Purchase History | Optional receipt lines, promotions, dates and prices |
| Coarse Location | Shopping ZIP and selected store |
| Search History | Product searches and UPC queries that may appear in request logs |
| Other Diagnostic Data | Request errors, timestamps and network metadata for service protection |

Treat authenticated submissions and logs as potentially linked even where
published prices omit account details. The log answers assume retention beyond
the request. IP addresses are treated as troubleshooting data. No device
fingerprinting or precise location use was found in the app. Include recurring
receipt sharing even though the initial switch is optional.

- Receipt images, camera frames and full OCR drafts stay on the phone. Do not
  select Photos or Videos for this flow. The app does not request payment cards.
- The Google Sign-In bundle declares additional possible data types. Release
  omits its enable flag, client identifiers and URL scheme. Login, callback and
  sign-out paths are gated. No Google sign-in collection is expected for this
  configuration. Reassess before enabling a provider or changing dependencies.
- Support opens an external email composer. TestFlight feedback and crash reports
  use Apple's beta tools. There is no embedded support form or third-party crash
  reporter in this build. Revisit these answers if either is added.
- Store links open externally. No cross-app identifier or ad attribution SDK was
  found. Reassess if partners receive user-specific attribution or combine data
  for targeting. Confirm provider practices if the agreements or logging change.

This review covers source and packaged configuration. It does not certify provider
retention periods or replace checking the signed distribution archive. Run the
archive check again after selecting the organization team. Review any differences
before publishing the answers in App Store Connect.

[Apple privacy definitions and disclosure rules](https://developer.apple.com/app-store/app-privacy-details/)
