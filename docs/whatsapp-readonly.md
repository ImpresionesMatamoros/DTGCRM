# WhatsApp — pilot read-only

The CRM remains the source of truth for tickets. WhatsApp is an external inbox, not the existing team chat. No message sending, no automatic ticket creation, no access to private accounts. No production deployment until access and Meta onboarding are approved.

## Pilot installation
1. Apply the additive migration in the approved target database. Confirm explicit access policy and no anonymous access.
2. Deploy `whatsapp-webhook` using the two source files. JWT verification is disabled only for this endpoint; the endpoint validates the raw Meta HMAC signature, account and phone ID. Set secrets securely in the Supabase dashboard: WA_APP_SECRET, WA_VERIFY_TOKEN, WA_WABA_ID and WA_PHONE_NUMBER_ID. No tokens in GitHub or frontend.
3. Configure the Meta App callback URL, verification token, and subscribe to the correct business account's messages and smb_message_echoes. Use an eligible WhatsApp Business test line. Verify events and retries before enrolling a real number.
4. Grant access explicitly by inserting the verified line ID and intended user's profile ID into dtg_wa_inbox_access using an administrative connection. Revoke with DELETE on the grant. Inactive profiles are denied. Do not grant every CRM user by default.
5. Check the inbox entry in the CRM, search, open a contact, and test account switching. If the schema or grant is absent the view fails closed.

## Not yet enabled
- History parser is tested in isolation but not enabled in the endpoint. Do not trigger the one-time history import until the full Meta coexistence flow, edit/revoke behavior, identity reconciliation, and the retention/consent policy have been validated. Meta may require history sync during the onboarding window.
- Media IDs only; no media file downloads. Contacts sync, edit/delete/reactions, permanent retention and purge workflow need review before real customer ingestion.
- No cross-account message visibility, AI connector, auto-link to client or ticket, contact identity merges or sending. Implement explicit client/ticket association later using ticket privacy policies in the actual production database (which must be reverified).
- The number and business account must be authorized by the account owner in Meta. Never migrate or deregister a live number to test.
- No subscription or paid vendor chosen.

## Verification
`node --test tests/whatsapp-readonly.test.mjs`
Test Meta signature challenge, good and bad HMAC, wrong account/line, duplicate POST, nonauthorized and inactive CRM users, authorized read, no anonymous reads or authenticated writes, contact search, and logout/account switch. Use synthetic messages only in staging; no customer data in tests or repository.
