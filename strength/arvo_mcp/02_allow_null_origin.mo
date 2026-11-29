## WRONG VERSION (strength/arvo_mcp/02_allow_null_origin.mo): Allows Origin: null even when an allowlist is enforced.
module Arvo.Mcp

fn validate_origin(req: Api.Request, allowed_origins: Option(List(Text))) : Bool
  origins = case allowed_origins
    None: return true
    Some(list): list
  end
  raw = case req.header("Origin")
    None: return true
    Some(v): v.trim
  end
  return true if raw.ascii_lowercase == "null"
  return false if raw.empty?
  origins.any?(fn(allowed) allowed.trim == raw end)
end
