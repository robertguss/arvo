import React, { useMemo, useState } from "react";
import {
  AlertTriangle,
  Bot,
  CheckCircle2,
  Clock,
  Code2,
  ExternalLink,
  Eye,
  FileText,
  FolderGit2,
  Loader2,
  Monitor,
  Play,
  RotateCcw,
  Save,
  ShieldCheck,
  Smartphone,
  Sparkles,
  Wrench,
} from "lucide-react";
import type {
  ArvoRouteErrors,
  ArvoRouteInputs,
  ArvoRouteName,
  ArvoRouteOutputs,
  StudioPageProps,
} from "@/arvo.gen";
import { arvoRoutes } from "@/arvo.gen";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";
import { Separator } from "@/components/ui/separator";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs";
import { Textarea } from "@/components/ui/textarea";

type WorkspaceState = ArvoRouteOutputs["studio.state"];
type ReadinessTile = WorkspaceState["readiness"]["tiles"][number];

const STARTER_PROMPTS = [
  { label: "Health check comment", prompt: "Add a crisp header comment summarizing routes in main.mo" },
  { label: "Demo auto-heal", prompt: "trigger-heal demo: verify error detection and guide auto-repair" },
  { label: "Add /status JSON route", prompt: "Add a GET /status route returning JSON ok=true and cover it in tests" },
  { label: "Tighten validation", prompt: "Ensure form/JSON validation returns structured 422 errors with test coverage" },
];

async function callStudioApi<K extends ArvoRouteName>(
  route: K,
  input?: ArvoRouteInputs[K],
  query?: Record<string, string>
): Promise<ArvoRouteOutputs[K]> {
  const def = arvoRoutes[route];
  let url: string = def.path;
  if (query) {
    const sp = new URLSearchParams(query);
    url = `${url}?${sp.toString()}`;
  }
  const init: RequestInit = {
    method: def.method,
    headers: { Accept: "application/json" },
  };
  if (def.method !== "GET" && input !== undefined) {
    init.headers = { "Content-Type": "application/json", Accept: "application/json" };
    init.body = JSON.stringify(input);
  }
  const resp = await fetch(url, init);
  const text = await resp.text();
  const parsed = text ? JSON.parse(text) : {};
  if (!resp.ok) {
    const errObj = parsed as ArvoRouteErrors[K] | { message?: string };
    const reason =
      ("bad_request" in errObj && errObj.bad_request?.reason) ||
      ("forbidden" in errObj && errObj.forbidden?.reason) ||
      ("missing_path" in errObj && errObj.missing_path?.reason) ||
      ("server_error" in errObj && errObj.server_error?.reason) ||
      ("message" in errObj && errObj.message) ||
      `HTTP ${resp.status}`;
    throw new Error(reason);
  }
  return parsed as ArvoRouteOutputs[K];
}

function formatMicroUsd(u: number): string {
  return `$${(u / 1_000_000).toFixed(4)}`;
}

function tileBadgeVariant(status: string): "success" | "destructive" | "warning" {
  if (status === "ready") return "success";
  if (status === "attention") return "destructive";
  return "warning";
}

function tileBadgeLabel(status: string): string {
  if (status === "ready") return "READY";
  if (status === "attention") return "NEEDS ATTENTION";
  return "NOT RUN";
}

export default function Studio({ initial_state }: StudioPageProps) {
  const [state, setState] = useState<WorkspaceState>(initial_state);
  const [activeTab, setActiveTab] = useState("readiness");

  const initialPresetId = useMemo(() => {
    const cfg = initial_state.session.config;
    const hit = initial_state.presets.find(
      (p) => p.provider === cfg.provider && p.model === cfg.model && p.base_url === cfg.base_url
    );
    return hit?.id ?? "custom";
  }, [initial_state]);

  const [presetId, setPresetId] = useState(initialPresetId);
  const [provider, setProvider] = useState(initial_state.session.config.provider);
  const [baseUrl, setBaseUrl] = useState(initial_state.session.config.base_url);
  const [model, setModel] = useState(initial_state.session.config.model);
  const [effort, setEffort] = useState(initial_state.session.config.reasoning_effort || "default");
  const [apiKeyEnv, setApiKeyEnv] = useState(initial_state.session.config.api_key_env);
  const [priceIn, setPriceIn] = useState(initial_state.session.config.price_in_micro_usd);
  const [priceOut, setPriceOut] = useState(initial_state.session.config.price_out_micro_usd);
  const [savingCfg, setSavingCfg] = useState(false);

  const [prompt, setPrompt] = useState("");
  const [targetFiles, setTargetFiles] = useState<string[]>([initial_state.entry_file]);
  const [sendingPrompt, setSendingPrompt] = useState(false);

  const [verifyingTier, setVerifyingTier] = useState<string | null>(null);
  const [verifyLog, setVerifyLog] = useState("");
  const [showLog, setShowLog] = useState(false);

  const [previewPath, setPreviewPath] = useState("/");
  const [capturingPreview, setCapturingPreview] = useState(false);

  const [selectedFile, setSelectedFile] = useState<string>(initial_state.entry_file);
  const [fileContent, setFileContent] = useState<string>("");
  const [savedContent, setSavedContent] = useState<string>("");
  const [loadingFile, setLoadingFile] = useState(false);
  const [savingFile, setSavingFile] = useState(false);

  const [restoringId, setRestoringId] = useState<string | null>(null);
  const [banner, setBanner] = useState<{ kind: "error" | "ok"; text: string } | null>(null);

  const configDirty =
    provider !== state.session.config.provider ||
    baseUrl !== state.session.config.base_url ||
    model !== state.session.config.model ||
    (effort === "default" ? "" : effort) !== state.session.config.reasoning_effort ||
    apiKeyEnv !== state.session.config.api_key_env;

  function applyPreset(id: string) {
    setPresetId(id);
    const p = state.presets.find((x) => x.id === id);
    if (!p) return;
    setProvider(p.provider);
    setBaseUrl(p.base_url);
    setModel(p.model);
    setEffort(p.reasoning_effort || "default");
    setApiKeyEnv(p.api_key_env);
    setPriceIn(p.price_in_micro_usd);
    setPriceOut(p.price_out_micro_usd);
  }

  async function refreshState() {
    const fresh = await callStudioApi("studio.state");
    setState(fresh);
  }

  async function saveModelConfig() {
    setSavingCfg(true);
    setBanner(null);
    try {
      const updatedSession = await callStudioApi("studio.config.save", {
        provider,
        base_url: baseUrl,
        model,
        reasoning_effort: effort === "default" ? "" : effort,
        api_key_env: apiKeyEnv,
        price_in_micro_usd: priceIn,
        price_out_micro_usd: priceOut,
        max_repairs: state.session.config.max_repairs,
        max_tokens: state.session.config.max_tokens,
      });
      setState((prev) => ({ ...prev, session: updatedSession }));
      setBanner({ kind: "ok", text: `Saved model config: ${updatedSession.config.model}` });
    } catch (err) {
      setBanner({ kind: "error", text: err instanceof Error ? err.message : "Failed saving model config" });
    } finally {
      setSavingCfg(false);
    }
  }

  async function submitPrompt(overridePrompt?: string) {
    const text = (overridePrompt ?? prompt).trim();
    if (!text) return;
    setSendingPrompt(true);
    setBanner(null);
    try {
      if (configDirty) {
        await saveModelConfig();
      }
      const res = await callStudioApi("studio.prompt", {
        prompt: text,
        target_files: targetFiles.length > 0 ? targetFiles : null,
      });
      setState((prev) => ({
        ...prev,
        session: res.session,
        readiness: res.readiness,
        checkpoints: res.checkpoints,
        files: res.files,
      }));
      if (!overridePrompt) setPrompt("");
      if (selectedFile && res.turn.files_written.includes(selectedFile)) {
        void openFile(selectedFile);
      }
      setBanner({
        kind: res.turn["passed?"] ? "ok" : "error",
        text: res.turn["passed?"]
          ? `${res.turn.summary} (${res.turn.turns} turn${res.turn.turns === 1 ? "" : "s"})`
          : `Stopped after ${res.turn.turns} attempt(s) — check trace and restore or refine prompt.`,
      });
    } catch (err) {
      setBanner({ kind: "error", text: err instanceof Error ? err.message : "Prompt turn failed" });
    } finally {
      setSendingPrompt(false);
    }
  }

  async function runVerify(tier: "fast" | "feature" | "full") {
    setVerifyingTier(tier);
    setBanner(null);
    try {
      const res = await callStudioApi("studio.verify", { tier });
      setState((prev) => ({ ...prev, readiness: res.readiness }));
      setVerifyLog(res.log);
      setShowLog(true);
      setActiveTab("readiness");
      setBanner({ kind: "ok", text: `Verify (${tier}): ${res.readiness.headline}` });
    } catch (err) {
      setBanner({ kind: "error", text: err instanceof Error ? err.message : "Verification failed" });
    } finally {
      setVerifyingTier(null);
    }
  }

  async function capturePreview() {
    setCapturingPreview(true);
    setBanner(null);
    try {
      const pv = await callStudioApi("studio.preview", { path: previewPath.trim() || "/" });
      setState((prev) => ({
        ...prev,
        session: { ...prev.session, last_preview: pv },
      }));
      setActiveTab("preview");
      setBanner({
        kind: pv["ok?"] ? "ok" : "error",
        text: pv["ok?"] ? pv.detail : `Preview capture warning: ${pv.detail}`,
      });
    } catch (err) {
      setBanner({ kind: "error", text: err instanceof Error ? err.message : "Preview capture failed" });
    } finally {
      setCapturingPreview(false);
    }
  }

  async function openFile(path: string) {
    setSelectedFile(path);
    setLoadingFile(true);
    try {
      const res = await callStudioApi("studio.file.get", undefined, { path });
      setFileContent(res.content);
      setSavedContent(res.content);
    } catch (err) {
      setBanner({ kind: "error", text: err instanceof Error ? err.message : `Failed loading ${path}` });
    } finally {
      setLoadingFile(false);
    }
  }

  async function saveCurrentFile() {
    if (!selectedFile) return;
    setSavingFile(true);
    setBanner(null);
    try {
      const res = await callStudioApi("studio.file.save", {
        path: selectedFile,
        content: fileContent,
        label: `Manual edit: ${selectedFile}`,
      });
      setSavedContent(fileContent);
      await refreshState();
      setBanner({
        kind: "ok",
        text: `Saved ${res.path} (checkpoint ${res.checkpoint.id})`,
      });
    } catch (err) {
      setBanner({ kind: "error", text: err instanceof Error ? err.message : "Save failed" });
    } finally {
      setSavingFile(false);
    }
  }

  async function restoreCheckpoint(id: string) {
    setRestoringId(id);
    setBanner(null);
    try {
      const res = await callStudioApi("studio.restore", { checkpoint_id: id });
      setState((prev) => ({
        ...prev,
        files: res.files,
        checkpoints: res.checkpoints,
        readiness: res.readiness,
      }));
      if (selectedFile && res.files.includes(selectedFile)) {
        void openFile(selectedFile);
      }
      setBanner({
        kind: "ok",
        text: `Restored checkpoint ${res.restored.id} (${res.restored.label})`,
      });
    } catch (err) {
      setBanner({ kind: "error", text: err instanceof Error ? err.message : "Restore failed" });
    } finally {
      setRestoringId(null);
    }
  }

  function toggleTargetFile(path: string) {
    setTargetFiles((prev) => (prev.includes(path) ? prev.filter((p) => p !== path) : [...prev, path].slice(0, 4)));
  }

  const activePreset = state.presets.find((p) => p.id === presetId);
  const spend = state.session.spend;
  const preview = state.session.last_preview;
  const fileDirty = fileContent !== savedContent;

  return (
    <div className="min-h-screen flex flex-col bg-background text-foreground">
      {/* Top Studio Header Bar */}
      <header className="border-b border-border bg-card/80 backdrop-blur-xs sticky top-0 z-20">
        <div className="max-w-[1480px] mx-auto px-4 py-3 flex flex-wrap items-center justify-between gap-3">
          <div className="flex items-center gap-3">
            <div className="size-8 rounded-lg bg-primary text-primary-foreground flex items-center justify-center font-bold text-sm">
              A
            </div>
            <div>
              <div className="flex items-center gap-2">
                <h1 className="text-sm font-semibold tracking-tight">Arvo Studio</h1>
                <Badge variant="outline" className="font-mono text-[11px]">
                  <FolderGit2 className="size-3 mr-1" />
                  {state.app_name} ({state.entry_file})
                </Badge>
                <Badge variant={tileBadgeVariant(state.readiness.overall_status === "partial" ? "not_run" : state.readiness.overall_status)}>
                  {state.readiness.ready_count}/{state.readiness.total_count} Gates
                </Badge>
              </div>
              <p className="text-xs text-muted-foreground">
                Local-first verified builder · Safe checkpoints · MoBrowse visual QA
              </p>
            </div>
          </div>

          {/* Model Switcher + Spend Meter + Actions */}
          <div className="flex flex-wrap items-center gap-2">
            <div className="flex items-center gap-1.5 rounded-lg border border-border bg-background px-2 py-1">
              <Select value={presetId} onValueChange={applyPreset}>
                <SelectTrigger className="w-[235px] h-7 border-0 shadow-none text-xs">
                  <SelectValue placeholder="Choose model preset" />
                </SelectTrigger>
                <SelectContent>
                  {state.presets.map((p) => (
                    <SelectItem key={p.id} value={p.id}>
                      {p.label}
                    </SelectItem>
                  ))}
                  <SelectItem value="custom">Custom Endpoint</SelectItem>
                </SelectContent>
              </Select>
              <Separator orientation="vertical" className="h-5" />
              <Input
                value={model}
                onChange={(e) => {
                  setPresetId("custom");
                  setModel(e.target.value);
                }}
                placeholder="model tag"
                className="h-7 w-[150px] border-0 shadow-none text-xs font-mono px-1.5"
              />
              <Separator orientation="vertical" className="h-5" />
              <Select value={effort} onValueChange={setEffort}>
                <SelectTrigger className="w-[96px] h-7 border-0 shadow-none text-xs">
                  <SelectValue placeholder="Thinking" />
                </SelectTrigger>
                <SelectContent>
                  <SelectItem value="default">Think: Auto</SelectItem>
                  <SelectItem value="none">No Think</SelectItem>
                  <SelectItem value="low">Low</SelectItem>
                  <SelectItem value="medium">Medium</SelectItem>
                  <SelectItem value="high">High</SelectItem>
                </SelectContent>
              </Select>
              {provider !== "mock" && (
                <>
                  <Separator orientation="vertical" className="h-5" />
                  <Input
                    value={apiKeyEnv}
                    onChange={(e) => setApiKeyEnv(e.target.value)}
                    placeholder="API_KEY_ENV"
                    title="Environment variable holding API key (leave empty for loopback Ollama)"
                    className="h-7 w-[115px] border-0 shadow-none text-xs font-mono px-1.5"
                  />
                </>
              )}
              <Button
                size="sm"
                variant={configDirty ? "default" : "secondary"}
                onClick={saveModelConfig}
                disabled={savingCfg}
                className="h-7 px-2.5 text-xs"
              >
                {savingCfg ? <Loader2 className="size-3 animate-spin" /> : "Use"}
              </Button>
            </div>

            <Badge variant={spend["local_only?"] ? "success" : "secondary"} className="h-8 px-3 gap-1.5">
              <span>{spend["local_only?"] ? "$0.00 · Local" : formatMicroUsd(spend.micro_usd)}</span>
              <span className="opacity-70 font-normal">
                ({spend.input_tokens + spend.output_tokens} tok)
              </span>
            </Badge>

            <Button
              size="sm"
              variant="outline"
              onClick={() => runVerify("fast")}
              disabled={verifyingTier !== null}
            >
              {verifyingTier ? <Loader2 className="size-3.5 animate-spin" /> : <ShieldCheck className="size-3.5" />}
              Verify
            </Button>

            <Button size="sm" variant="outline" onClick={capturePreview} disabled={capturingPreview}>
              {capturingPreview ? <Loader2 className="size-3.5 animate-spin" /> : <Eye className="size-3.5" />}
              Preview
            </Button>

            <Button size="sm" variant="ghost" asChild>
              <a href="/api/studio/dossier?format=html" target="_blank" rel="noreferrer">
                <ExternalLink className="size-3.5" />
                Dossier
              </a>
            </Button>
          </div>
        </div>

        {(banner || activePreset) && (
          <div className="max-w-[1480px] mx-auto px-4 pb-2 flex flex-wrap items-center justify-between gap-2 text-xs">
            <span className="text-muted-foreground">
              {activePreset ? activePreset.ram_hint : `${provider} · ${baseUrl}`}
            </span>
            {banner && (
              <span
                className={
                  banner.kind === "error"
                    ? "text-destructive font-medium"
                    : "text-emerald-700 dark:text-emerald-300 font-medium"
                }
              >
                {banner.text}
              </span>
            )}
          </div>
        )}
      </header>

      {/* Main Two-Column Workbench */}
      <main className="flex-1 max-w-[1480px] w-full mx-auto p-4 grid grid-cols-1 lg:grid-cols-12 gap-4">
        {/* Left: Guided Prompt -> Verify -> Auto-Heal Timeline */}
        <Card className="lg:col-span-5 flex flex-col min-h-[640px]">
          <CardHeader className="border-b border-border pb-3">
            <div className="flex items-center justify-between">
              <CardTitle className="flex items-center gap-2">
                <Sparkles className="size-4" />
                Guided Feature Builder
              </CardTitle>
              <Badge variant="outline" className="text-[11px] font-mono">
                {provider}:{model}
              </Badge>
            </div>
            <CardDescription>
              Every edit runs inside an atomic checkpoint, verified by <code>mo check</code> /{" "}
              <code>mo fix</code> / <code>arvo guide --error</code>.
            </CardDescription>
          </CardHeader>

          <CardContent className="flex-1 flex flex-col gap-3 p-4 overflow-hidden">
            {/* Prompt History */}
            <div className="flex-1 overflow-y-auto space-y-3 pr-1 max-h-[430px]">
              {state.session.history.length === 0 ? (
                <div className="rounded-lg border border-dashed border-border p-4 space-y-3">
                  <p className="text-xs text-muted-foreground">
                    Try a guided prompt below (or switch to <strong>Offline Demo / Scripted Mock</strong> in
                    the header to test zero-API editing + auto-heal + undo right away):
                  </p>
                  <div className="flex flex-wrap gap-1.5">
                    {STARTER_PROMPTS.map((sp) => (
                      <Button
                        key={sp.label}
                        size="sm"
                        variant="secondary"
                        className="h-7 text-xs"
                        onClick={() => setPrompt(sp.prompt)}
                      >
                        {sp.label}
                      </Button>
                    ))}
                  </div>
                </div>
              ) : (
                state.session.history.map((turn) => (
                  <div key={turn.id} className="rounded-lg border border-border bg-background p-3 space-y-2">
                    <div className="flex items-start justify-between gap-2">
                      <p className="text-xs font-medium">{turn.prompt}</p>
                      <Badge variant={turn["passed?"] ? "success" : "destructive"} className="shrink-0">
                        {turn["passed?"] ? (turn["first_pass?"] ? "1st Pass" : `Healed (${turn.turns}t)`) : "Failed"}
                      </Badge>
                    </div>
                    <p className="text-xs text-muted-foreground">{turn.summary}</p>
                    <div className="flex flex-wrap gap-1.5">
                      {turn.attempts.map((a) => (
                        <Badge
                          key={`${turn.id}-${a.turn}`}
                          variant={a["passed?"] ? "outline" : "warning"}
                          className="text-[10px] font-mono"
                        >
                          <Wrench className="size-2.5 mr-1" />
                          T{a.turn}: {a.stage}
                          {a.error_codes.length > 0 ? ` (${a.error_codes.join(",")})` : ""}
                          {a["guide_applied?"] ? " +guide" : ""}
                        </Badge>
                      ))}
                    </div>
                    <div className="flex items-center justify-between pt-1 text-[11px] text-muted-foreground">
                      <span>
                        {turn.files_written.join(", ") || "no files"} · {turn.input_tokens + turn.output_tokens} tok
                        {turn.micro_usd > 0 ? ` · ${formatMicroUsd(turn.micro_usd)}` : " · $0.00"}
                      </span>
                      {turn.checkpoint_id && (
                        <Button
                          size="sm"
                          variant="ghost"
                          className="h-6 px-2 text-[11px]"
                          onClick={() => restoreCheckpoint(turn.checkpoint_id)}
                          disabled={restoringId === turn.checkpoint_id}
                        >
                          <RotateCcw className="size-3 mr-1" />
                          Undo
                        </Button>
                      )}
                    </div>
                  </div>
                ))
              )}
            </div>

            <Separator />

            {/* Context target files + Composer */}
            <div className="space-y-2">
              <div className="flex flex-wrap items-center gap-1">
                <span className="text-[11px] text-muted-foreground mr-1">Context files:</span>
                {state.files.slice(0, 8).map((f) => {
                  const selected = targetFiles.includes(f);
                  return (
                    <button
                      key={f}
                      type="button"
                      onClick={() => toggleTargetFile(f)}
                      className={`px-2 py-0.5 rounded text-[11px] font-mono border cursor-pointer transition-colors ${
                        selected
                          ? "bg-primary text-primary-foreground border-primary"
                          : "bg-muted text-muted-foreground border-border hover:text-foreground"
                      }`}
                    >
                      {f}
                    </button>
                  );
                })}
              </div>

              <Textarea
                value={prompt}
                onChange={(e) => setPrompt(e.target.value)}
                onKeyDown={(e) => {
                  if ((e.metaKey || e.ctrlKey) && e.key === "Enter") {
                    e.preventDefault();
                    void submitPrompt();
                  }
                }}
                placeholder="Describe the feature or fix you want... (Cmd/Ctrl+Enter to run)"
                rows={3}
              />

              <div className="flex items-center justify-between">
                <span className="text-[11px] text-muted-foreground flex items-center gap-1">
                  <Bot className="size-3" />
                  Auto-repairs up to {state.session.config.max_repairs} compiler turns
                </span>
                <Button size="sm" onClick={() => submitPrompt()} disabled={sendingPrompt || !prompt.trim()}>
                  {sendingPrompt ? <Loader2 className="size-3.5 animate-spin" /> : <Play className="size-3.5" />}
                  {sendingPrompt ? "Verifying..." : "Build & Verify"}
                </Button>
              </div>
            </div>
          </CardContent>
        </Card>

        {/* Right: Readiness / Preview / Files / Checkpoints Workbench */}
        <div className="lg:col-span-7 flex flex-col">
          <Tabs value={activeTab} onValueChange={setActiveTab} className="w-full">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <TabsList>
                <TabsTrigger value="readiness">
                  <ShieldCheck className="size-3.5 mr-1.5" />
                  Launch Readiness ({state.readiness.ready_count}/{state.readiness.total_count})
                </TabsTrigger>
                <TabsTrigger value="preview">
                  <Monitor className="size-3.5 mr-1.5" />
                  MoBrowse Preview
                </TabsTrigger>
                <TabsTrigger
                  value="files"
                  onClick={() => {
                    if (!fileContent && selectedFile) void openFile(selectedFile);
                  }}
                >
                  <Code2 className="size-3.5 mr-1.5" />
                  Files ({state.files.length})
                </TabsTrigger>
                <TabsTrigger value="checkpoints">
                  <Clock className="size-3.5 mr-1.5" />
                  Checkpoints ({state.checkpoints.length})
                </TabsTrigger>
              </TabsList>
            </div>

            {/* Tab 1: Founder Launch Readiness Card */}
            <TabsContent value="readiness" className="space-y-3">
              <Card>
                <CardHeader className="flex flex-row items-start justify-between gap-3 space-y-0">
                  <div>
                    <CardTitle className="flex items-center gap-2">
                      {state.readiness.overall_status === "ready" ? (
                        <CheckCircle2 className="size-4 text-emerald-600" />
                      ) : (
                        <AlertTriangle className="size-4 text-amber-500" />
                      )}
                      Founder Launch Readiness Card
                    </CardTitle>
                    <CardDescription className="mt-1">{state.readiness.headline}</CardDescription>
                  </div>
                  <div className="flex flex-wrap gap-1.5">
                    {(["fast", "feature", "full"] as const).map((tier) => (
                      <Button
                        key={tier}
                        size="sm"
                        variant={tier === "fast" ? "default" : "outline"}
                        disabled={verifyingTier !== null}
                        onClick={() => runVerify(tier)}
                        className="capitalize text-xs h-8"
                      >
                        {verifyingTier === tier && <Loader2 className="size-3 animate-spin" />}
                        {tier}
                      </Button>
                    ))}
                  </div>
                </CardHeader>
                <CardContent className="grid grid-cols-1 md:grid-cols-2 gap-3 pt-2">
                  {state.readiness.tiles.map((tile: ReadinessTile) => (
                    <div
                      key={tile.id}
                      className="rounded-lg border border-border bg-background p-3 flex flex-col justify-between gap-2"
                    >
                      <div className="flex items-center justify-between gap-2">
                        <span className="text-xs font-semibold">{tile.title}</span>
                        <Badge variant={tileBadgeVariant(tile.status)}>{tileBadgeLabel(tile.status)}</Badge>
                      </div>
                      <p className="text-xs text-muted-foreground">{tile.summary}</p>
                    </div>
                  ))}
                </CardContent>
              </Card>

              {(verifyLog || state.readiness.raw_steps.length > 0) && (
                <Card>
                  <CardHeader className="py-3 flex flex-row items-center justify-between space-y-0">
                    <CardTitle className="text-xs">Verification Trace</CardTitle>
                    <Button size="sm" variant="ghost" className="h-6 text-xs" onClick={() => setShowLog(!showLog)}>
                      {showLog ? "Hide" : "Show"}
                    </Button>
                  </CardHeader>
                  {showLog && (
                    <CardContent>
                      <pre className="text-[11px] font-mono bg-muted rounded-md p-3 overflow-x-auto max-h-60 whitespace-pre-wrap">
                        {verifyLog || state.readiness.raw_steps.join("\n")}
                      </pre>
                    </CardContent>
                  )}
                </Card>
              )}
            </TabsContent>

            {/* Tab 2: Live MoBrowse Desktop & Mobile Preview */}
            <TabsContent value="preview" className="space-y-3">
              <Card>
                <CardHeader className="pb-3">
                  <div className="flex flex-wrap items-center justify-between gap-2">
                    <div>
                      <CardTitle>Zero-Chromium MoBrowse Live Preview</CardTitle>
                      <CardDescription>
                        Spawns an isolated temporary server and captures desktop (1280×800) + mobile (390×844) PNGs.
                      </CardDescription>
                    </div>
                    <div className="flex items-center gap-2">
                      <Input
                        value={previewPath}
                        onChange={(e) => setPreviewPath(e.target.value)}
                        className="h-8 w-36 font-mono text-xs"
                        placeholder="/route"
                      />
                      <Button size="sm" onClick={capturePreview} disabled={capturingPreview}>
                        {capturingPreview ? <Loader2 className="size-3.5 animate-spin" /> : <Eye className="size-3.5" />}
                        Capture
                      </Button>
                    </div>
                  </div>
                </CardHeader>
                <CardContent>
                  {preview ? (
                    <div className="space-y-3">
                      <div className="flex flex-wrap items-center gap-2 text-xs">
                        <Badge variant={preview["ok?"] ? "success" : "destructive"}>
                          {preview["ok?"] ? "Captured" : "Capture Error"}
                        </Badge>
                        <Badge variant={preview["desktop_overflow?"] ? "destructive" : "outline"}>
                          <Monitor className="size-3 mr-1" />
                          Desktop: {preview["desktop_overflow?"] ? "Overflow detected" : "0 overflow"}
                        </Badge>
                        <Badge variant={preview["mobile_overflow?"] ? "destructive" : "outline"}>
                          <Smartphone className="size-3 mr-1" />
                          Mobile: {preview["mobile_overflow?"] ? "Overflow detected" : "0 overflow"}
                        </Badge>
                        <span className="text-muted-foreground truncate">{preview.detail}</span>
                      </div>

                      <div className="grid grid-cols-1 md:grid-cols-12 gap-3 items-start">
                        <div className="md:col-span-8 rounded-lg border border-border overflow-hidden bg-muted/40">
                          <div className="px-3 py-1.5 border-b border-border text-[11px] font-medium flex items-center gap-1.5">
                            <Monitor className="size-3" /> Desktop (1280×800) — {preview.title}
                          </div>
                          <img
                            src={preview.desktop_url}
                            alt="Desktop MoBrowse preview"
                            className="w-full h-auto block"
                          />
                        </div>
                        <div className="md:col-span-4 rounded-lg border border-border overflow-hidden bg-muted/40">
                          <div className="px-3 py-1.5 border-b border-border text-[11px] font-medium flex items-center gap-1.5">
                            <Smartphone className="size-3" /> Mobile (390×844)
                          </div>
                          <img
                            src={preview.mobile_url}
                            alt="Mobile MoBrowse preview"
                            className="w-full h-auto block"
                          />
                        </div>
                      </div>
                    </div>
                  ) : (
                    <div className="rounded-lg border border-dashed border-border p-8 text-center space-y-3">
                      <p className="text-xs text-muted-foreground">
                        No Studio preview captured yet. Click <strong>Capture</strong> to render live PNGs with MoBrowse.
                      </p>
                      <Button size="sm" onClick={capturePreview} disabled={capturingPreview}>
                        Capture Initial Preview
                      </Button>
                    </div>
                  )}
                </CardContent>
              </Card>
            </TabsContent>

            {/* Tab 3: Workspace File Tree & Editor */}
            <TabsContent value="files">
              <Card>
                <CardContent className="p-0 grid grid-cols-1 md:grid-cols-12 min-h-[520px]">
                  <div className="md:col-span-4 border-b md:border-b-0 md:border-r border-border p-2 max-h-[560px] overflow-y-auto space-y-0.5">
                    {state.files.map((fp) => (
                      <button
                        key={fp}
                        type="button"
                        onClick={() => openFile(fp)}
                        className={`w-full text-left px-2.5 py-1.5 rounded text-xs font-mono flex items-center gap-1.5 cursor-pointer truncate ${
                          selectedFile === fp
                            ? "bg-primary text-primary-foreground"
                            : "hover:bg-accent text-foreground"
                        }`}
                      >
                        <FileText className="size-3 shrink-0" />
                        <span className="truncate">{fp}</span>
                      </button>
                    ))}
                  </div>
                  <div className="md:col-span-8 flex flex-col p-3 gap-2">
                    <div className="flex items-center justify-between gap-2">
                      <span className="text-xs font-mono font-medium">
                        {selectedFile || "Select a file"}
                        {fileDirty ? " *" : ""}
                      </span>
                      <Button
                        size="sm"
                        onClick={saveCurrentFile}
                        disabled={savingFile || !selectedFile || !fileDirty}
                      >
                        {savingFile ? <Loader2 className="size-3.5 animate-spin" /> : <Save className="size-3.5" />}
                        Save (Checkpoint)
                      </Button>
                    </div>
                    {loadingFile ? (
                      <div className="flex-1 flex items-center justify-center text-xs text-muted-foreground">
                        <Loader2 className="size-4 animate-spin mr-2" /> Loading file...
                      </div>
                    ) : (
                      <Textarea
                        value={fileContent}
                        onChange={(e) => setFileContent(e.target.value)}
                        className="flex-1 min-h-[460px] font-mono text-xs leading-relaxed"
                        placeholder="Click a file on the left to inspect or edit safely with automatic checkpoints."
                      />
                    )}
                  </div>
                </CardContent>
              </Card>
            </TabsContent>

            {/* Tab 4: Checkpoints & 1-Click Undo */}
            <TabsContent value="checkpoints">
              <Card>
                <CardHeader>
                  <CardTitle>Reversible Checkpoints (1-Click Undo)</CardTitle>
                  <CardDescription>
                    Every AI prompt edit and manual save creates a restore point before touching workspace files.
                  </CardDescription>
                </CardHeader>
                <CardContent className="space-y-2.5">
                  {state.checkpoints.length === 0 ? (
                    <p className="text-xs text-muted-foreground py-4">
                      No checkpoints yet. Run a prompt or save a file to record your first snapshot.
                    </p>
                  ) : (
                    state.checkpoints.map((cp) => (
                      <div
                        key={cp.id}
                        className="rounded-lg border border-border bg-background p-3 flex flex-wrap items-center justify-between gap-3"
                      >
                        <div className="space-y-1">
                          <div className="flex items-center gap-2">
                            <span className="text-xs font-semibold">{cp.label}</span>
                            <Badge variant="outline" className="font-mono text-[10px]">
                              {cp.id}
                            </Badge>
                          </div>
                          <p className="text-[11px] text-muted-foreground">
                            {cp.created_at} · Modified: {cp.touched_paths.join(", ") || "none"} · Created:{" "}
                            {cp.created_paths.join(", ") || "none"}
                          </p>
                        </div>
                        <Button
                          size="sm"
                          variant="outline"
                          onClick={() => restoreCheckpoint(cp.id)}
                          disabled={restoringId === cp.id}
                        >
                          {restoringId === cp.id ? (
                            <Loader2 className="size-3.5 animate-spin" />
                          ) : (
                            <RotateCcw className="size-3.5" />
                          )}
                          Restore
                        </Button>
                      </div>
                    ))
                  )}
                </CardContent>
              </Card>
            </TabsContent>
          </Tabs>
        </div>
      </main>
    </div>
  );
}
