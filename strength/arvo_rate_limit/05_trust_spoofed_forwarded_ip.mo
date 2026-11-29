## WRONG VERSION (strength/arvo_rate_limit/05_trust_spoofed_forwarded_ip.mo): Reads CF-Connecting-IP directly even when ProxyConfig does not trust the peer.
module Arvo.RateLimit

fn plan_vendor_safe_checks(
  policy: VendorPolicyConfig,
  req: Api.Request,
  session_id: Option(Text)
) : List(LimitCheck)
  ip = case req.header("CF-Connecting-IP")
    Some(h) if not h.trim.empty?: h.trim
    Some(_) | None: Security.client_ip_with_header(req, policy.proxy_config, policy.trusted_ip_header)
  end
  case match_vendor(ip, policy.vendor_ranges)
    None: [LimitCheck(rule: policy.surface_rule, subject: client_address(ip))]
    Some(vendor):
      var checks = []
      if session_id is Some(raw_sid)
        sid = raw_sid.trim
        if not sid.empty?
          checks = checks.append(LimitCheck(rule: policy.surface_rule, subject: "#{vendor}:#{sid}"))
        end
      end
      checks.append(
        LimitCheck(rule: policy.vendor_rule, subject: "#{policy.surface_rule.namespace}:#{vendor}")
      )
  end
end
