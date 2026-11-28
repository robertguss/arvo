## WRONG VERSION (strength/arvo_billing/04_quota_remaining_negative.mo): Returns negative remainder when used > limit.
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

fn quota_remaining(limit: Int, used: Int) : Int
  limit - used
end
