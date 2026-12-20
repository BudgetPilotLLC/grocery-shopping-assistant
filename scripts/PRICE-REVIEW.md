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
at a time. Verify the product, branch, UPC if present, size, date and regular price
before confirming. Reject inaccurate or sensitive entries. Withdraw an
unexpired approval to remove it from current comparisons. Exact recent repeat receipts can publish automatically. See below. If a request times out check both lists before retrying.

The web page holds the session in memory and locks after 15 minutes.
Sign out before leaving. Refresh reloads the selected live list. Coverage
and circulars below it are local snapshots and only change after rerunning
the audit and generator. No hosted process, background poll or paid service
is required.

iPhone receipt photos and full OCR stay on device. Printed codes must pass
UPC validation. Check the detected date and location. Missing sizes can be
looked up by UPC using current reviewed records. Without a barcode, verify the exact product name, variant, size and unit at the branch. Exclude coupons, fees and multipacks.
Confirm each batch before sharing. Duplicate UPCs are omitted from batch
sharing. Confirmed lines are removed and the first failed submission stops
the batch, leaving remaining lines for review. Existing daily limits apply.

## Automatic repeats

A new receipt observed within 48 hours can publish immediately if it matches
a still-current human-approved receipt for the same branch, barcode when present, name,
package and cents. A conflicting active observation blocks this shortcut.
An automatic repeat cannot authorize later repeats. Withdrawing the human
approval also withdraws its linked repeats. A matching price is a consistency
check, not independent proof of purchase. The database stores no shopper ID
on the observation. New prices and uncertain cases stay in the normal queue.

The Thursday 10 AM local Codex ad run also summarizes pending exceptions.
It needs this computer awake and connected. Review promptly when possible
because prices expire within seven days and may lapse before Thursday.

### Receipt inbox routing

Build 5 keeps free and paid BOGO lines in review. An unrelated line may qualify only when all zero amounts are paired and the receipt has no other discount flags. A server trigger resolves exact branch aliases or a barcode and matching package. It only hides the inbox line after the repeat check publishes a snapshot. A new product still needs a verified package and a reviewer-approved regular price before automatic repeats can start. The app reads the authenticated fl_current_prices view. Market-only ads never enter basket totals.
