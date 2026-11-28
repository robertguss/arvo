## WRONG VERSION (strength/arvo_billing/02_empty_feature_entitled.mo): Treats empty feature string as entitled for active subscriptions.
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

fn has_entitlement?(sub: BillingSubscription, feature: Text) : Bool
  return false if not active_subscription?(sub.status)
  clean = feature.trim
  sub.features.any?(fn(f) f.trim == clean end)
end
