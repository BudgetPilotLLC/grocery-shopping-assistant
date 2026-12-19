# PantryCents beta

Use the PantryCents scheme on the iMac. The current identifier is
com.edgebusinessventures.pantrycents. Apple registered this ID for Edge Business
Ventures LLC (P653V38RMK), App Store Connect app 6849405882. Set
PANTRYCENTS_TEAM_ID to P653V38RMK in the ignored
ios/Config/LocalAuth.xcconfig with the public Supabase key. Keep provider
and admin secrets out of Xcode. Release supports email, native Sign in with Apple and Google through Supabase PKCE.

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

- Use the internal-only export option. Verify the signed IPA and embedded profile
  both include com.apple.developer.applesignin with Default. Check the signed
  application identifier against P653V38RMK.com.edgebusinessventures.pantrycents.
- Test cancel, re-entry and sign-out for Apple and Google on a real phone.
  Google returns through pantrycents://auth/confirm in the system authentication
  session. Only the initiating client holds the short-lived PKCE verifier.
- On My list, tap the location icon. Check denied access, a manual ZIP with a
  leading zero, approximate location, Cancel and Save. Verify that prices reset
  only on a changed ZIP. The menu next to location holds store and sample options.


Send feedback through TestFlight or email support@edgebusinessventures.com. Include your iPhone model, iOS version and steps to reproduce the problem. Remove personal details from screenshots. Never send passwords or sign-in codes.

Sign up with email. Try signing in again, recovering your password and syncing a list on two devices. In Settings, select Demo and compare milk, eggs and chicken. A store missing an item should not win. Live Kroger prices depend on your ZIP and availability.

In Scan, choose Scan privately instead to add groceries without submitting prices. Then use Scan & upload receipt with a recent receipt from a supported Florida store. Include the header and date. Expect Upload complete after confirmation. Check that a second scan skips existing groceries, checked items stay checked and BOGOs stay out of regular pricing.

## App Store Connect handoff

- Feedback Email — support@edgebusinessventures.com
- Support URL — https://budgetpilotllc.github.io/grocery-shopping-assistant/support.html
- Privacy Policy URL — https://budgetpilotllc.github.io/grocery-shopping-assistant/privacy.html
- Terms — https://budgetpilotllc.github.io/grocery-shopping-assistant/terms.html

Beta description

Plan a shopping list, sync it across devices and estimate your grocery bill.
Use the location icon to set ZIP 32818. On Stores, verify the five Orlando chains and the Kroger lookup. Choose Good Homes Plaza under Publix. Add milk and eggs and check that prices refresh automatically. Verify missing prices stay unavailable, then switch branches and confirm that the previous branch’s prices disappear. Demo uses sample prices only.
Scan barcodes and receipts on your iPhone. Optional price sharing supports
a limited Florida pilot. Community prices may need review before appearing.

Review notes

Sign in with the email and password supplied in the private review fields.
A fresh account requires an email code. The review account is already verified.
Scanning requires camera access or a photo selected by the user. Choose Scan privately instead
to skip community price sharing. List names still sync. A receipt scan can succeed even when no price is shared.
Avoid personal accounts and supply a separate disposable account for deletion tests.
Select Supabase in Settings. Enter ZIP 45202 and compare a dozen eggs and a gallon
of whole milk. Results depend on the local store. Verify the number of matched
items and the subtotal in Stores. No checkout is offered. Use Settings, Account,
Delete account to remove the test account and its lists.

Before distribution

- Confirm the development team owns com.edgebusinessventures.pantrycents and check
  0.1.0 build 3 against existing builds. Check the program membership, signing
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
- Verify that the public site matches the bundled disclosures for per-upload
  sharing and private matching.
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

- The old Personal Team app uses a separate local container. Keep it installed
  until local data is accounted for. The organization build uses the same
  Supabase service. Use the same account to access synced lists.
- Xcode exported a distribution-signed IPA from the Release archive using
  automatic signing at export. Verify the exported app with codesign and check
  the application identifier, distribution authority and disabled debugging.
  Keep version and build number management explicit.
- The public privacy, terms and support pages matched the reviewed source over HTTPS.
- Test a failed cloud load with a disposable account. The app should never
  automatically upload an empty or cached list in that state. Automatic saves
  retry on foreground and after a network failure. Check that offline edits
  merge with remote additions after relaunch. Verify that clearing a loaded list still syncs.

## App Store Connect privacy answers for 0.1.0 build 3

Reviewed December 18, 2026 for the internal Release configuration. Select Yes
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
fingerprinting or precise location use was found in the app. Include receipt sharing even though the user can scan privately.

- Receipt images, camera frames and full OCR drafts stay on the phone. Do not
  select Photos or Videos for this flow. The app does not request payment cards.
- The Google SDK remains linked for development. Release uses Google in the
  system authentication session through Supabase, without the native Google SDK
  login or a Google URL scheme. Apple requests email only. Recheck the providers
  and scope of profile data stored in Auth before a public submission.
- Location is requested on demand with reduced accuracy. Apple resolves the
  location, and only the shopping ZIP is stored by the app. No background updates.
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
