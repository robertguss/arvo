## WRONG VERSION (strength/arvo_mcp/01_ignore_protocol_negotiation.mo): Ignores requested version and always returns 2025-03-26.
module Arvo.Mcp

fn negotiate_protocol_version(
  requested: Option(Text),
  supported: List(Text),
  fallback: Text
) : Text
  _ = requested
  _ = supported
  _ = fallback
  default_protocol_version
end
