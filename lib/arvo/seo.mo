## Pure-Mo SEO, OpenGraph, Twitter Card, JSON-LD, XML Sitemap, and `robots.txt` builders.
## Outputs escape HTML attributes, XML entities, and `</script>` sequences for safe SSR HTML.
module Arvo.Seo
expose OgMeta(..),
TwitterCard(..),
SeoMeta(..),
SitemapEntry(..),
RobotsRule(..),
escape_html,
escape_json_ld,
sanitize_line,
meta,
with_description,
with_canonical,
with_robots,
with_noindex,
with_og,
with_twitter,
with_json_ld,
json_ld_article,
json_ld_organization,
json_ld_software_app,
json_ld_faq,
render_head_tags,
sitemap_xml,
robots_txt,
sitemap_response,
robots_response
use Api
use Json

## OpenGraph social metadata block.
struct OgMeta
  title: Option(Text)
  description: Option(Text)
  og_type: Text
  url: Option(Text)
  image: Option(Text)
  site_name: Option(Text)
end

## Twitter/X Card metadata block.
struct TwitterCard
  card: Text
  site: Option(Text)
  creator: Option(Text)
  title: Option(Text)
  description: Option(Text)
  image: Option(Text)
end

## Complete per-page SEO metadata specification rendered into HTML `<head>` tags.
struct SeoMeta
  title: Text
  description: Option(Text)
  canonical_url: Option(Text)
  robots: Option(Text)
  og: Option(OgMeta)
  twitter: Option(TwitterCard)
  json_ld: List(Json)
  extra_meta: List((Text, Text))
end

## Sitemap `<url>` entry (`loc` + optional `lastmod`, `changefreq`, `priority`).
struct SitemapEntry
  loc: Text
  lastmod: Option(Text)
  changefreq: Option(Text)
  priority: Option(Text)
end

## One `User-agent` directive group in `robots.txt`.
struct RobotsRule
  user_agent: Text
  allow: List(Text)
  disallow: List(Text)
end

## Escapes HTML/XML special characters (`&`, `<`, `>`, `"`, `'`).
fn escape_html(raw: Text) : Text
  examples
    escape_html("<a & \"b\">") == "&lt;a &amp; &quot;b&quot;&gt;"
    escape_html("ok") == "ok"
  end

  raw.replace("&", "&amp;")
    .replace("<", "&lt;")
    .replace(">", "&gt;")
    .replace("\"", "&quot;")
    .replace("'", "&#39;")
end

## Neutralizes `</script>`, `<!--`, and `<` inside serialized JSON-LD to prevent script breakout.
fn escape_json_ld(json_text: Text) : Text
  examples
    not escape_json_ld("{\"x\":\"</script><script>alert(1)\"}").contains?("</script>")
    escape_json_ld("{\"a\":1}") == "{\"a\":1}"
  end

  json_text.replace("<", "\\u003c").replace(">", "\\u003e").replace("&", "\\u0026")
end

## Strips CR/LF/NUL characters so single-line `robots.txt` directives cannot inject extra lines.
fn sanitize_line(raw: Text) : Text
  examples
    sanitize_line("User-agent: *\r\nDisallow: /") == "User-agent: *Disallow: /"
  end

  raw.replace("\r", "").replace("\n", "").replace("\u{0}", "").trim
end

## Creates a minimal `SeoMeta` with page `title`.
fn meta(title: Text) : SeoMeta
  SeoMeta(
    title: title,
    description: None,
    canonical_url: None,
    robots: None,
    og: None,
    twitter: None,
    json_ld: [],
    extra_meta: []
  )
end

## Attaches `<meta name="description">` to `m`.
fn with_description(m: SeoMeta, desc: Text) : SeoMeta
  var next = m
  next.description = Some(desc)
  next
end

## Attaches `<link rel="canonical">` to `m`.
fn with_canonical(m: SeoMeta, url: Text) : SeoMeta
  var next = m
  next.canonical_url = Some(url)
  next
end

## Sets explicit `<meta name="robots">` directives (e.g. `"index,follow"`).
fn with_robots(m: SeoMeta, directives: Text) : SeoMeta
  var next = m
  next.robots = Some(directives)
  next
end

## Marks the page `"noindex,nofollow"`.
fn with_noindex(m: SeoMeta) : SeoMeta
  with_robots(m, "noindex,nofollow")
end

## Attaches OpenGraph metadata to `m`.
fn with_og(m: SeoMeta, og: OgMeta) : SeoMeta
  var next = m
  next.og = Some(og)
  next
end

## Attaches Twitter/X card metadata to `m`.
fn with_twitter(m: SeoMeta, card: TwitterCard) : SeoMeta
  var next = m
  next.twitter = Some(card)
  next
end

## Appends a Schema.org JSON-LD object to `m`.
fn with_json_ld(m: SeoMeta, doc: Json) : SeoMeta
  var next = m
  next.json_ld = next.json_ld.append(doc)
  next
end

## Builds Schema.org `Article` JSON-LD payload.
fn json_ld_article(
  headline: Text,
  description: Text,
  url: Text,
  image_opt: Option(Text),
  author_name: Text,
  published_iso: Text
) : Json
  var fields = {
    "@context": Json.String("https://schema.org"),
    "@type": Json.String("Article"),
    "headline": Json.String(headline),
    "description": Json.String(description),
    "mainEntityOfPage": Json.String(url),
    "author": Json.Object({"@type": Json.String("Person"), "name": Json.String(author_name)}),
    "datePublished": Json.String(published_iso)
  }
  if image_opt is Some(img) and not img.trim.empty?
    fields = fields.set("image", Json.String(img.trim))
  end
  Json.Object(fields)
end

## Builds Schema.org `Organization` JSON-LD payload.
fn json_ld_organization(name: Text, url: Text, logo_opt: Option(Text)) : Json
  var fields = {
    "@context": Json.String("https://schema.org"),
    "@type": Json.String("Organization"),
    "name": Json.String(name),
    "url": Json.String(url)
  }
  if logo_opt is Some(logo) and not logo.trim.empty?
    fields = fields.set("logo", Json.String(logo.trim))
  end
  Json.Object(fields)
end

## Builds Schema.org `SoftwareApplication` JSON-LD payload.
fn json_ld_software_app(
  name: Text,
  category: Text,
  os: Text,
  description: Text,
  url: Text
) : Json
  Json.Object({
    "@context": Json.String("https://schema.org"),
    "@type": Json.String("SoftwareApplication"),
    "name": Json.String(name),
    "applicationCategory": Json.String(category),
    "operatingSystem": Json.String(os),
    "description": Json.String(description),
    "url": Json.String(url)
  })
end

## Builds Schema.org `FAQPage` JSON-LD payload from `(question, answer)` pairs.
fn json_ld_faq(qa_pairs: List((Text, Text))) : Json
  entities = qa_pairs.map(fn(pair)
    Json.Object({
      "@type": Json.String("Question"),
      "name": Json.String(pair.0),
      "acceptedAnswer": Json.Object({
        "@type": Json.String("Answer"),
        "text": Json.String(pair.1)
      })
    })
  end)
  Json.Object({
    "@context": Json.String("https://schema.org"),
    "@type": Json.String("FAQPage"),
    "mainEntity": Json.Array(entities)
  })
end

fn meta_name_tag(name: Text, content: Text) : Text
  "<meta name=\"#{escape_html(name)}\" content=\"#{escape_html(content)}\">"
end

fn meta_prop_tag(prop: Text, content: Text) : Text
  "<meta property=\"#{escape_html(prop)}\" content=\"#{escape_html(content)}\">"
end

## Renders SEO `<meta>`, `<link rel="canonical">`, OpenGraph, Twitter Cards, and JSON-LD `<head>` tags.
fn render_head_tags(m: SeoMeta) : Text
  var tags = []
  if m.description is Some(d) and not d.trim.empty?
    tags = tags.append(meta_name_tag("description", d.trim))
  end
  if m.canonical_url is Some(u) and not u.trim.empty?
    tags = tags.append("<link rel=\"canonical\" href=\"#{escape_html(u.trim)}\">")
  end
  if m.robots is Some(rb) and not rb.trim.empty?
    tags = tags.append(meta_name_tag("robots", rb.trim))
  end

  if m.og is Some(og)
    og_t = (og.title or m.title).trim
    tags = tags.append(meta_prop_tag("og:title", og_t))
    og_desc = case og.description
      Some(d): Some(d)
      None: m.description
    end
    if og_desc is Some(d) and not d.trim.empty?
      tags = tags.append(meta_prop_tag("og:description", d.trim))
    end
    tags = tags.append(meta_prop_tag("og:type", if og.og_type.trim.empty?: "website" else: og.og_type.trim))
    if og.url is Some(u) and not u.trim.empty?
      tags = tags.append(meta_prop_tag("og:url", u.trim))
    else if m.canonical_url is Some(cu) and not cu.trim.empty?
      tags = tags.append(meta_prop_tag("og:url", cu.trim))
    end
    if og.image is Some(im) and not im.trim.empty?
      tags = tags.append(meta_prop_tag("og:image", im.trim))
    end
    if og.site_name is Some(sn) and not sn.trim.empty?
      tags = tags.append(meta_prop_tag("og:site_name", sn.trim))
    end
  end

  if m.twitter is Some(tw)
    card_v = if tw.card.trim.empty?: "summary_large_image" else: tw.card.trim
    tags = tags.append(meta_name_tag("twitter:card", card_v))
    if tw.site is Some(s) and not s.trim.empty?
      tags = tags.append(meta_name_tag("twitter:site", s.trim))
    end
    if tw.creator is Some(c) and not c.trim.empty?
      tags = tags.append(meta_name_tag("twitter:creator", c.trim))
    end
    tw_t = (tw.title or m.title).trim
    tags = tags.append(meta_name_tag("twitter:title", tw_t))
    tw_d = case tw.description
      Some(d): Some(d)
      None: m.description
    end
    if tw_d is Some(d) and not d.trim.empty?
      tags = tags.append(meta_name_tag("twitter:description", d.trim))
    end
    if tw.image is Some(im) and not im.trim.empty?
      tags = tags.append(meta_name_tag("twitter:image", im.trim))
    end
  end

  for (k, v) in m.extra_meta
    if not k.trim.empty? and not v.trim.empty?
      tags = tags.append(meta_name_tag(k.trim, v.trim))
    end
  end

  for doc in m.json_ld
    safe_json = escape_json_ld(doc.to_text)
    tags = tags.append("<script type=\"application/ld+json\">#{safe_json}</script>")
  end

  tags.join("\n  ")
end

## Renders an XML Sitemap (`sitemap.xml`) from `entries`.
fn sitemap_xml(entries: List(SitemapEntry)) : Text
  var rows = [
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
    "<urlset xmlns=\"http://www.sitemaps.org/sitemap/0.9\">"
  ]
  for e in entries
    loc = e.loc.trim
    continue if loc.empty?
    rows = rows.append("  <url>")
    rows = rows.append("    <loc>#{escape_html(loc)}</loc>")
    if e.lastmod is Some(lm) and not lm.trim.empty?
      rows = rows.append("    <lastmod>#{escape_html(lm.trim)}</lastmod>")
    end
    if e.changefreq is Some(cf) and not cf.trim.empty?
      rows = rows.append("    <changefreq>#{escape_html(cf.trim)}</changefreq>")
    end
    if e.priority is Some(pr) and not pr.trim.empty?
      rows = rows.append("    <priority>#{escape_html(pr.trim)}</priority>")
    end
    rows = rows.append("  </url>")
  end
  rows = rows.append("</urlset>")
  "#{rows.join("\n")}\n"
end

## Renders a newline-sanitized `robots.txt` document with rules and `Sitemap:` lines.
fn robots_txt(rules: List(RobotsRule), sitemap_urls: List(Text)) : Text
  var out = []
  for r in rules
    ua = sanitize_line(r.user_agent)
    eff_ua = if ua.empty?: "*" else: ua
    out = out.append("User-agent: #{eff_ua}")
    for a in r.allow
      ca = sanitize_line(a)
      if not ca.empty?
        out = out.append("Allow: #{ca}")
      end
    end
    for d in r.disallow
      cd = sanitize_line(d)
      if not cd.empty?
        out = out.append("Disallow: #{cd}")
      end
    end
    out = out.append("")
  end
  for sm in sitemap_urls
    csm = sanitize_line(sm)
    if not csm.empty?
      out = out.append("Sitemap: #{csm}")
    end
  end
  "#{out.join("\n").trim}\n"
end

## Returns an HTTP 200 XML `sitemap.xml` response for `entries`.
fn sitemap_response(entries: List(SitemapEntry)) : Api.Response
  Api.Response(
    status: 200,
    headers: [("Content-Type", "application/xml; charset=utf-8")],
    body: sitemap_xml(entries).bytes
  )
end

## Returns an HTTP 200 plain-text `robots.txt` response for `rules` and `sitemap_urls`.
fn robots_response(rules: List(RobotsRule), sitemap_urls: List(Text)) : Api.Response
  Api.Response(
    status: 200,
    headers: [("Content-Type", "text/plain; charset=utf-8")],
    body: robots_txt(rules, sitemap_urls).bytes
  )
end

test "Arvo.Seo renders escaped head tags, safe JSON-LD, sitemap.xml, and sanitized robots.txt"
  seo = meta("Home \"&\" Docs")
    .with_description("Single binary <Arvo> docs")
    .with_canonical("https://example.com/docs?q=1&p=2")
    .with_og(
      OgMeta(
        title: None,
        description: None,
        og_type: "article",
        url: None,
        image: Some("https://example.com/og.png"),
        site_name: Some("Arvo")
      )
    )
    .with_twitter(
      TwitterCard(
        card: "summary_large_image",
        site: Some("@arvoframework"),
        creator: None,
        title: None,
        description: None,
        image: Some("https://example.com/tw.png")
      )
    )
    .with_json_ld(
      json_ld_article(
        "Intro </script><script>alert(1)</script>",
        "Guide",
        "https://example.com/docs",
        Some("https://example.com/og.png"),
        "Ada",
        "2026-11-28T00:00:00Z"
      )
    )
    .with_json_ld(json_ld_organization("Arvo", "https://example.com", None))
    .with_json_ld(json_ld_software_app("Arvo", "DeveloperApplication", "Linux", "Mo web framework", "https://example.com"))
    .with_json_ld(json_ld_faq([("Zero Node in prod?", "Yes, single binary Mo server.")]))

  head_html = render_head_tags(seo)
  assert head_html.contains?("<meta name=\"description\" content=\"Single binary &lt;Arvo&gt; docs\">")
  assert head_html.contains?("<link rel=\"canonical\" href=\"https://example.com/docs?q=1&amp;p=2\">")
  assert head_html.contains?("<meta property=\"og:title\" content=\"Home &quot;&amp;&quot; Docs\">")
  assert head_html.contains?("<meta name=\"twitter:site\" content=\"@arvoframework\">")
  assert head_html.contains?("<script type=\"application/ld+json\">")
  assert not head_html.contains?("</script><script>alert(1)")

  ni = render_head_tags(meta("Private").with_noindex)
  assert ni.contains?("<meta name=\"robots\" content=\"noindex,nofollow\">")

  xml = sitemap_xml([
    SitemapEntry(
      loc: "https://example.com/docs?a=1&b=2",
      lastmod: Some("2026-11-28"),
      changefreq: Some("weekly"),
      priority: Some("0.8")
    )
  ])
  assert xml.contains?("<loc>https://example.com/docs?a=1&amp;b=2</loc>")
  assert xml.contains?("<priority>0.8</priority>")

  rb = robots_txt(
    [RobotsRule(user_agent: "*", allow: ["/"], disallow: ["/__arvo\nDisallow: /"])],
    ["https://example.com/sitemap.xml"]
  )
  assert rb.contains?("User-agent: *")
  assert rb.contains?("Disallow: /__arvoDisallow: /")
  assert rb.contains?("Sitemap: https://example.com/sitemap.xml")

  sm_res = sitemap_response([
    SitemapEntry(
      loc: "https://example.com/",
      lastmod: None,
      changefreq: Some("daily"),
      priority: Some("1.0")
    )
  ])
  assert sm_res.status == 200
  assert sm_res.header("Content-Type") == Some("application/xml; charset=utf-8")
  assert sm_res.text.contains?("<loc>https://example.com/</loc>")

  rb_res = robots_response(
    [RobotsRule(user_agent: "*", allow: ["/"], disallow: ["/admin"])],
    ["https://example.com/sitemap.xml"]
  )
  assert rb_res.status == 200
  assert rb_res.header("Content-Type") == Some("text/plain; charset=utf-8")
  assert rb_res.text.contains?("Disallow: /admin")
end
