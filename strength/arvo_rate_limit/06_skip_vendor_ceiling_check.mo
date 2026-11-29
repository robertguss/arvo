## WRONG VERSION (strength/arvo_rate_limit/06_skip_vendor_ceiling_check.mo): Skips the shared vendor ceiling check when a session id is provided.
module Arvo.RateLimit

fn plan_vendor_safe_checks(
  policy: VendorPolicyConfig,
  req: Api.Request,
  session_id: Option(Text)
) : List(LimitCheck)
  ip = Security.client_ip_with_header(req, policy.proxy_config, policy.trusted_ip_header)
  case match_vendor(ip, policy.vendor_ranges)
    None: [LimitCheck(rule: policy.surface_rule, subject: client_address(ip))]
    Some(vendor):
      if session_id is Some(raw_sid)
        sid = raw_sid.trim
        if not sid.empty?
          return [LimitCheck(rule: policy.surface_rule, subject: "#{vendor}:#{sid}")]
        end
      end
      [LimitCheck(rule: policy.vendor_rule, subject: "#{policy.surface_rule.namespace}:#{vendor}")]
  end
end
