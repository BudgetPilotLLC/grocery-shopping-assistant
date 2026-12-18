# Private price review

Run `node scripts/pricing-dashboard.mjs` to regenerate the local report at
`~/.pantrycents/pricing.html`. Keep the report private. It can contain local
ad leads and unmatched items. The optional `~/.pantrycents/anon-key` contains
the iOS project's public anon JWT only. Never put an elevated key here.
Without that file the generator creates an offline snapshot.

Sign in with your PantryCents password or select Email code and choose Send code.
The email option can create a new account after confirmation. Signing up
does not grant reviewer access. Use Refresh access after an operator
transfers the reviewer role to the verified account in pc_pricing.reviewers. The server checks the Supabase session, user ID and
verified email. The live pending queue and unexpired approvals are paged 50
at a time. Verify the product, branch, UPC, size, date and regular price
before confirming. Reject inaccurate or sensitive entries. Withdraw an
unexpired approval to remove it from current comparisons. No decisions are
automatic. If a request times out check both lists before retrying.

The web page holds the session in memory and locks after 15 minutes.
Sign out before leaving. Refresh reloads the selected live list. Coverage
and circulars below it are local snapshots and only change after rerunning
the audit and generator. No hosted process, background poll or paid service
is required.

iPhone receipt photos and full OCR stay on device. Printed codes must pass
UPC validation. Check the detected date and location. Missing sizes can be
looked up by UPC using current reviewed records. Missing barcodes need
manual input or a package scan. Exclude coupons, fees and multipacks.
Confirm each batch before sharing. Duplicate UPCs are omitted from batch
sharing. Confirmed lines are removed and the first failed submission stops
the batch, leaving remaining lines for review. Existing daily limits apply.
