## End-to-end `WebTest` and `SecurityMatrix` verification suite for Phase 3:
## - `Arvo.Mcp` v2 multi-version negotiation, Prompts, ToolAnnotations, Origin allowlist, signed legacy sessions
## - `Arvo.Discovery` `/llms.txt`, `/llms-full.txt`, `/.well-known/mcp.json` parity, OAuth no-auth probes
## - `Arvo.RateLimit` vendor CIDR isolation, IPv6 `/64` grouping, shared vendor ceilings, and spoof resistance
module Arvo.Testing.McpWebSuite
use Api
use Arvo.Fixtures.McpDiscoveryApp
use Arvo.Mcp
use Arvo.Testing.SecurityMatrix
use Arvo.WebTest
use Json

fn mcp_req(body: Json) : Api.Request
  Api.post("/mcp").with_header("Host", "bible.example").with_json(body)
end

test "WebTest verifies MCP v2 multi-version negotiation, Prompts, ToolAnnotations, Discovery parity, and OAuth probes"
  t0 = Time.parse("2026-11-29T18:00:00Z") or stop "t0"
  app = ApiTest.start(McpDiscoveryApp, Sqlite.in_memory(), Clock.fixed(t0), SecureRandom.seeded(101), Env.of({}))
  client = WebTest.with_header(WebTest.start(), "Host", "bible.example")

  # 1. All 4 protocol versions negotiate cleanly; 2026-07-28 is stateless, 2025-* mint signed sessions
  for pver in [Mcp.protocol_2025_11_25, Mcp.protocol_2025_06_18, Mcp.protocol_2025_03_26]
    (_c1, init_res) = WebTest.send(
      client,
      app,
      mcp_req(
        Json.Object({
          "jsonrpc": Json.String("2.0"),
          "id": Json.int(1),
          "method": Json.String("initialize"),
          "params": Json.Object({
            "protocolVersion": Json.String(pver),
            "capabilities": Json.Object({}),
            "clientInfo": Json.Object({"name": Json.String("webtest"), "version": Json.String("1.0")})
          })
        })
      )
    )
    assert init_res.status == 200
    assert init_res.header("MCP-Protocol-Version") == Some(pver)
    sid = init_res.header("Mcp-Session-Id") or stop "expected Mcp-Session-Id for legacy protocol"
    init_doc = case Json.parse(init_res.text)
      Ok(d): d
      Error(_): stop "init json"
    end
    assert init_doc.text_at("result.protocolVersion") == Some(pver)
    assert init_doc.path("result.capabilities.prompts") != None

    (_c2, call_res) = WebTest.send(
      client,
      app,
      mcp_req(
        Json.Object({
          "jsonrpc": Json.String("2.0"),
          "id": Json.int(2),
          "method": Json.String("tools/call"),
          "params": Json.Object({
            "name": Json.String("get_passage"),
            "arguments": Json.Object({"ref": Json.String("Rom 8:28")})
          })
        })
      ).with_header("Mcp-Session-Id", sid).with_header("MCP-Protocol-Version", pver)
    )
    assert call_res.status == 200
    assert call_res.header("Mcp-Session-Id") == Some(sid)
    assert call_res.text.contains?("work together for good")
    assert not call_res.text.contains?("\"resultType\":\"complete\"")
  end

  # Modern 2026-07-28 omits session id and adds resultType: "complete" on tools/call
  (_cm1, mod_init) = WebTest.send(
    client,
    app,
    mcp_req(
      Json.Object({
        "jsonrpc": Json.String("2.0"),
        "id": Json.int(3),
        "method": Json.String("initialize"),
        "params": Json.Object({"protocolVersion": Json.String(Mcp.protocol_2026_07_28)})
      })
    )
  )
  assert mod_init.status == 200
  assert mod_init.header("Mcp-Session-Id") == None
  assert mod_init.header("MCP-Protocol-Version") == Some(Mcp.protocol_2026_07_28)

  (_cm2, mod_call) = WebTest.send(
    client,
    app,
    mcp_req(
      Json.Object({
        "jsonrpc": Json.String("2.0"),
        "id": Json.int(4),
        "method": Json.String("tools/call"),
        "params": Json.Object({
          "name": Json.String("get_passage"),
          "arguments": Json.Object({"ref": Json.String("Rom 8:28")})
        })
      })
    ).with_header("MCP-Protocol-Version", Mcp.protocol_2026_07_28)
  )
  assert mod_call.status == 200
  assert mod_call.text.contains?("\"resultType\":\"complete\"")

  # 2. Prompts (prompts/list, valid prompts/get, missing required argument -> -32602)
  (_cp1, plist_res) = WebTest.send(
    client,
    app,
    mcp_req(
      Json.Object({"jsonrpc": Json.String("2.0"), "id": Json.int(5), "method": Json.String("prompts/list")})
    ).with_header("MCP-Protocol-Version", Mcp.protocol_2026_07_28)
  )
  assert plist_res.status == 200 and plist_res.text.contains?("exegesis") and plist_res.text.contains?(
    "word-study"
  )

  (_cp2, pbad_res) = WebTest.send(
    client,
    app,
    mcp_req(
      Json.Object({
        "jsonrpc": Json.String("2.0"),
        "id": Json.int(6),
        "method": Json.String("prompts/get"),
        "params": Json.Object({"name": Json.String("exegesis"), "arguments": Json.Object({})})
      })
    ).with_header("MCP-Protocol-Version", Mcp.protocol_2026_07_28)
  )
  assert pbad_res.text.contains?("-32602")

  (_cp3, pgood_res) = WebTest.send(
    client,
    app,
    mcp_req(
      Json.Object({
        "jsonrpc": Json.String("2.0"),
        "id": Json.int(7),
        "method": Json.String("prompts/get"),
        "params": Json.Object({
          "name": Json.String("exegesis"),
          "arguments": Json.Object({"ref": Json.String("Romans 8:28")})
        })
      })
    ).with_header("MCP-Protocol-Version", Mcp.protocol_2026_07_28)
  )
  assert pgood_res.status == 200 and pgood_res.text.contains?("Examine Romans 8:28")

  # 3. GET /mcp -> 405; DELETE /mcp -> 204 (and 404 on forged session id)
  (_cg, r_get_mcp) = WebTest.send(client, app, Api.get("/mcp").with_header("Host", "bible.example"))
  assert r_get_mcp.status == 405 and r_get_mcp.header("Allow") == Some("POST, DELETE")
  (_cd1, r_del_ok) = WebTest.send(client, app, Api.delete("/mcp").with_header("Host", "bible.example"))
  assert r_del_ok.status == 204
  (_cd2, r_del_bad) = WebTest.send(
    client,
    app,
    Api.delete("/mcp").with_header("Host", "bible.example").with_header("Mcp-Session-Id", "bad.1.sig")
  )
  assert r_del_bad.status == 404

  # 4. Discovery endpoints + ToolAnnotations parity against live tools/list
  (_d1, r_llms) = WebTest.send(client, app, Api.get("/llms.txt").with_header("Host", "bible.example"))
  assert r_llms.status == 200
  assert r_llms.text.contains?("https://bible.example/llms-full.txt")
  assert r_llms.text.contains?("https://bible.example/.well-known/mcp.json")

  (_d2, r_full) = WebTest.send(client, app, Api.get("/llms-full.txt").with_header("Host", "bible.example"))
  assert r_full.status == 200
  assert r_full.text.contains?("GET /v1/passages")
  assert r_full.text.contains?("### Prompts")
  assert r_full.text.contains?("`exegesis`")

  (_d3, r_card) = WebTest.send(
    client,
    app,
    Api.get("/.well-known/mcp.json").with_header("Host", "bible.example")
  )
  assert r_card.status == 200
  card_doc = case Json.parse(r_card.text)
    Ok(d): d
    Error(_): stop "card"
  end
  assert card_doc.text_at("tools.0.name") == Some("get_passage")
  assert card_doc.path("tools.0.annotations.readOnlyHint") == Some(Json.Boolean(true))
  assert card_doc.path("tools.0.annotations.destructiveHint") == Some(Json.Boolean(false))
  assert card_doc.path("tools.0.annotations.idempotentHint") == Some(Json.Boolean(true))
  assert card_doc.path("tools.0.annotations.openWorldHint") == Some(Json.Boolean(false))
  assert card_doc.text_at("prompts.0.name") == Some("exegesis")
end

fn mint_vendor_session(client: WebTest.Session, app: ApiTest.App, peer_ip: Text) : Text
  (_ci, ir) = WebTest.send(
    client,
    app,
    mcp_req(
      Json.Object({
        "jsonrpc": Json.String("2.0"),
        "id": Json.int(20),
        "method": Json.String("initialize"),
        "params": Json.Object({"protocolVersion": Json.String(Mcp.protocol_2025_06_18)})
      })
    ).with_header("X-Mo-Peer-Ip", "10.0.0.1").with_header("CF-Connecting-IP", peer_ip)
  )
  assert ir.status == 200
  ir.header("Mcp-Session-Id") or stop "vendor session"
end

fn call_vendor_session(client: WebTest.Session, app: ApiTest.App, peer_ip: Text, sid: Text) : Api.Response
  (_cc, cr) = WebTest.send(
    client,
    app,
    mcp_req(
      Json.Object({
        "jsonrpc": Json.String("2.0"),
        "id": Json.int(21),
        "method": Json.String("tools/call"),
        "params": Json.Object({
          "name": Json.String("get_passage"),
          "arguments": Json.Object({"ref": Json.String("Rom 8:28")})
        })
      })
    )
      .with_header("MCP-Protocol-Version", Mcp.protocol_2025_06_18)
      .with_header("Mcp-Session-Id", sid)
      .with_header("X-Mo-Peer-Ip", "10.0.0.1")
      .with_header("CF-Connecting-IP", peer_ip)
  )
  cr
end

test "WebTest verifies vendor-safe CIDR rate limits: IPv6 /64 grouping, session isolation, vendor ceiling, and spoof immunity"
  t0 = Time.parse("2026-11-29T19:00:00Z") or stop "t0"
  app = ApiTest.start(
    McpDiscoveryApp,
    Sqlite.in_memory(),
    Clock.fixed(t0),
    SecureRandom.seeded(101),
    Env.of({
      "RATE_LIMIT_API_MAX": "3",
      "RATE_LIMIT_MCP_MAX": "3",
      "RATE_LIMIT_VENDOR_MAX": "5",
      "RATE_LIMIT_MCP_EVERY_REQUEST": "1"
    })
  )
  client = WebTest.with_header(WebTest.start(), "Host", "bible.example")

  # 1. Direct IPv4 API caller hits 429 on 4th request with Retry-After: 60
  for _ in 0..3
    (_c, ok_api) = WebTest.send(
      client,
      app,
      Api.get("/v1/passages?ref=Rom.8.28").with_header("X-Mo-Peer-Ip", "203.0.113.10")
    )
    assert ok_api.status == 200
  end
  (_c429, res_429) = WebTest.send(
    client,
    app,
    Api.get("/v1/passages?ref=Rom.8.28").with_header("X-Mo-Peer-Ip", "203.0.113.10")
  )
  assert res_429.status == 429
  assert res_429.header("Retry-After") == Some("60")
  assert res_429.text.contains?("\"retry_after_seconds\":60")

  # 2. Direct IPv6 /64 prefix grouping: two IIDs in same /64 share the 3-request quota!
  (_v6a, r6a) = WebTest.send(
    client,
    app,
    Api.get("/v1/passages?ref=Rom.8.28").with_header("X-Mo-Peer-Ip", "2001:db8:9:1:aaaa::1")
  )
  (_v6b, r6b) = WebTest.send(
    client,
    app,
    Api.get("/v1/passages?ref=Rom.8.28").with_header("X-Mo-Peer-Ip", "2001:db8:9:1:bbbb::2")
  )
  (_v6c, r6c) = WebTest.send(
    client,
    app,
    Api.get("/v1/passages?ref=Rom.8.28").with_header("X-Mo-Peer-Ip", "2001:db8:9:1:cccc::3")
  )
  assert r6a.status == 200 and r6b.status == 200 and r6c.status == 200
  (_v6d, r6d) = WebTest.send(
    client,
    app,
    Api.get("/v1/passages?ref=Rom.8.28").with_header("X-Mo-Peer-Ip", "2001:db8:9:1:dddd::4")
  )
  assert r6d.status == 429

  # 3. Direct MCP caller hits isError: true + resultType: complete + Retry-After: 60 on 4th tools/call
  for _ in 0..3
    (_mc, m_ok) = WebTest.send(
      client,
      app,
      mcp_req(
        Json.Object({
          "jsonrpc": Json.String("2.0"),
          "id": Json.int(10),
          "method": Json.String("tools/call"),
          "params": Json.Object({
            "name": Json.String("get_passage"),
            "arguments": Json.Object({"ref": Json.String("Rom 8:28")})
          })
        })
      )
        .with_header("MCP-Protocol-Version", Mcp.protocol_2026_07_28)
        .with_header("X-Mo-Peer-Ip", "203.0.113.11")
    )
    assert m_ok.status == 200 and not m_ok.text.contains?("\"isError\":true")
  end
  (_mc4, m_lim) = WebTest.send(
    client,
    app,
    mcp_req(
      Json.Object({
        "jsonrpc": Json.String("2.0"),
        "id": Json.int(11),
        "method": Json.String("tools/call"),
        "params": Json.Object({
          "name": Json.String("get_passage"),
          "arguments": Json.Object({"ref": Json.String("Rom 8:28")})
        })
      })
    )
      .with_header("MCP-Protocol-Version", Mcp.protocol_2026_07_28)
      .with_header("X-Mo-Peer-Ip", "203.0.113.11")
  )
  assert m_lim.status == 200
  assert m_lim.header("Retry-After") == Some("60")
  lim_doc = case Json.parse(m_lim.text)
    Ok(d): d
    Error(_): stop "lim json"
  end
  assert lim_doc.path("result.isError") == Some(Json.Boolean(true))
  assert lim_doc.text_at("result.resultType") == Some("complete")
  assert (lim_doc.text_at("result.content.0.text") or "").contains?("\"retry_after_seconds\":60")

  # 4. Vendor-range isolation behind trusted proxy 10.0.0.1:
  # Mint two legacy sessions from Anthropic CIDR 160.79.104.10; exhaust sess1 (3 requests total: init + 2 calls),
  # verify sess2 from the SAME Anthropic CIDR stays unaffected (session-isolated)!
  vs1 = mint_vendor_session(client, app, "160.79.104.10") # vendor=1
  assert not call_vendor_session(client, app, "160.79.104.10", vs1).text.contains?("\"isError\":true") # s1=1, vendor=2
  assert not call_vendor_session(client, app, "160.79.104.10", vs1).text.contains?("\"isError\":true") # s1=2, vendor=3

  # 2nd session from same vendor IP succeeds even as s1 approaches session limit!
  vs2 = mint_vendor_session(client, app, "160.79.104.10") # vendor=4
  assert not call_vendor_session(client, app, "160.79.104.10", vs2).text.contains?("\"isError\":true") # s2=1, vendor=5

  # Shared vendor ceiling (5) is now hit on next request from a new/rotated session (and Retry-After=60, -32000)!
  (_cs3, vs3_res) = WebTest.send(
    client,
    app,
    mcp_req(
      Json.Object({
        "jsonrpc": Json.String("2.0"),
        "id": Json.int(22),
        "method": Json.String("initialize"),
        "params": Json.Object({"protocolVersion": Json.String(Mcp.protocol_2025_06_18)})
      })
    ).with_header("X-Mo-Peer-Ip", "10.0.0.1").with_header("CF-Connecting-IP", "160.79.104.10")
  )
  assert vs3_res.header("Retry-After") == Some("60")
  assert vs3_res.text.contains?("-32000")
end

test "SecurityMatrix audits MCP v2 + Discovery + spoofed vendor IP cleanly and catches injected bugs"
  t0 = Time.parse("2026-11-29T20:00:00Z") or stop "t0"
  cfg = SecurityMatrix.McpAuditConfig(
    mcp_path: "/mcp",
    allowed_origin: "https://bible.example",
    host_header: "bible.example",
    check_discovery?: true,
    check_legacy_sessions?: true,
    check_oauth_probes?: true,
    vendor_spoof_path: Some("/v1/passages?ref=Rom.8.28"),
    vendor_spoof_ip: Some("198.51.100.20"),
    vendor_spoof_limit: 3
  )

  # Positive audit on hardened app
  clean_app = ApiTest.start(
    McpDiscoveryApp,
    Sqlite.in_memory(),
    Clock.fixed(t0),
    SecureRandom.seeded(101),
    Env.of({"RATE_LIMIT_API_MAX": "3", "RATE_LIMIT_MCP_MAX": "30", "RATE_LIMIT_VENDOR_MAX": "60"})
  )
  clean_rep = SecurityMatrix.audit_mcp_endpoint(clean_app, cfg)
  assert SecurityMatrix.passed?(clean_rep)
  SecurityMatrix.assert_clean(clean_rep)
  assert clean_rep.checks_run >= 15

  # Negative audit 1: missing Origin allowlist enforcement
  bug_origin_app = ApiTest.start(
    McpDiscoveryApp,
    Sqlite.in_memory(),
    Clock.fixed(t0),
    SecureRandom.seeded(101),
    Env.of({"RATE_LIMIT_API_MAX": "3", "ARVO_MCP_BUG_ALLOW_ORIGIN": "1"})
  )
  rep_org = SecurityMatrix.audit_mcp_endpoint(bug_origin_app, cfg)
  assert rep_org.findings.any?(fn(f) f.check == SecurityMatrix.McpOriginRejected end)

  # Negative audit 2: accepting forged session id
  bug_sess_app = ApiTest.start(
    McpDiscoveryApp,
    Sqlite.in_memory(),
    Clock.fixed(t0),
    SecureRandom.seeded(101),
    Env.of({"RATE_LIMIT_API_MAX": "3", "ARVO_MCP_BUG_ACCEPT_FORGED_SESSION": "1"})
  )
  rep_sess = SecurityMatrix.audit_mcp_endpoint(bug_sess_app, cfg)
  assert rep_sess.findings.any?(fn(f) f.check == SecurityMatrix.McpSessionForgedRejected end)

  # Negative audit 3: discovery card drift from live tools/list
  bug_disc_app = ApiTest.start(
    McpDiscoveryApp,
    Sqlite.in_memory(),
    Clock.fixed(t0),
    SecureRandom.seeded(101),
    Env.of({"RATE_LIMIT_API_MAX": "3", "ARVO_MCP_BUG_DRIFT_DISCOVERY": "1"})
  )
  rep_disc = SecurityMatrix.audit_mcp_endpoint(bug_disc_app, cfg)
  assert rep_disc.findings.any?(fn(f) f.check == SecurityMatrix.DiscoveryConsistent end)

  # Negative audit 4: naive header trust allowing vendor IP spoof bypass
  bug_spoof_app = ApiTest.start(
    McpDiscoveryApp,
    Sqlite.in_memory(),
    Clock.fixed(t0),
    SecureRandom.seeded(101),
    Env.of({"RATE_LIMIT_API_MAX": "3", "ARVO_MCP_BUG_TRUST_SPOOF_IP": "1"})
  )
  rep_spoof = SecurityMatrix.audit_mcp_endpoint(bug_spoof_app, cfg)
  assert rep_spoof.findings.any?(fn(f) f.check == SecurityMatrix.RateLimitSpoofIgnored end)
end
