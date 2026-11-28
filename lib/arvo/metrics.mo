## Pure-Mo observability metrics collector exporting Prometheus/OpenMetrics text format
## and OpenTelemetry OTLP/HTTP JSON (`resourceMetrics`) with zero native/storage coupling.
module Arvo.Metrics
expose CounterMetric(..),
GaugeMetric(..),
HistogramMetric(..),
MetricsRegistry(..),
new_registry,
default_http_buckets,
inc_counter,
set_gauge,
observe_histogram,
record_http_request,
record_ai_call,
escape_label_value,
render_prometheus,
prometheus_response,
render_otlp_json
use Api
use Json

## Monotonically increasing integer counter series.
struct CounterMetric
  name: Text
  help: Text
  labels: Map(Text, Text)
  value: Int
end

## Point-in-time floating-point gauge series.
struct GaugeMetric
  name: Text
  help: Text
  labels: Map(Text, Text)
  value: Float
end

## Cumulative bounded histogram with explicit upper bounds (`le`) and `+Inf` total count.
struct HistogramMetric
  name: Text
  help: Text
  labels: Map(Text, Text)
  bounds: List(Float)
  bucket_counts: List(Int)
  count: Int
  sum: Float
end

## Immutable metrics snapshot registry exported to Prometheus `/metrics` or OTLP JSON.
struct MetricsRegistry
  service_name: Text
  service_version: Text
  counters: List(CounterMetric)
  gauges: List(GaugeMetric)
  histograms: List(HistogramMetric)
end

## Creates an empty `MetricsRegistry` tagged with `service_name` and `service_version`.
fn new_registry(service_name: Text, service_version: Text) : MetricsRegistry
  MetricsRegistry(
    service_name: service_name.trim,
    service_version: service_version.trim,
    counters: [],
    gauges: [],
    histograms: []
  )
end

## Standard millisecond latency histogram bounds (`5ms`..`5000ms`).
fn default_http_buckets() : List(Float)
  [5.0, 10.0, 25.0, 50.0, 100.0, 250.0, 500.0, 1000.0, 2500.0, 5000.0]
end

fn sorted_label_pairs(labels: Map(Text, Text)) : List((Text, Text))
  labels.entries.sort_by(fn(p) p.0 end)
end

fn labels_key(labels: Map(Text, Text)) : Text
  sorted_label_pairs(labels).map(fn(p) "#{p.0}=#{p.1}" end).join("|")
end

## Escapes a Prometheus label value according to OpenMetrics (`\`, `"`, `\n`, `\r`).
fn escape_label_value(raw: Text) : Text
  examples
    escape_label_value("ok") == "ok"
    escape_label_value("a\"b\\c\nd") == "a\\\"b\\\\c\\nd"
  end

  raw.replace("\\", "\\\\").replace("\"", "\\\"").replace("\r", "").replace("\n", "\\n")
end

fn sanitize_metric_name(name: Text) : Text
  clean = name.trim.replace("-", "_").replace(".", "_")
  if clean.empty?: "arvo_metric" else: clean
end

## Increments counter `name` identified by `(name, labels)` by `max(0, delta)`.
fn inc_counter(
  reg: MetricsRegistry,
  name: Text,
  help: Text,
  labels: Map(Text, Text),
  delta: Int
) : MetricsRegistry
  inc = if delta < 0: 0 else: delta
  mname = sanitize_metric_name(name)
  lkey = labels_key(labels)
  var found? = false
  var next = []
  for c in reg.counters
    if c.name == mname and labels_key(c.labels) == lkey
      found? = true
      next = next.append(CounterMetric(name: c.name, help: c.help, labels: c.labels, value: c.value + inc))
    else
      next = next.append(c)
    end
  end
  if not found?
    next = next.append(CounterMetric(name: mname, help: help, labels: labels, value: inc))
  end
  MetricsRegistry(
    service_name: reg.service_name,
    service_version: reg.service_version,
    counters: next,
    gauges: reg.gauges,
    histograms: reg.histograms
  )
end

## Sets gauge `name` identified by `(name, labels)` to `value`.
fn set_gauge(
  reg: MetricsRegistry,
  name: Text,
  help: Text,
  labels: Map(Text, Text),
  value: Float
) : MetricsRegistry
  mname = sanitize_metric_name(name)
  lkey = labels_key(labels)
  var found? = false
  var next = []
  for g in reg.gauges
    if g.name == mname and labels_key(g.labels) == lkey
      found? = true
      next = next.append(GaugeMetric(name: g.name, help: g.help, labels: g.labels, value: value))
    else
      next = next.append(g)
    end
  end
  if not found?
    next = next.append(GaugeMetric(name: mname, help: help, labels: labels, value: value))
  end
  MetricsRegistry(
    service_name: reg.service_name,
    service_version: reg.service_version,
    counters: reg.counters,
    gauges: next,
    histograms: reg.histograms
  )
end

fn update_cumulative_buckets(bounds: List(Float), existing: List(Int), val: Float) : List(Int)
  var out = []
  var i = 0
  while i < bounds.size
    b = bounds.get(i) or 0.0
    prev = existing.get(i) or 0
    hit = if val <= b: 1 else: 0
    out = out.append(prev + hit)
    i += 1
  end
  out
end

## Records one floating-point `value` observation into histogram `(name, labels)`.
fn observe_histogram(
  reg: MetricsRegistry,
  name: Text,
  help: Text,
  labels: Map(Text, Text),
  bounds: List(Float),
  value: Float
) : MetricsRegistry
  mname = sanitize_metric_name(name)
  lkey = labels_key(labels)
  sorted_bounds = bounds.sort
  safe_val = if value < 0.0: 0.0 else: value
  var found? = false
  var next = []
  for h in reg.histograms
    if h.name == mname and labels_key(h.labels) == lkey
      found? = true
      next = next.append(
        HistogramMetric(
          name: h.name,
          help: h.help,
          labels: h.labels,
          bounds: h.bounds,
          bucket_counts: update_cumulative_buckets(h.bounds, h.bucket_counts, safe_val),
          count: h.count + 1,
          sum: h.sum + safe_val
        )
      )
    else
      next = next.append(h)
    end
  end
  if not found?
    empty_counts = sorted_bounds.map(fn(_b) 0 end)
    next = next.append(
      HistogramMetric(
        name: mname,
        help: help,
        labels: labels,
        bounds: sorted_bounds,
        bucket_counts: update_cumulative_buckets(sorted_bounds, empty_counts, safe_val),
        count: 1,
        sum: safe_val
      )
    )
  end
  MetricsRegistry(
    service_name: reg.service_name,
    service_version: reg.service_version,
    counters: reg.counters,
    gauges: reg.gauges,
    histograms: next
  )
end

## Records standard Arvo HTTP request counter and millisecond duration histogram.
fn record_http_request(
  reg: MetricsRegistry,
  method: Text,
  route: Text,
  status: Int,
  duration_ms: Float
) : MetricsRegistry
  lbls = {
    "method": method.trim.ascii_uppercase,
    "route": route.trim,
    "status": status.to_text
  }
  r1 = inc_counter(
    reg,
    "arvo_http_requests_total",
    "Total HTTP requests served by Arvo",
    lbls,
    1
  )
  observe_histogram(
    r1,
    "arvo_http_request_duration_ms",
    "HTTP request latency distribution in milliseconds",
    {"method": method.trim.ascii_uppercase, "route": route.trim},
    default_http_buckets(),
    duration_ms
  )
end

## Records AI provider call count, token counters, and latency distribution.
fn record_ai_call(
  reg: MetricsRegistry,
  provider: Text,
  model: Text,
  prompt_tokens: Int,
  completion_tokens: Int,
  duration_ms: Float,
  ok?: Bool
) : MetricsRegistry
  status_lbl = if ok?: "ok" else: "error"
  base_lbls = {"provider": provider.trim, "model": model.trim, "status": status_lbl}
  r1 = inc_counter(
    reg,
    "arvo_ai_requests_total",
    "Total LLM and embedding calls issued via Arvo.Ai",
    base_lbls,
    1
  )
  r2 = inc_counter(
    r1,
    "arvo_ai_prompt_tokens_total",
    "Prompt tokens consumed by Arvo.Ai",
    {"provider": provider.trim, "model": model.trim},
    prompt_tokens
  )
  r3 = inc_counter(
    r2,
    "arvo_ai_completion_tokens_total",
    "Completion tokens produced by Arvo.Ai",
    {"provider": provider.trim, "model": model.trim},
    completion_tokens
  )
  observe_histogram(
    r3,
    "arvo_ai_request_duration_ms",
    "AI provider call latency distribution in milliseconds",
    {"provider": provider.trim, "model": model.trim},
    default_http_buckets(),
    duration_ms
  )
end

fn format_prom_labels(labels: Map(Text, Text), extra: Option((Text, Text))) : Text
  var pairs = sorted_label_pairs(labels)
  if extra is Some(ex)
    pairs = pairs.append(ex)
  end
  return "" if pairs.empty?
  inner = pairs.map(fn(p) "#{sanitize_metric_name(p.0)}=\"#{escape_label_value(p.1)}\"" end).join(",")
  "{#{inner}}"
end

## Renders the entire registry in Prometheus text exposition format `0.0.4`.
fn render_prometheus(reg: MetricsRegistry) : Text
  var lines = []
  var seen_counters = []
  for c in reg.counters.sort_by(fn(m) m.name end)
    if not seen_counters.contains?(c.name)
      seen_counters = seen_counters.append(c.name)
      lines = lines.append("# HELP #{c.name} #{escape_label_value(c.help)}")
      lines = lines.append("# TYPE #{c.name} counter")
    end
    lines = lines.append("#{c.name}#{format_prom_labels(c.labels, None)} #{c.value}")
  end

  var seen_gauges = []
  for g in reg.gauges.sort_by(fn(m) m.name end)
    if not seen_gauges.contains?(g.name)
      seen_gauges = seen_gauges.append(g.name)
      lines = lines.append("# HELP #{g.name} #{escape_label_value(g.help)}")
      lines = lines.append("# TYPE #{g.name} gauge")
    end
    lines = lines.append("#{g.name}#{format_prom_labels(g.labels, None)} #{g.value}")
  end

  var seen_hists = []
  for h in reg.histograms.sort_by(fn(m) m.name end)
    if not seen_hists.contains?(h.name)
      seen_hists = seen_hists.append(h.name)
      lines = lines.append("# HELP #{h.name} #{escape_label_value(h.help)}")
      lines = lines.append("# TYPE #{h.name} histogram")
    end
    var i = 0
    while i < h.bounds.size
      b = h.bounds.get(i) or 0.0
      cnt = h.bucket_counts.get(i) or 0
      lines = lines.append(
        "#{h.name}_bucket#{format_prom_labels(h.labels, Some(("le", b.to_text)))} #{cnt}"
      )
      i += 1
    end
    lines = lines.append(
      "#{h.name}_bucket#{format_prom_labels(h.labels, Some(("le", "+Inf")))} #{h.count}"
    )
    lines = lines.append("#{h.name}_sum#{format_prom_labels(h.labels, None)} #{h.sum}")
    lines = lines.append("#{h.name}_count#{format_prom_labels(h.labels, None)} #{h.count}")
  end

  return "" if lines.empty?
  "#{lines.join("\n")}\n"
end

## Returns an HTTP `200 OK` Prometheus `/metrics` response (`text/plain; version=0.0.4`).
fn prometheus_response(reg: MetricsRegistry) : Api.Response
  Api.Response(
    status: 200,
    headers: [("Content-Type", "text/plain; version=0.0.4; charset=utf-8")],
    body: render_prometheus(reg).bytes
  )
end

fn otlp_attributes(labels: Map(Text, Text)) : Json
  Json.Array(
    sorted_label_pairs(labels).map(fn(p)
      Json.Object({
        "key": Json.String(p.0),
        "value": Json.Object({"stringValue": Json.String(p.1)})
      })
    end)
  )
end

fn time_unix_nano_str(now: Time) : Text
  epoch = Time.parse("1970-01-01T00:00:00Z") or stop "epoch"
  ms = (now - epoch).in_milliseconds
  "#{ms}000000"
end

## Renders OpenTelemetry OTLP/HTTP JSON (`resourceMetrics`) ready for `POST /v1/metrics`.
fn render_otlp_json(reg: MetricsRegistry, now: Time) : Json
  ts_ns = time_unix_nano_str(now)
  var otlp_metrics = []
  for c in reg.counters.sort_by(fn(m) m.name end)
    otlp_metrics = otlp_metrics.append(
      Json.Object({
        "name": Json.String(c.name),
        "description": Json.String(c.help),
        "sum": Json.Object({
          "aggregationTemporality": Json.int(2),
          "isMonotonic": Json.Boolean(true),
          "dataPoints": Json.Array([
            Json.Object({
              "attributes": otlp_attributes(c.labels),
              "timeUnixNano": Json.String(ts_ns),
              "asInt": Json.String(c.value.to_text)
            })
          ])
        })
      })
    )
  end
  for g in reg.gauges.sort_by(fn(m) m.name end)
    otlp_metrics = otlp_metrics.append(
      Json.Object({
        "name": Json.String(g.name),
        "description": Json.String(g.help),
        "gauge": Json.Object({
          "dataPoints": Json.Array([
            Json.Object({
              "attributes": otlp_attributes(g.labels),
              "timeUnixNano": Json.String(ts_ns),
              "asDouble": Json.float(g.value) or Json.Null
            })
          ])
        })
      })
    )
  end
  for h in reg.histograms.sort_by(fn(m) m.name end)
    var individual_buckets = []
    var prev = 0
    for cum in h.bucket_counts
      delta = if cum >= prev: cum - prev else: 0
      individual_buckets = individual_buckets.append(Json.String(delta.to_text))
      prev = cum
    end
    inf_delta = if h.count >= prev: h.count - prev else: 0
    individual_buckets = individual_buckets.append(Json.String(inf_delta.to_text))
    otlp_metrics = otlp_metrics.append(
      Json.Object({
        "name": Json.String(h.name),
        "description": Json.String(h.help),
        "histogram": Json.Object({
          "aggregationTemporality": Json.int(2),
          "dataPoints": Json.Array([
            Json.Object({
              "attributes": otlp_attributes(h.labels),
              "timeUnixNano": Json.String(ts_ns),
              "count": Json.String(h.count.to_text),
              "sum": Json.float(h.sum) or Json.Null,
              "explicitBounds": Json.Array(h.bounds.map(fn(b) Json.float(b) or Json.Null end)),
              "bucketCounts": Json.Array(individual_buckets)
            })
          ])
        })
      })
    )
  end
  Json.Object({
    "resourceMetrics": Json.Array([
      Json.Object({
        "resource": Json.Object({
          "attributes": otlp_attributes({
            "service.name": reg.service_name,
            "service.version": reg.service_version
          })
        }),
        "scopeMetrics": Json.Array([
          Json.Object({
            "scope": Json.Object({"name": Json.String("arvo.metrics"), "version": Json.String("0.3.0")}),
            "metrics": Json.Array(otlp_metrics)
          })
        ])
      })
    ])
  })
end

test "Arvo.Metrics tracks HTTP & AI calls and renders Prometheus 0.0.4 and OTLP JSON"
  t0 = Time.parse("2026-11-28T12:00:00Z") or stop "t0"
  reg0 = new_registry("arvo-starter", "0.3.0")
  reg1 = reg0
    .record_http_request("get", "/chat", 200, 12.5)
    .record_http_request("get", "/chat", 200, 30.0)
    .record_ai_call("openai", "gpt-5-mini", 120, 45, 210.0, true)
    .set_gauge("arvo_active_streams", "Active SSE chat streams", {"route": "/chat"}, 3.0)

  prom = render_prometheus(reg1)
  assert prom.contains?("# TYPE arvo_http_requests_total counter")
  assert prom.contains?("arvo_http_requests_total{method=\"GET\",route=\"/chat\",status=\"200\"} 2")
  assert prom.contains?("arvo_http_request_duration_ms_bucket{method=\"GET\",route=\"/chat\",le=\"25")
  assert prom.contains?("arvo_http_request_duration_ms_bucket{method=\"GET\",route=\"/chat\",le=\"+Inf\"} 2")
  assert prom.contains?("arvo_http_request_duration_ms_count{method=\"GET\",route=\"/chat\"} 2")
  assert prom.contains?("arvo_ai_prompt_tokens_total{model=\"gpt-5-mini\",provider=\"openai\"} 120")
  assert prom.contains?("arvo_ai_completion_tokens_total{model=\"gpt-5-mini\",provider=\"openai\"} 45")
  assert prom.contains?("arvo_active_streams{route=\"/chat\"} 3")

  res = prometheus_response(reg1)
  assert res.status == 200
  assert res.header("Content-Type") == Some("text/plain; version=0.0.4; charset=utf-8")

  otlp = render_otlp_json(reg1, t0)
  scope_name = case otlp.path("resourceMetrics")
    Some(Json.Array(rms)):
      case rms.first
        Some(rm):
          case rm.path("scopeMetrics")
            Some(Json.Array(sms)):
              case sms.first
                Some(sm): sm.text_at("scope.name")
                None: None
              end
            Some(_) | None: None
          end
        None: None
      end
    Some(_) | None: None
  end
  assert scope_name == Some("arvo.metrics")
  otlp_txt = otlp.to_text
  assert otlp_txt.contains?("arvo-starter")
  assert otlp_txt.contains?("arvo_http_requests_total")
  assert otlp_txt.contains?("arvo_ai_prompt_tokens_total")
  assert otlp_txt.contains?("timeUnixNano")
end
