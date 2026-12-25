# App Review demo access

Reviewers request an email code in Boji, then open https://getboji.com/phone/v1/accounts/review-access and enter the independent review password. They enter the six digits in Boji. No Zoho credentials are required.

## Operator checklist

- Use a dedicated account containing synthetic records only. Verify the email and account ID before enabling access. Never attach private assistants or real health records.
- Generate a random password with at least 24 bytes of entropy. Store it in a private credential store. Only share it through the App Review sign-in field when release approval has been given. Never commit passwords, codes, account IDs or real configuration.
- In the account hub runtime directory, create review-access.json readable only by the service owner (0600). Set accountID to the exact demo account ID, digest to the lowercase hex SHA-256 of the password without a trailing newline, and until to null for manual revocation or a future Unix timestamp in milliseconds. Keep the account available throughout review.
- Restart the account service after initial setup. The route is disabled if startup validation fails. Preserve the original Origin header, disable proxy caching and never log request or response bodies. The page and API use the same HTTPS origin.
- Request a fresh code after a restart. Only the latest successfully dispatched unbound demo challenge is held in process memory. The current implementation requires a single process handling both requests. The display clears after at most one minute. The server checks challenge expiry, use and attempt limits on each retrieval.
- Remove the configuration to stop retrieval immediately. Rotate the password digest before re-enabling. Revoke existing app sessions separately if needed. Already issued codes remain subject to the original email verification rules.
