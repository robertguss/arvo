## WRONG VERSION (strength/arvo_billing/03_exceeds_quota_off_by_one.mo): Off-by-one allows consuming 1 unit past quota limit.
module Arvo.Billing
expose BillingError(..),
StripeConfig(..),
BillingSubscription(..),
StripeSession(..),
StripeWebhookEvent(..),
to_text,
default_stripe_api_url,
stripe_config,
unix_seconds,
active_subscription?,
has_entitlement?,
quota_limit,
quota_remaining,
exceeds_quota?,
parse_stripe_signature_header,
compute_stripe_signature,
verify_stripe_signature,
parse_stripe_event,
form_encode_pairs,
create_checkout_session,
create_portal_session
use Crypto
use Http
use Json

fn exceeds_quota?(limit: Int, used: Int, requested: Int) : Bool
  return true if limit < 0 or used < 0 or requested < 0
  return true if used > limit
  requested > ((limit - used) + 1)
end
