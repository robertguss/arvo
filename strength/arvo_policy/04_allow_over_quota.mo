## WRONG VERSION (strength/arvo_policy/04_allow_over_quota.mo): Allows quota requests even when usage exceeds limit.
module Arvo.Policy
expose Decision(..),
allowed?,
all_of,
any_of,
require_authenticated,
require_scope,
require_role,
require_sudo,
require_mfa,
owner_or_role,
require_entitlement,
require_quota,
to_http_response
use Api
use Arvo.ApiTokens
use Arvo.Billing
use Arvo.Orgs
use Arvo.Session
use Json

fn require_quota(metric: Text, limit: Int, used: Int, requested: Int) : Decision
  _ = metric
  _ = limit
  _ = used
  _ = requested
  Allow
end
