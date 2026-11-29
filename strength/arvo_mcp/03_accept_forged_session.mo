## WRONG VERSION (strength/arvo_mcp/03_accept_forged_session.mo): Accepts any 3-part Mcp-Session-Id without verifying the HMAC-SHA256 signature.
module Arvo.Mcp

fn verify_session_id(secret: Text, session_id: Text, now: Time, ttl_seconds: Int) : Bool
  _ = now
  _ = ttl_seconds
  return false if secret.empty?
  parts = session_id.trim.split(".")
  parts.size == 3
end
