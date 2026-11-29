## Storage-agnostic fixed-window rate-limiting evaluator, SHA-256 bucket keys,
## `promise`-enforced bounds, RFC-compliant `X-RateLimit-*` / `Retry-After` HTTP helpers,
## and vendor-range CIDR isolation (`VendorRange`, `CompiledVendorRanges`, `plan_vendor_safe_checks`).
module Arvo.RateLimit
expose LimitRule(..),
BucketState(..),
LimitOutcome(..),
VendorRange(..),
Ipv4VendorBlock(..),
Ipv6VendorBlock(..),
CompiledVendorRanges(..),
LimitCheck(..),
VendorPolicyConfig(..),
bucket_key,
retry_after_ceil,
evaluate,
evaluate_many,
attach_headers,
too_many_requests,
anthropic_vendor_range,
openai_vendor_range,
default_vendor_ranges,
parse_vendor_ranges_json,
compile_vendor_ranges,
match_vendor,
vendor_of,
client_address,
plan_vendor_safe_checks
use Api
use Arvo.Security
use Crypto
use Json

## Configuration for a fixed-window rate limiter bucket.
struct LimitRule
  namespace: Text
  max_requests: Int
  window_seconds: Int
end

## Persisted state of one rate-limiter bucket for the current fixed window.
struct BucketState
  count: Int
  window_start: Time
  expires_at: Time
end

## Result of evaluating one request against a `LimitRule`.
enum LimitOutcome
  Allowed(remaining: Int, reset_at: Time, limit: Int)
  Limited(retry_after_seconds: Int, reset_at: Time, limit: Int)
end

## Published egress CIDR list for a third-party vendor whose users share outbound NAT IPs.
struct VendorRange
  vendor: Text
  cidrs: List(Text)
end

## Pre-compiled IPv4 address interval (`[start, end_incl]` as non-negative 32-bit integers).
struct Ipv4VendorBlock
  vendor: Text
  start: Int
  end_incl: Int
end

## Pre-compiled IPv6 CIDR prefix matcher using 16-bit hextet groups.
struct Ipv6VendorBlock
  vendor: Text
  groups: List(Int)
  full_groups: Int
  rem_bits: Int
  div: Int
end

## Pre-compiled IPv4 and IPv6 vendor CIDR matchers built by `compile_vendor_ranges`.
struct CompiledVendorRanges
  ipv4_blocks: List(Ipv4VendorBlock)
  ipv6_blocks: List(Ipv6VendorBlock)
end

## One rate-limit evaluation unit pairing a `LimitRule` with a resolved bucket `subject`.
struct LimitCheck
  rule: LimitRule
  subject: Text
end

## Policy configuring vendor-range CIDR isolation for a public HTTP or MCP surface.
struct VendorPolicyConfig
  surface_rule: LimitRule
  vendor_rule: LimitRule
  proxy_config: Security.ProxyConfig
  trusted_ip_header: Option(Text)
  vendor_ranges: CompiledVendorRanges
end

fn effective_limit(rule: LimitRule) : Int
  if rule.max_requests < 1: 1 else: rule.max_requests
end

fn effective_window(rule: LimitRule) : Int
  if rule.window_seconds < 1
    1
  else if rule.window_seconds > 31536000
    31536000
  else
    rule.window_seconds
  end
end

## Computes a deterministic, collision-resistant SHA-256 storage key for `(namespace, subject)`.
fn bucket_key(namespace: Text, subject: Text) : Text
  examples
    bucket_key("login", "127.0.0.1") == bucket_key("login", "127.0.0.1")
    bucket_key("login", "a:b") != bucket_key("login:a", "b")
  end

  raw = Json.Array([Json.String(namespace), Json.String(subject)]).to_text
  "rl_#{Crypto.sha256(raw.bytes).to_hex}"
end

## Computes ceiling seconds until `reset_at`, always clamped to at least 1 second.
fn retry_after_ceil(reset_at: Time, now: Time) : Int
  examples
    case Time.parse("2026-11-27T12:00:00Z")
      Some(t0): retry_after_ceil(t0 + 500.milliseconds, t0) == 1
      None: false
    end
  end

  promise "Retry-After seconds is always at least 1"
    result >= 1
  end

  diff_ms = (reset_at - now).in_milliseconds
  if diff_ms <= 0
    1
  else
    (diff_ms + 999).floor_div(1000)
  end
end

fn valid_outcome?(o: LimitOutcome) : Bool
  case o
    Allowed(remaining: rem, reset_at: _, limit: lim): lim >= 1 and rem >= 0 and rem < lim
    Limited(retry_after_seconds: retry, reset_at: _, limit: lim): lim >= 1 and retry >= 1
  end
end

## Evaluates a single request against optional existing `BucketState` at `now`.
## Expired or exact-boundary (`expires_at <= now`) buckets start a fresh fixed window.
fn evaluate(existing: Option(BucketState), rule: LimitRule, now: Time) : (BucketState, LimitOutcome)
  examples
    case Time.parse("2026-11-27T12:00:00Z")
      Some(t0): evaluate(
        Some(BucketState(count: 2, window_start: t0, expires_at: t0 + 60.seconds)),
        LimitRule(namespace: "login", max_requests: 2, window_seconds: 60),
        t0 + 60.seconds
      ).0.count ==
        1
      None: false
    end
    case Time.parse("2026-11-27T12:00:00Z")
      Some(t0): evaluate(
        Some(BucketState(count: 2, window_start: t0, expires_at: t0 + 60.seconds)),
        LimitRule(namespace: "login", max_requests: 2, window_seconds: 60),
        t0 + 10.seconds
      ).1 ==
        Limited(retry_after_seconds: 50, reset_at: t0 + 60.seconds, limit: 2)
      None: false
    end
  end

  promise "evaluate preserves non-negative remaining counts and Retry-After >= 1"
    result.0.count >= 1 and valid_outcome?(result.1)
  end

  eff_max = effective_limit(rule)
  eff_win = effective_window(rule)
  case existing
    Some(st) if st.expires_at > now:
      cur_count = if st.count < 0: 0 else: st.count
      if cur_count < eff_max
        new_count = cur_count + 1
        next = BucketState(
          count: new_count,
          window_start: st.window_start,
          expires_at: st.expires_at
        )
        (next, Allowed(remaining: eff_max - new_count, reset_at: st.expires_at, limit: eff_max))
      else
        retry = retry_after_ceil(st.expires_at, now)
        (st, Limited(retry_after_seconds: retry, reset_at: st.expires_at, limit: eff_max))
      end
    Some(_) | None:
      exp = now.checked_add(eff_win.seconds) or now
      next = BucketState(count: 1, window_start: now, expires_at: exp)
      (next, Allowed(remaining: eff_max - 1, reset_at: exp, limit: eff_max))
  end
end

fn unix_seconds(t: Time) : Int
  epoch = Time.parse("1970-01-01T00:00:00Z") or t
  (t - epoch).in_milliseconds.floor_div(1000)
end

## Attaches `X-RateLimit-Limit`, `X-RateLimit-Remaining`, `X-RateLimit-Reset` (and `Retry-After` when limited).
fn attach_headers(res: Api.Response, outcome: LimitOutcome) : Api.Response
  case outcome
    Allowed(remaining: rem, reset_at: rst, limit: lim): res.with_header(
      "X-RateLimit-Limit",
      lim.to_text
    ).with_header("X-RateLimit-Remaining", rem.to_text).with_header(
      "X-RateLimit-Reset",
      unix_seconds(rst).to_text
    )
    Limited(retry_after_seconds: retry, reset_at: rst, limit: lim): res.with_header(
      "X-RateLimit-Limit",
      lim.to_text
    ).with_header("X-RateLimit-Remaining", "0").with_header(
      "X-RateLimit-Reset",
      unix_seconds(rst).to_text
    ).with_header("Retry-After", retry.to_text)
  end
end

## Emits an HTTP `429 Too Many Requests` JSON error response with rate-limit and `Retry-After` headers.
fn too_many_requests(outcome: LimitOutcome, message: Text) : Api.Response
  retry = case outcome
    Limited(retry_after_seconds: r, reset_at: _, limit: _): r
    Allowed(remaining: _, reset_at: _, limit: _): 1
  end
  body = Json.Object({
    "error": Json.String("rate_limited"),
    "message": Json.String(message),
    "retry_after_seconds": Json.int(retry)
  })
  attach_headers(Api.encoded_json_response(429, body), outcome)
end

fn pow2_u32(exp: Int) : Int
  var acc = 1
  var i = 0
  while i < exp
    acc = acc * 2
    i += 1
  end
  acc
end

fn parse_prefix_bits(raw: Text, max_bits: Int) : Option(Int)
  s = raw.trim
  return None if s.empty?
  for b in s.bytes.to_list
    c = b.to_int
    return None if c < 48 or c > 57
  end
  p = case s.to_int
    Some(n): n
    None: return None
  end
  if p >= 0 and p <= max_bits: Some(p) else: None
end

fn compile_ipv4_block(vendor: Text, net_str: Text, pfx_str: Text) : Result(Ipv4VendorBlock, Text)
  net_u32 = try Security.parse_ipv4_u32(net_str).or_fail(
    "vendor '#{vendor}' CIDR '#{net_str}/#{pfx_str}' has invalid IPv4 address"
  )
  prefix = try parse_prefix_bits(pfx_str, 32).or_fail(
    "vendor '#{vendor}' CIDR '#{net_str}/#{pfx_str}' has invalid IPv4 prefix"
  )
  if prefix == 0
    return Ok(Ipv4VendorBlock(vendor: vendor, start: 0, end_incl: 4294967295))
  end
  size = pow2_u32(32 - prefix)
  start = net_u32 - (net_u32 % size)
  Ok(Ipv4VendorBlock(vendor: vendor, start: start, end_incl: start + size - 1))
end

fn compile_ipv6_block(vendor: Text, net_str: Text, pfx_str: Text) : Result(Ipv6VendorBlock, Text)
  groups = try Security.parse_ipv6_hextets(net_str).or_fail(
    "vendor '#{vendor}' CIDR '#{net_str}/#{pfx_str}' has invalid IPv6 address"
  )
  prefix = try parse_prefix_bits(pfx_str, 128).or_fail(
    "vendor '#{vendor}' CIDR '#{net_str}/#{pfx_str}' has invalid IPv6 prefix"
  )
  full_groups = prefix / 16
  rem_bits = prefix % 16
  div = if rem_bits > 0: pow2_u32(16 - rem_bits) else: 1
  Ok(
    Ipv6VendorBlock(
      vendor: vendor,
      groups: groups,
      full_groups: full_groups,
      rem_bits: rem_bits,
      div: div
    )
  )
end

fn ipv6_block_matches?(ip_g: List(Int), blk: Ipv6VendorBlock) : Bool
  for i in 0..blk.full_groups
    if (ip_g.get(i) or -1) != (blk.groups.get(i) or -2)
      return false
    end
  end
  if blk.rem_bits > 0
    ig = (ip_g.get(blk.full_groups) or 0).floor_div(blk.div)
    ng = (blk.groups.get(blk.full_groups) or 0).floor_div(blk.div)
    return ig == ng
  end
  true
end

## Validates and pre-compiles `ranges` into fast IPv4 and IPv6 matchers.
fn compile_vendor_ranges(ranges: List(VendorRange)) : Result(CompiledVendorRanges, Text)
  var v4 = []
  var v6 = []
  for vr in ranges
    vendor = vr.vendor.trim
    if vendor.empty?
      return Error("vendor range entry must have a non-empty vendor name")
    end
    for raw_cidr in vr.cidrs
      cidr = raw_cidr.trim
      parts = cidr.split("/")
      if parts.size != 2
        return Error("vendor '#{vendor}' CIDR '#{cidr}' must be in net/prefix form")
      end
      net_str = (parts.get(0) or "").trim
      pfx_str = (parts.get(1) or "").trim
      if net_str.contains?(":")
        blk6 = try compile_ipv6_block(vendor, net_str, pfx_str)
        v6 = v6.append(blk6)
      else
        blk4 = try compile_ipv4_block(vendor, net_str, pfx_str)
        v4 = v4.append(blk4)
      end
    end
  end
  Ok(CompiledVendorRanges(ipv4_blocks: v4, ipv6_blocks: v6))
end

## Matches `ip` against pre-compiled vendor CIDR blocks, returning the matching vendor name if any.
fn match_vendor(ip: Text, compiled: CompiledVendorRanges) : Option(Text)
  trimmed = ip.trim
  return None if trimmed.empty?
  if Security.parse_ipv4_u32(trimmed) is Some(val)
    for blk in compiled.ipv4_blocks
      if val >= blk.start and val <= blk.end_incl
        return Some(blk.vendor)
      end
    end
    return None
  end
  if Security.parse_ipv6_hextets(trimmed) is Some(groups)
    for blk in compiled.ipv6_blocks
      if ipv6_block_matches?(groups, blk)
        return Some(blk.vendor)
      end
    end
    return None
  end
  None
end

## Convenience matcher compiling `ranges` and matching `ip`; prefer `compile_vendor_ranges` + `match_vendor` on hot paths.
fn vendor_of(ip: Text, ranges: List(VendorRange)) : Option(Text)
  case compile_vendor_ranges(ranges)
    Ok(compiled): match_vendor(ip, compiled)
    Error(_): None
  end
end

## Normalizes a client IP for direct rate-limit keying: IPv6 addresses collapse to their `/64` prefix.
fn client_address(ip: Text) : Text
  examples
    client_address("2001:db8:1:2:aaaa::1") == "2001:db8:1:2::/64"
    client_address("2001:db8:1:2:aaaa::1") == client_address("2001:db8:1:2:bbbb::9")
    client_address("198.51.100.20") == "198.51.100.20"
  end

  Security.ipv6_slash64(ip)
end

## Published Anthropic outbound IPv4 ranges (https://platform.claude.com/docs/en/api/ip-addresses).
fn anthropic_vendor_range() : VendorRange
  VendorRange(vendor: "anthropic", cidrs: ["160.79.104.0/21", "153.61.208.0/20"])
end

## Published OpenAI ChatGPT connector outbound IPv4 ranges (288 prefixes from https://openai.com/chatgpt-connectors.json).
fn openai_vendor_range() : VendorRange
  VendorRange(
    vendor: "openai",
    cidrs: [
      "100.31.168.162/32",
      "102.37.57.54/32",
      "104.192.219.204/30",
      "104.208.184.192/28",
      "104.210.139.192/28",
      "104.210.139.224/28",
      "108.179.20.6/31",
      "112.220.228.112/29",
      "115.42.241.224/29",
      "12.105.90.64/27",
      "12.108.172.96/28",
      "12.117.245.68/30",
      "12.12.47.194/32",
      "12.12.56.224/28",
      "12.12.56.24/29",
      "12.12.56.240/28",
      "12.12.56.32/29",
      "12.129.184.64/26",
      "12.162.186.200/29",
      "12.77.42.78/32",
      "12.79.201.188/30",
      "12.79.202.152/30",
      "12.79.202.156/30",
      "12.79.202.228/30",
      "12.79.202.232/30",
      "12.79.225.144/30",
      "12.79.34.30/32",
      "128.177.174.162/32",
      "128.177.85.168/30",
      "13.223.161.115/32",
      "13.237.176.161/32",
      "13.238.110.96/32",
      "13.65.138.112/28",
      "13.67.72.16/28",
      "13.71.2.208/28",
      "13.71.25.29/32",
      "13.76.116.80/28",
      "13.76.32.208/28",
      "13.83.237.176/28",
      "130.33.24.99/32",
      "132.196.82.48/28",
      "134.138.52.16/28",
      "134.138.52.64/28",
      "134.138.57.64/28",
      "134.138.57.80/28",
      "134.149.233.80/28",
      "134.33.102.192/28",
      "135.116.136.160/28",
      "135.13.64.240/28",
      "135.220.208.92/32",
      "135.220.40.201/32",
      "135.220.73.208/28",
      "135.222.99.32/28",
      "135.234.27.89/32",
      "135.237.133.48/28",
      "137.135.191.176/28",
      "145.132.136.96/28",
      "148.109.10.28/30",
      "148.109.36.240/28",
      "148.76.185.192/27",
      "149.97.160.16/28",
      "15.168.252.168/32",
      "152.44.170.32/29",
      "159.180.234.92/30",
      "172.162.248.64/28",
      "172.167.161.96/32",
      "172.167.32.228/32",
      "172.170.1.80/28",
      "172.170.225.0/28",
      "172.170.241.80/28",
      "172.171.234.186/32",
      "172.172.206.48/28",
      "172.175.152.224/28",
      "172.177.53.240/28",
      "172.183.143.224/28",
      "172.191.238.68/32",
      "172.191.70.179/32",
      "172.192.112.208/28",
      "172.198.58.176/28",
      "172.198.79.112/28",
      "172.199.137.80/28",
      "172.203.39.49/32",
      "172.204.96.80/28",
      "172.206.38.240/28",
      "172.207.1.32/28",
      "172.207.173.200/32",
      "172.214.226.198/32",
      "172.215.215.32/28",
      "173.195.76.0/26",
      "18.218.234.253/32",
      "180.222.194.124/30",
      "184.73.124.134/32",
      "191.232.238.96/28",
      "191.233.251.27/32",
      "191.234.167.144/28",
      "191.237.249.64/28",
      "194.46.223.16/28",
      "195.171.64.176/28",
      "199.241.201.152/29",
      "199.47.142.0/23",
      "20.102.212.144/28",
      "20.125.112.224/28",
      "20.125.40.252/32",
      "20.162.96.163/32",
      "20.168.48.117/32",
      "20.168.7.192/28",
      "20.169.78.48/28",
      "20.169.78.64/28",
      "20.169.86.224/28",
      "20.170.184.16/28",
      "20.170.184.32/28",
      "20.170.184.48/28",
      "20.170.184.64/28",
      "20.170.184.80/28",
      "20.171.137.175/32",
      "20.172.29.32/28",
      "20.184.36.134/32",
      "20.203.144.245/32",
      "20.206.101.192/28",
      "20.212.62.208/28",
      "20.215.187.208/28",
      "20.215.219.208/28",
      "20.219.124.186/32",
      "20.219.161.192/28",
      "20.219.184.96/28",
      "20.227.140.32/28",
      "20.228.106.176/28",
      "20.235.87.224/28",
      "20.241.32.36/32",
      "20.249.63.208/28",
      "20.250.136.64/28",
      "20.254.201.208/28",
      "20.44.100.224/28",
      "20.45.178.144/28",
      "20.55.229.144/28",
      "20.57.199.192/28",
      "20.63.221.64/28",
      "20.74.221.21/32",
      "20.78.130.48/28",
      "20.98.18.80/28",
      "203.125.229.136/29",
      "203.149.223.128/29",
      "208.184.8.104/29",
      "208.184.8.84/30",
      "208.52.97.112/29",
      "208.69.43.136/29",
      "208.80.35.32/27",
      "209.247.142.56/30",
      "209.247.151.176/28",
      "209.249.246.178/31",
      "209.249.37.128/26",
      "213.122.44.84/31",
      "216.64.170.234/32",
      "217.111.182.45/32",
      "217.111.242.24/29",
      "23.101.217.176/28",
      "23.102.141.32/28",
      "23.98.186.64/28",
      "23.98.186.96/28",
      "24.82.185.0/29",
      "3.12.200.18/32",
      "3.140.2.201/32",
      "4.14.111.0/28",
      "4.151.119.48/28",
      "4.151.200.38/32",
      "4.151.71.176/28",
      "4.155.146.196/32",
      "4.17.25.128/29",
      "4.185.216.109/32",
      "4.189.118.208/28",
      "4.19.160.0/28",
      "4.197.115.112/28",
      "4.197.172.116/32",
      "4.197.64.0/28",
      "4.197.64.48/28",
      "4.201.232.64/28",
      "4.205.128.176/28",
      "4.217.235.100/32",
      "4.218.24.64/28",
      "4.226.200.16/28",
      "4.226.226.32/28",
      "4.245.198.13/32",
      "4.38.166.228/30",
      "4.53.139.144/28",
      "4.7.10.112/30",
      "4.7.11.196/30",
      "40.118.236.137/32",
      "40.119.36.240/28",
      "40.122.118.119/32",
      "40.122.118.202/32",
      "40.122.118.93/32",
      "40.124.161.0/28",
      "40.88.27.77/32",
      "43.202.230.227/32",
      "44.221.134.118/32",
      "44.249.227.138/32",
      "45.147.211.96/29",
      "48.218.181.198/32",
      "48.221.184.80/28",
      "48.221.184.96/28",
      "48.221.40.176/28",
      "50.145.17.208/30",
      "50.145.17.212/30",
      "50.145.17.216/29",
      "50.145.17.224/29",
      "50.151.105.128/30",
      "50.151.105.136/29",
      "50.213.205.80/29",
      "50.235.235.72/29",
      "51.4.112.173/32",
      "51.57.0.96/28",
      "51.59.24.64/28",
      "51.59.24.80/28",
      "51.59.48.80/28",
      "52.119.123.85/32",
      "52.143.181.161/32",
      "52.148.129.32/28",
      "52.165.212.48/28",
      "52.17.188.55/32",
      "52.172.129.160/28",
      "52.173.221.16/28",
      "52.173.234.16/28",
      "52.173.234.80/28",
      "52.190.137.144/28",
      "52.190.137.16/28",
      "52.190.139.48/28",
      "52.190.142.64/28",
      "52.190.251.112/28",
      "52.2.184.223/32",
      "52.208.217.159/32",
      "52.231.30.48/28",
      "52.231.39.144/28",
      "52.242.132.224/28",
      "52.242.132.240/28",
      "52.255.109.144/28",
      "52.255.109.80/28",
      "52.255.109.96/28",
      "52.255.111.0/28",
      "52.43.161.225/32",
      "52.6.94.121/32",
      "54.180.197.31/32",
      "54.227.131.66/32",
      "56.155.71.179/32",
      "57.133.92.112/31",
      "57.154.174.112/28",
      "57.154.187.32/28",
      "61.105.58.228/30",
      "62.96.221.184/29",
      "64.124.191.96/28",
      "64.124.21.196/32",
      "64.71.12.112/28",
      "66.193.99.66/32",
      "67.207.103.240/28",
      "68.154.28.96/28",
      "68.155.152.41/32",
      "68.220.57.64/28",
      "70.153.32.16/28",
      "70.153.32.32/28",
      "70.156.152.96/28",
      "72.146.20.246/32",
      "74.161.200.96/28",
      "74.224.217.64/28",
      "74.226.253.160/28",
      "74.248.148.7/32",
      "74.248.37.160/28",
      "74.7.35.112/28",
      "74.7.35.48/28",
      "74.7.36.64/28",
      "74.7.36.80/28",
      "74.7.36.96/28",
      "76.77.188.112/29",
      "77.75.96.48/29",
      "79.244.198.212/30",
      "8.244.149.100/30",
      "80.169.53.32/28",
      "85.211.128.16/28",
      "85.211.128.32/28",
      "9.129.0.0/16",
      "9.160.128.16/28",
      "9.160.128.64/28",
      "9.160.96.16/28",
      "9.205.128.32/28",
      "9.205.128.48/28",
      "9.205.8.48/28",
      "9.205.8.64/28",
      "9.234.96.192/28",
      "9.234.97.96/28",
      "98.87.72.221/32"
    ]
  )
end

## Built-in published vendor egress CIDR ranges (Anthropic and OpenAI).
fn default_vendor_ranges() : List(VendorRange)
  [anthropic_vendor_range(), openai_vendor_range()]
end

## Parses a JSON array of `{"vendor": "...", "cidrs": ["..."]}` objects into `List(VendorRange)`.
fn parse_vendor_ranges_json(doc: Json) : Result(List(VendorRange), Text)
  items = case doc
    Json.Array(arr): arr
    Json.Null | Json.Boolean(_) | Json.Number(_) | Json.String(_) | Json.Object(_): return Error(
      "vendor ranges JSON must be an array"
    )
  end
  var out = []
  for item in items
    obj = case item
      Json.Object(m): m
      Json.Null | Json.Boolean(_) | Json.Number(_) | Json.String(_) | Json.Array(_): return Error(
        "each vendor range entry must be an object"
      )
    end
    vendor = case obj.get("vendor")
      Some(Json.String(v)) if not v.trim.empty?: v.trim
      Some(_) | None: return Error("vendor range entry requires non-empty string 'vendor'")
    end
    cidr_arr = case obj.get("cidrs")
      Some(Json.Array(arr)): arr
      Some(_) | None: return Error("vendor '#{vendor}' requires array 'cidrs'")
    end
    var cidrs = []
    for raw_c in cidr_arr
      c_str = case raw_c
        Json.String(s) if Security.valid_cidr?(s): s.trim
        Json.String(s): return Error("vendor '#{vendor}' contains invalid CIDR '#{s}'")
        Json.Null | Json.Boolean(_) | Json.Number(_) | Json.Array(_) | Json.Object(_): return Error(
          "vendor '#{vendor}' CIDR entries must be strings"
        )
      end
      cidrs = cidrs.append(c_str)
    end
    out = out.append(VendorRange(vendor: vendor, cidrs: cidrs))
  end
  Ok(out)
end

## Plans vendor-safe rate-limit checks for an incoming `Api.Request`:
## - Direct callers use `[LimitCheck(surface_rule, client_address(ip))]`.
## - Known vendor egress callers isolate per `(vendor:session_id)` when a session exists AND
##   enforce the shared vendor ceiling `(surface_namespace:vendor)` without collapsing direct users.
fn plan_vendor_safe_checks(
  policy: VendorPolicyConfig,
  req: Api.Request,
  session_id: Option(Text)
) : List(LimitCheck)
  examples
    case compile_vendor_ranges([VendorRange(vendor: "ex", cidrs: ["198.51.100.0/24"])])
      Ok(cv):
        pol = VendorPolicyConfig(
          surface_rule: LimitRule(namespace: "mcp", max_requests: 60, window_seconds: 60),
          vendor_rule: LimitRule(namespace: "vendor", max_requests: 600, window_seconds: 60),
          proxy_config: Security.ProxyConfig(trust_proxy?: true, trusted_proxies: ["10.0.0.1"]),
          trusted_ip_header: Some("CF-Connecting-IP"),
          vendor_ranges: cv
        )
        spoof = plan_vendor_safe_checks(
          pol,
          Api.get("/mcp").with_header("X-Mo-Peer-Ip", "203.0.113.5").with_header(
            "CF-Connecting-IP",
            "198.51.100.20"
          ),
          Some("s1")
        )
        trusted = plan_vendor_safe_checks(
          pol,
          Api.get("/mcp").with_header("X-Mo-Peer-Ip", "10.0.0.1").with_header(
            "CF-Connecting-IP",
            "198.51.100.20"
          ),
          Some("s1")
        )
        spoof.size == 1 and
          (spoof.first.map(fn(c) c.subject end) == Some("203.0.113.5")) and
          trusted.size == 2
      Error(_): false
    end
  end

  ip = Security.client_ip_with_header(req, policy.proxy_config, policy.trusted_ip_header)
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

## Evaluates a sequence of `LimitCheck`s atomically against an in-memory bucket map `states`.
## If any check hits `Limited`, returns `(states, limited_outcome)` with ZERO committed partial increments.
fn evaluate_many(
  states: Map(Text, BucketState),
  checks: List(LimitCheck),
  now: Time
) : (Map(Text, BucketState), LimitOutcome)
  return (states, Allowed(remaining: 0, reset_at: now, limit: 1)) if checks.empty?
  var working = states
  var best = None
  for chk in checks
    bkey = bucket_key(chk.rule.namespace, chk.subject)
    (next_st, outcome) = evaluate(working.get(bkey), chk.rule, now)
    case outcome
      Limited(retry_after_seconds: _, reset_at: _, limit: _): return (states, outcome)
      Allowed(remaining: rem, reset_at: _, limit: _):
        working = working.set(bkey, next_st)
        best = case best
          None: Some(outcome)
          Some(prev):
            prev_rem = case prev
              Allowed(remaining: r, reset_at: _, limit: _): r
              Limited(retry_after_seconds: _, reset_at: _, limit: _): 0
            end
            if rem < prev_rem: Some(outcome) else: Some(prev)
        end
    end
  end
  (working, best or Allowed(remaining: 0, reset_at: now, limit: 1))
end

test "RateLimit evaluates windows, exact expiry boundary, sub-second Retry-After ceiling, and 429 headers"
  t0 = Time.parse("2026-11-27T12:00:00Z") or stop "t0"
  rule = LimitRule(namespace: "login", max_requests: 2, window_seconds: 60)

  # First request
  (s1, o1) = evaluate(None, rule, t0)
  assert s1.count == 1
  assert o1 == Allowed(remaining: 1, reset_at: t0 + 60.seconds, limit: 2)

  # Second request exhausts quota with remaining == 0
  (s2, o2) = evaluate(Some(s1), rule, t0 + 10.seconds)
  assert s2.count == 2
  assert o2 == Allowed(remaining: 0, reset_at: t0 + 60.seconds, limit: 2)

  # Third request is limited with ceiling Retry-After (e.g. 10.1s elapsed -> 50s remaining; 59.9s elapsed -> 1s)
  (s3, o3) = evaluate(Some(s2), rule, t0 + 10100.milliseconds)
  assert s3 == s2
  assert o3 == Limited(retry_after_seconds: 50, reset_at: t0 + 60.seconds, limit: 2)

  (_s_sub, o_sub) = evaluate(Some(s2), rule, t0 + 59900.milliseconds)
  assert o_sub == Limited(retry_after_seconds: 1, reset_at: t0 + 60.seconds, limit: 2)

  # Exact expiry boundary resets window immediately
  (s_exp, o_exp) = evaluate(Some(s2), rule, t0 + 60.seconds)
  assert s_exp.count == 1
  assert o_exp == Allowed(remaining: 1, reset_at: t0 + 120.seconds, limit: 2)

  # Headers and 429 response
  res_ok = attach_headers(Api.no_content(), o1)
  assert res_ok.header("X-RateLimit-Limit") == Some("2")
  assert res_ok.header("X-RateLimit-Remaining") == Some("1")
  assert res_ok.header("Retry-After") == None

  res_429 = too_many_requests(o3, "Slow down")
  assert res_429.status == 429
  assert res_429.header("Retry-After") == Some("50")
  assert res_429.header("X-RateLimit-Remaining") == Some("0")
  assert res_429.json is Ok(doc) and doc.int_at("retry_after_seconds") == Some(50)
end

test "RateLimit isolates vendor CIDRs, groups IPv6 by /64, ignores spoofed headers, and checks atomically"
  t0 = Time.parse("2026-11-27T12:00:00Z") or stop "t0"

  # Published ranges compile cleanly and cover documented OpenAI (288 CIDRs) + Anthropic (2 CIDRs)
  assert openai_vendor_range().cidrs.size == 288
  assert anthropic_vendor_range().cidrs.size == 2
  defaults = case compile_vendor_ranges(default_vendor_ranges())
    Ok(c): c
    Error(_msg): stop "default vendor ranges failed"
  end
  assert match_vendor("160.79.104.10", defaults) == Some("anthropic")
  assert match_vendor("153.61.208.1", defaults) == Some("anthropic")
  assert match_vendor("104.192.219.205", defaults) == Some("openai")
  assert match_vendor("203.0.113.55", defaults) == None

  # IPv6 /64 grouping and custom IPv4 + IPv6 vendor CIDR boundary matching
  custom_vendor = VendorRange(
    vendor: "example-agent",
    cidrs: ["198.51.100.0/24", "2001:db8:aa::/48"]
  )
  assert vendor_of("198.51.100.255", [custom_vendor]) == Some("example-agent")
  assert vendor_of("198.51.101.0", [custom_vendor]) == None
  assert vendor_of("2001:db8:aa:ffff::1", [custom_vendor]) == Some("example-agent")
  assert client_address("2001:db8:1:2:aaaa::1") == client_address("2001:db8:1:2:bbbb::9")
  assert client_address("2001:db8:1:2::1") != client_address("2001:db8:1:3::1")

  # JSON loader round-trip and validation
  json_ok = case Json.parse(
    "[{\"vendor\":\"acme\",\"cidrs\":[\"198.51.100.0/24\",\"2001:db8:aa::/48\"]}]"
  )
    Ok(v): v
    Error(_): stop "json"
  end
  loaded = case parse_vendor_ranges_json(json_ok)
    Ok(r): r
    Error(_e): stop "parse failed"
  end
  assert vendor_of("198.51.100.42", loaded) == Some("acme")
  json_bad = case Json.parse("[{\"vendor\":\"acme\",\"cidrs\":[\"198.51.100.0/99\"]}]")
    Ok(v): v
    Error(_): stop "json2"
  end
  assert parse_vendor_ranges_json(json_bad) is Error(_)

  # Vendor policy planning: fail-closed spoofed proxy headers, session isolation, vendor ceiling
  compiled = case compile_vendor_ranges([custom_vendor])
    Ok(c): c
    Error(_): stop "compile"
  end
  proxy_cfg = Security.ProxyConfig(trust_proxy?: true, trusted_proxies: ["10.0.0.1"])
  policy = VendorPolicyConfig(
    surface_rule: LimitRule(namespace: "mcp", max_requests: 2, window_seconds: 60),
    vendor_rule: LimitRule(namespace: "vendor", max_requests: 3, window_seconds: 60),
    proxy_config: proxy_cfg,
    trusted_ip_header: Some("CF-Connecting-IP"),
    vendor_ranges: compiled
  )

  # Untrusted peer spoofing CF-Connecting-IP / X-Forwarded-For gets direct peer bucket only
  spoof_req = Api.post("/mcp").with_header("X-Mo-Peer-Ip", "203.0.113.55").with_header(
    "CF-Connecting-IP",
    "198.51.100.20"
  ).with_header("X-Forwarded-For", "198.51.100.20")
  assert plan_vendor_safe_checks(policy, spoof_req, Some("s1")) == [
    LimitCheck(
      rule: LimitRule(namespace: "mcp", max_requests: 2, window_seconds: 60),
      subject: "203.0.113.55"
    )
  ]

  # Trusted edge proxy forwarding vendor IP generates both session bucket + shared vendor ceiling
  vendor_req = Api.post("/mcp").with_header("X-Mo-Peer-Ip", "10.0.0.1").with_header(
    "CF-Connecting-IP",
    "198.51.100.20"
  )
  c1 = plan_vendor_safe_checks(policy, vendor_req, Some("sess-a"))
  c2 = plan_vendor_safe_checks(policy, vendor_req, Some("sess-b"))
  c3 = plan_vendor_safe_checks(policy, vendor_req, Some("sess-c"))
  c4 = plan_vendor_safe_checks(policy, vendor_req, Some("sess-d"))
  assert c1.size == 2
  assert c1.get(0) ==
    Some(
      LimitCheck(
        rule: LimitRule(namespace: "mcp", max_requests: 2, window_seconds: 60),
        subject: "example-agent:sess-a"
      )
    )
  assert c1.get(1) ==
    Some(
      LimitCheck(
        rule: LimitRule(namespace: "vendor", max_requests: 3, window_seconds: 60),
        subject: "mcp:example-agent"
      )
    )

  # Two sessions stay isolated from each other until shared vendor ceiling (3) is reached on sess-d
  var states = {}
  (s_a, o_a) = evaluate_many(states, c1, t0)
  states = s_a
  assert o_a == Allowed(remaining: 1, reset_at: t0 + 60.seconds, limit: 2)
  (s_b, o_b) = evaluate_many(states, c2, t0 + 1.seconds)
  states = s_b
  assert o_b == Allowed(remaining: 1, reset_at: t0 + 61.seconds, limit: 2)
  (s_c, o_c) = evaluate_many(states, c3, t0 + 2.seconds)
  states = s_c
  assert o_c == Allowed(remaining: 0, reset_at: t0 + 60.seconds, limit: 3)

  # Vendor ceiling trips on 4th distinct session without polluting sess-d bucket!
  (s_d, o_d) = evaluate_many(states, c4, t0 + 3.seconds)
  assert o_d == Limited(retry_after_seconds: 57, reset_at: t0 + 60.seconds, limit: 3)
  assert s_d == states
end
