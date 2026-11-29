## WRONG VERSION (strength/arvo_rate_limit/04_skip_ipv6_slash64_grouping.mo): Keys IPv6 addresses by full raw address instead of collapsing to /64.
module Arvo.RateLimit

fn client_address(ip: Text) : Text
  trimmed = ip.trim
  if trimmed.empty?
    "unknown"
  else
    trimmed
  end
end
