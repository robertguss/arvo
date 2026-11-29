import React, { useEffect, useMemo, useState } from "react";
import {
  Activity,
  AlertTriangle,
  Bot,
  CheckCircle2,
  ChevronDown,
  ChevronRight,
  Clock,
  Code2,
  Database,
  ExternalLink,
  Eye,
  FileDiff as FileDiffIcon,
  FileText,
  FolderGit2,
  GitBranch,
  Layers,
  Loader2,
  Monitor,
  Play,
  RefreshCw,
  Rocket,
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
type ProgressEventItem = ArvoRouteOutputs["studio.progress"]["events"][number];
type InspectorData = ArvoRouteOutputs["studio.inspector"];
type BlueprintCardItem = WorkspaceState["blueprints"][number];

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
    const errObj = parsed as ArvoRouteErrors[K] & {
      error?: string;
      message?: string;
      reason?: string;
      detail?: string | { reason?: string; error?: string };
    };
    const detailReason =
      typeof errObj?.detail === "string"
        ? errObj.detail
        : typeof errObj?.detail === "object" && errObj.detail !== null
          ? errObj.detail.reason || errObj.detail.error || ""
          : "";
    const reason =
      detailReason ||
      ("bad_request" in errObj && errObj.bad_request?.reason) ||
      ("forbidden" in errObj && errObj.forbidden?.reason) ||
      ("missing_path" in errObj && errObj.missing_path?.reason) ||
      ("server_error" in errObj && errObj.server_error?.reason) ||
      errObj?.reason ||
      errObj?.message ||
      errObj?.error ||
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

function fileContextRank(path: string, entryFile: string): number {
  if (path === entryFile) return 0;
  if (!path.includes("/") && path.endsWith(".mo")) return 1;
  if (path.endsWith(".mo")) return 2;
  if (path.startsWith("specs/") && path.endsWith(".feature.md")) return 3;
  if (path.startsWith("frontend/src/pages/")) return 4;
  return 5;
}

function prioritizeWorkspaceFiles(files: string[], entryFile: string): string[] {
  return [...files].sort((a, b) => {
    const ra = fileContextRank(a, entryFile);
    const rb = fileContextRank(b, entryFile);
    if (ra !== rb) return ra - rb;
    return a.localeCompare(b);
  });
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
  const [targetFiles, setTargetFiles] = useState<string[]>(() => {
    const initial = [initial_state.entry_file];
    if (initial_state.files.includes("routes.mo") && !initial.includes("routes.mo")) {
      initial.push("routes.mo");
    }
    return initial;
  });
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

  // Studio v0.2: SSE stream, live progress stages, multi-file diffs, Inspector, Gen, Blueprints & Deploy
  const [sseConnected, setSseConnected] = useState(false);
  const [liveProgress, setLiveProgress] = useState<ProgressEventItem[]>([]);
  const [openDiffTurns, setOpenDiffTurns] = useState<Record<string, boolean>>({});
  const [lastPromptError, setLastPromptError] = useState<string | null>(null);

  const [inspector, setInspector] = useState<InspectorData | null>(null);
  const [loadingInspector, setLoadingInspector] = useState(false);

  const [genKind, setGenKind] = useState("resource");
  const [genName, setGenName] = useState("Note");
  const [genFields, setGenFields] = useState("title:Text,status:Text");
  const [genDb, setGenDb] = useState("modb");
  const [runningGen, setRunningGen] = useState(false);
  const [genOutput, setGenOutput] = useState("");

  const [selectedBp, setSelectedBp] = useState("ai-helpdesk");
  const [bpAppName, setBpAppName] = useState("my-helpdesk");
  const [bpTargetDir, setBpTargetDir] = useState("apps/my-helpdesk");
  const [bpDb, setBpDb] = useState("modb");
  const [runningBp, setRunningBp] = useState(false);
  const [bpResult, setBpResult] = useState<ArvoRouteOutputs["studio.blueprint"] | null>(null);

  const [deployHost, setDeployHost] = useState("");
  const [deployService, setDeployService] = useState("");
  const [runningDeploy, setRunningDeploy] = useState<string | null>(null);
  const [deployOut, setDeployOut] = useState<ArvoRouteOutputs["studio.deploy"] | null>(null);

  useEffect(() => {
    if (typeof EventSource === "undefined") return;
    const es = new EventSource("/api/studio/events");
    const markOpen = () => setSseConnected(true);
    const onProgress = (ev: MessageEvent) => {
      setSseConnected(true);
      try {
        const parsed = JSON.parse(String(ev.data)) as ProgressEventItem;
        if (parsed && parsed.run_id) {
          setLiveProgress((prev) =>
            prev.some((x) => x.run_id === parsed.run_id && x.seq === parsed.seq)
              ? prev
              : [...prev.slice(-14), parsed]
          );
        }
      } catch {
        // Ignore keepalive frames
      }
    };
    const onWorkspaceEvent = () => {
      setSseConnected(true);
      void refreshState();
    };
    es.onopen = markOpen;
    es.addEventListener("studio.connected", markOpen);
    es.addEventListener("studio.progress", onProgress);
    for (const evtName of [
      "turn.completed",
      "verify.completed",
      "preview.completed",
      "restore.completed",
      "gen.completed",
      "blueprint.created",
      "deploy.completed",
    ]) {
      es.addEventListener(evtName, onWorkspaceEvent);
    }
    es.onerror = () => setSseConnected(false);
    return () => es.close();
  }, []);

  useEffect(() => {
    if (!sendingPrompt) return;
    let cancelled = false;
    const poll = async () => {
      if (typeof document !== "undefined" && document.hidden) return;
      try {
        const p = await callStudioApi("studio.progress");
        if (!cancelled) setLiveProgress(p.events);
      } catch {
        // Ignore transient poll errors while turn runs
      }
    };
    void poll();
    const timer = setInterval(() => void poll(), 2500);
    return () => {
      cancelled = true;
      clearInterval(timer);
    };
  }, [sendingPrompt]);

  async function loadInspector() {
    setLoadingInspector(true);
    try {
      const snap = await callStudioApi("studio.inspector");
      setInspector(snap);
    } catch (err) {
      setBanner({ kind: "error", text: err instanceof Error ? err.message : "Failed inspecting workspace" });
    } finally {
      setLoadingInspector(false);
    }
  }

  async function runGenerator(dryRun: boolean) {
    if (!genName.trim()) return;
    setRunningGen(true);
    setBanner(null);
    try {
      const fieldList = genFields
        .split(/[\s,]+/)
        .map((x) => x.trim())
        .filter(Boolean);
      const res = await callStudioApi("studio.gen", {
        kind: genKind,
        name: genName.trim(),
        fields: fieldList,
        db: genDb,
        "dry_run?": dryRun,
      });
      setGenOutput(res.output || "(no output)");
      await refreshState();
      setBanner({
        kind: res["ok?"] ? "ok" : "error",
        text: res["ok?"]
          ? dryRun
            ? `Generator dry-run ready for ${genKind} ${genName}`
            : `Generated ${genKind} ${genName}${res.checkpoint_id ? ` (checkpoint ${res.checkpoint_id})` : ""}`
          : "Generator returned non-zero status — check output below.",
      });
    } catch (err) {
      setBanner({ kind: "error", text: err instanceof Error ? err.message : "Generator failed" });
    } finally {
      setRunningGen(false);
    }
  }

  function pickBlueprint(bp: BlueprintCardItem) {
    setSelectedBp(bp.id);
    const cleanSlug = bp.id.replace(/[^a-z0-9-]/g, "-");
    setBpAppName(`my-${cleanSlug}`);
    setBpTargetDir(`apps/my-${cleanSlug}`);
    if (bp["requires_modb?"]) {
      setBpDb("modb");
    } else {
      setBpDb(bp.default_db);
    }
  }

  async function scaffoldBlueprint() {
    setRunningBp(true);
    setBanner(null);
    try {
      const res = await callStudioApi("studio.blueprint", {
        blueprint: selectedBp,
        app_name: bpAppName.trim().toLowerCase(),
        target_dir: bpTargetDir.trim(),
        db: bpDb,
      });
      setBpResult(res);
      await refreshState();
      setBanner({
        kind: res["ok?"] ? "ok" : "error",
        text: res["ok?"]
          ? `Scaffolded ${res.blueprint} into ${res.target_path}`
          : "Blueprint scaffold returned an error — inspect output.",
      });
    } catch (err) {
      setBanner({ kind: "error", text: err instanceof Error ? err.message : "Blueprint scaffold failed" });
    } finally {
      setRunningBp(false);
    }
  }

  async function runDeploy(mode: string) {
    setRunningDeploy(mode);
    setBanner(null);
    try {
      const res = await callStudioApi("studio.deploy", {
        mode,
        host: deployHost.trim() || null,
        domain: null,
        service_name: deployService.trim() || null,
        force_unverified: false,
      });
      setDeployOut(res);
      await refreshState();
      if (mode === "build-plan" || mode === "deploy-init" || mode === "build") {
        void loadInspector();
      }
      setBanner({
        kind: res["ok?"] ? "ok" : "error",
        text: res["ok?"] ? `${mode} succeeded` : `${mode} reported an issue — check output below.`,
      });
    } catch (err) {
      setBanner({ kind: "error", text: err instanceof Error ? err.message : `${mode} failed` });
    } finally {
      setRunningDeploy(null);
    }
  }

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
    setLastPromptError(null);
    setLiveProgress([]);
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
      if (res.turn.diffs && res.turn.diffs.length > 0) {
        setOpenDiffTurns((prev) => ({ ...prev, [res.turn.id]: true }));
      }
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
      const msg = err instanceof Error ? err.message : "Prompt turn failed";
      setLastPromptError(msg);
      setBanner({ kind: "error", text: msg });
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
  const sortedContextFiles = useMemo(
    () => prioritizeWorkspaceFiles(state.files, state.entry_file),
    [state.files, state.entry_file]
  );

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
                <Badge variant={sseConnected ? "success" : "outline"} className="text-[11px] gap-1">
                  <Activity className="size-3" />
                  {sseConnected ? "Live SSE" : "SSE Ready"}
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
                    {turn.attempts.some((a) => !a["passed?"] && a.detail) && (
                      <div className="space-y-1">
                        {turn.attempts
                          .filter((a) => !a["passed?"] && a.detail)
                          .map((a) => (
                            <pre
                              key={`${turn.id}-err-${a.turn}`}
                              className="rounded bg-destructive/5 border border-destructive/20 p-2 text-[10px] font-mono text-destructive overflow-x-auto max-h-28 whitespace-pre-wrap"
                            >
                              {`T${a.turn} (${a.stage}): ${a.detail}`}
                            </pre>
                          ))}
                      </div>
                    )}
                    <div className="flex items-center justify-between pt-1 text-[11px] text-muted-foreground">
                      <span>
                        {turn.files_written.join(", ") || "no files"} · {turn.input_tokens + turn.output_tokens} tok
                        {turn.micro_usd > 0 ? ` · ${formatMicroUsd(turn.micro_usd)}` : " · $0.00"}
                      </span>
                      <div className="flex items-center gap-1">
                        {turn.diffs && turn.diffs.length > 0 && (
                          <Button
                            size="sm"
                            variant="ghost"
                            className="h-6 px-2 text-[11px]"
                            onClick={() =>
                              setOpenDiffTurns((prev) => ({ ...prev, [turn.id]: !prev[turn.id] }))
                            }
                          >
                            {openDiffTurns[turn.id] ? (
                              <ChevronDown className="size-3 mr-1" />
                            ) : (
                              <ChevronRight className="size-3 mr-1" />
                            )}
                            Diffs ({turn.diffs.length})
                          </Button>
                        )}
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
                    {openDiffTurns[turn.id] && turn.diffs && turn.diffs.length > 0 && (
                      <div className="mt-2 space-y-2 border-t border-border pt-2">
                        {turn.diffs.map((d) => (
                          <div key={`${turn.id}-${d.path}`} className="rounded border border-border bg-muted/40 overflow-hidden">
                            <div className="px-2.5 py-1 border-b border-border flex items-center justify-between text-[11px] font-mono">
                              <span className="flex items-center gap-1 font-medium">
                                <FileDiffIcon className="size-3" />
                                {d.path}
                              </span>
                              <span className="flex items-center gap-1.5">
                                <span className="text-emerald-600 dark:text-emerald-400">+{d.added_lines}</span>
                                <span className="text-destructive">-{d.removed_lines}</span>
                              </span>
                            </div>
                            <pre className="p-2 text-[10px] font-mono overflow-x-auto max-h-40 whitespace-pre-wrap">
                              {d.preview.split("\n").map((ln, idx) => (
                                <div
                                  key={idx}
                                  className={
                                    ln.startsWith("+") && !ln.startsWith("+++")
                                      ? "text-emerald-700 dark:text-emerald-300"
                                      : ln.startsWith("-") && !ln.startsWith("---")
                                        ? "text-destructive"
                                        : "text-muted-foreground"
                                  }
                                >
                                  {ln}
                                </div>
                              ))}
                            </pre>
                          </div>
                        ))}
                      </div>
                    )}
                  </div>
                ))
              )}
              {!sendingPrompt && lastPromptError && (
                <div className="rounded-lg border border-destructive/40 bg-destructive/10 p-3 space-y-2">
                  <div className="flex items-start justify-between gap-2">
                    <div className="flex items-center gap-1.5 text-xs font-medium text-destructive">
                      <AlertTriangle className="size-3.5 shrink-0" />
                      Builder request failed
                    </div>
                    <Button
                      size="sm"
                      variant="ghost"
                      className="h-5 px-1.5 text-[11px]"
                      onClick={() => setLastPromptError(null)}
                    >
                      Dismiss
                    </Button>
                  </div>
                  <p className="text-xs font-mono text-destructive break-words">{lastPromptError}</p>
                  {(/timedout|timeout|refused|180/i.test(lastPromptError)) && (
                    <p className="text-[11px] text-muted-foreground">
                      Tip: Ensure Ollama is running (`ollama serve`) and try setting Thinking to{" "}
                      <strong>No Think</strong> in the header for faster local responses.
                    </p>
                  )}
                  {liveProgress.length > 0 && (
                    <div className="flex flex-wrap gap-1 pt-1">
                      {liveProgress.map((ev) => (
                        <Badge key={`err-${ev.run_id}-${ev.seq}`} variant="outline" className="text-[10px] font-mono">
                          {ev.turn > 0 ? `T${ev.turn}: ` : ""}
                          {ev.stage}
                        </Badge>
                      ))}
                    </div>
                  )}
                </div>
              )}
              {sendingPrompt && (
                <div className="rounded-lg border border-border bg-muted/50 p-3 space-y-2">
                  <div className="flex items-center gap-2 text-xs font-medium">
                    <Loader2 className="size-3.5 animate-spin" />
                    Live Builder Pipeline
                  </div>
                  <div className="flex flex-wrap gap-1.5">
                    {liveProgress.length === 0 ? (
                      <Badge variant="outline" className="text-[10px]">starting...</Badge>
                    ) : (
                      liveProgress.map((ev) => (
                        <Badge key={`${ev.run_id}-${ev.seq}`} variant="secondary" className="text-[10px] font-mono">
                          {ev.turn > 0 ? `T${ev.turn}: ` : ""}{ev.stage}
                        </Badge>
                      ))
                    )}
                  </div>
                </div>
              )}
            </div>

            <Separator />

            {/* Context target files + Composer */}
            <div className="space-y-2">
              <div className="flex flex-wrap items-center gap-1">
                <span className="text-[11px] text-muted-foreground mr-1">Context files:</span>
                {sortedContextFiles.slice(0, 8).map((f) => {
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
              <TabsList className="flex-wrap h-auto">
                <TabsTrigger value="readiness">
                  <ShieldCheck className="size-3.5 mr-1.5" />
                  Readiness ({state.readiness.ready_count}/{state.readiness.total_count})
                </TabsTrigger>
                <TabsTrigger value="preview">
                  <Monitor className="size-3.5 mr-1.5" />
                  Preview
                </TabsTrigger>
                <TabsTrigger
                  value="inspector"
                  onClick={() => {
                    if (!inspector) void loadInspector();
                  }}
                >
                  <Database className="size-3.5 mr-1.5" />
                  Inspector
                </TabsTrigger>
                <TabsTrigger
                  value="scaffold"
                  onClick={() => {
                    if (!inspector) void loadInspector();
                  }}
                >
                  <Rocket className="size-3.5 mr-1.5" />
                  Scaffold &amp; Ship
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
                  Undo ({state.checkpoints.length})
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

            {/* Tab 5: Inspector (Feature Specs, SQLite & MoDB Tables, Modb.World Approvals) */}
            <TabsContent value="inspector" className="space-y-3">
              <Card>
                <CardHeader className="flex flex-row items-center justify-between space-y-0 pb-3">
                  <div>
                    <CardTitle className="flex items-center gap-2">
                      <Database className="size-4" />
                      Workspace Inspector
                    </CardTitle>
                    <CardDescription>
                      Read-only `.feature.md` Executable Feature Maps, SQLite/MoDB tables, and speculative approvals.
                    </CardDescription>
                  </div>
                  <Button size="sm" variant="outline" onClick={() => void loadInspector()} disabled={loadingInspector}>
                    {loadingInspector ? <Loader2 className="size-3.5 animate-spin" /> : <RefreshCw className="size-3.5" />}
                    Refresh
                  </Button>
                </CardHeader>
                <CardContent className="space-y-4">
                  {!inspector ? (
                    <p className="text-xs text-muted-foreground">Click Refresh to inspect specs and storage engines.</p>
                  ) : (
                    <>
                      <div className="space-y-2">
                        <h4 className="text-xs font-semibold">Executable Feature Maps ({inspector.specs.length})</h4>
                        {inspector.specs.length === 0 ? (
                          <p className="text-xs text-muted-foreground">No `.feature.md` files found under workspace.</p>
                        ) : (
                          <div className="grid grid-cols-1 md:grid-cols-2 gap-2">
                            {inspector.specs.map((sp) => (
                              <div key={sp.path} className="rounded-lg border border-border p-3 space-y-1.5">
                                <div className="flex items-center justify-between gap-2">
                                  <span className="text-xs font-semibold truncate">{sp.title}</span>
                                  <Badge variant="outline">{sp.scenarios} scenario(s)</Badge>
                                </div>
                                <p className="text-[11px] font-mono text-muted-foreground">{sp.path}</p>
                                <pre className="text-[10px] font-mono bg-muted/50 rounded p-2 whitespace-pre-wrap max-h-24 overflow-y-auto">
                                  {sp.preview}
                                </pre>
                              </div>
                            ))}
                          </div>
                        )}
                      </div>

                      <Separator />

                      <div className="space-y-2">
                        <h4 className="text-xs font-semibold">SQLite &amp; MoDB Databases ({inspector.databases.length})</h4>
                        {inspector.databases.length === 0 ? (
                          <p className="text-xs text-muted-foreground">
                            No `.sqlite` or `.modb` database files generated yet in this workspace.
                          </p>
                        ) : (
                          inspector.databases.map((db) => (
                            <div key={db.path} className="rounded-lg border border-border p-3 space-y-2">
                              <div className="flex items-center justify-between gap-2">
                                <span className="text-xs font-mono font-semibold">{db.path}</span>
                                <div className="flex items-center gap-1.5">
                                  <Badge variant="secondary">{db.kind}</Badge>
                                  <Badge variant="outline">{db.size_bytes} B</Badge>
                                </div>
                              </div>
                              {db.error && <p className="text-xs text-destructive">{db.error}</p>}
                              {db.tables.map((t) => (
                                <div key={`${db.path}-${t.name}`} className="rounded bg-muted/40 p-2 space-y-1">
                                  <div className="flex items-center justify-between text-[11px] font-mono">
                                    <span className="font-semibold">{t.name}</span>
                                    <span className="text-muted-foreground">{t.row_count} row(s)</span>
                                  </div>
                                  {t.sample_rows.length > 0 && (
                                    <pre className="text-[10px] font-mono text-muted-foreground overflow-x-auto max-h-28">
                                      {t.sample_rows.join("\n")}
                                    </pre>
                                  )}
                                </div>
                              ))}
                              {db.audit_tail.length > 0 && (
                                <div className="space-y-1">
                                  <span className="text-[11px] font-semibold">MoDB Ledger Audit Tail</span>
                                  <pre className="text-[10px] font-mono bg-muted rounded p-2 overflow-x-auto">
                                    {db.audit_tail.join("\n")}
                                  </pre>
                                </div>
                              )}
                            </div>
                          ))
                        )}
                      </div>

                      {inspector.approvals.length > 0 && (
                        <>
                          <Separator />
                          <div className="space-y-2">
                            <h4 className="text-xs font-semibold">Speculative Modb.World Approvals ({inspector.approvals.length})</h4>
                            {inspector.approvals.map((ap) => (
                              <div key={ap.world_id} className="rounded-lg border border-border p-3 flex items-center justify-between gap-2">
                                <div>
                                  <p className="text-xs font-semibold">{ap.action_name} · {ap.world_id}</p>
                                  <p className="text-[11px] text-muted-foreground">{ap.principal} — {ap.reason}</p>
                                </div>
                                <Badge variant="warning">{ap.status}</Badge>
                              </div>
                            ))}
                          </div>
                        </>
                      )}
                    </>
                  )}
                </CardContent>
              </Card>
            </TabsContent>

            {/* Tab 6: Scaffold (`arvo gen` + Verified Blueprints) & Ship (`arvo build` / `arvo deploy`) */}
            <TabsContent value="scaffold" className="space-y-3">
              {/* Generators */}
              <Card>
                <CardHeader className="pb-3">
                  <CardTitle className="flex items-center gap-2 text-sm">
                    <Layers className="size-4" />
                    Code Generators (<code>arvo gen</code>)
                  </CardTitle>
                  <CardDescription>
                    Generate inspectable vertical slices (Mo module, React page, Feature Map, mutant) with automatic checkpoints.
                  </CardDescription>
                </CardHeader>
                <CardContent className="space-y-3">
                  <div className="grid grid-cols-1 md:grid-cols-4 gap-2">
                    <Select value={genKind} onValueChange={setGenKind}>
                      <SelectTrigger className="text-xs h-8">
                        <SelectValue />
                      </SelectTrigger>
                      <SelectContent>
                        {["resource", "auth", "page", "job", "mcp-tool", "ai-agent", "approval-action"].map((k) => (
                          <SelectItem key={k} value={k}>{k}</SelectItem>
                        ))}
                      </SelectContent>
                    </Select>
                    <Input value={genName} onChange={(e) => setGenName(e.target.value)} placeholder="Name" className="h-8 text-xs font-mono" />
                    <Input value={genFields} onChange={(e) => setGenFields(e.target.value)} placeholder="title:Text,amount:Int" className="h-8 text-xs font-mono" />
                    <Select value={genDb} onValueChange={setGenDb}>
                      <SelectTrigger className="text-xs h-8">
                        <SelectValue />
                      </SelectTrigger>
                      <SelectContent>
                        <SelectItem value="modb">modb</SelectItem>
                        <SelectItem value="sqlite">sqlite</SelectItem>
                      </SelectContent>
                    </Select>
                  </div>
                  <div className="flex flex-wrap gap-2">
                    <Button size="sm" variant="outline" disabled={runningGen} onClick={() => void runGenerator(true)}>
                      {runningGen ? <Loader2 className="size-3.5 animate-spin" /> : "Dry Run"}
                    </Button>
                    <Button size="sm" disabled={runningGen} onClick={() => void runGenerator(false)}>
                      {runningGen ? <Loader2 className="size-3.5 animate-spin" /> : "Apply (Checkpoint)"}
                    </Button>
                  </div>
                  {genOutput && (
                    <pre className="text-[11px] font-mono bg-muted rounded p-2.5 overflow-x-auto max-h-36 whitespace-pre-wrap">
                      {genOutput}
                    </pre>
                  )}
                </CardContent>
              </Card>

              {/* Verified Blueprints */}
              <Card>
                <CardHeader className="pb-3">
                  <CardTitle className="text-sm">Verified Business Blueprints (<code>arvo new --blueprint</code>)</CardTitle>
                  <CardDescription>
                    Scaffold production-verified full-stack foundations ready for Arvo Studio customization.
                  </CardDescription>
                </CardHeader>
                <CardContent className="space-y-3">
                  <div className="grid grid-cols-1 md:grid-cols-3 gap-2">
                    {state.blueprints.map((bp) => (
                      <button
                        key={bp.id}
                        type="button"
                        onClick={() => pickBlueprint(bp)}
                        className={`text-left rounded-lg border p-3 space-y-1.5 cursor-pointer transition-colors ${
                          selectedBp === bp.id ? "border-primary bg-primary/5" : "border-border hover:bg-muted/40"
                        }`}
                      >
                        <div className="flex items-center justify-between gap-1">
                          <span className="text-xs font-semibold">{bp.name}</span>
                          <Badge variant="outline" className="text-[10px]">
                            {bp["requires_modb?"] ? "modb" : "modb|sqlite"}
                          </Badge>
                        </div>
                        <p className="text-[11px] text-muted-foreground">{bp.tagline}</p>
                      </button>
                    ))}
                  </div>
                  <div className="grid grid-cols-1 md:grid-cols-4 gap-2">
                    <Input value={bpAppName} onChange={(e) => setBpAppName(e.target.value)} placeholder="app-name" className="h-8 text-xs font-mono" />
                    <Input value={bpTargetDir} onChange={(e) => setBpTargetDir(e.target.value)} placeholder="apps/my-app" className="h-8 text-xs font-mono md:col-span-2" />
                    <Select
                      value={bpDb}
                      onValueChange={setBpDb}
                      disabled={state.blueprints.find((b) => b.id === selectedBp)?.["requires_modb?"]}
                    >
                      <SelectTrigger className="text-xs h-8">
                        <SelectValue />
                      </SelectTrigger>
                      <SelectContent>
                        <SelectItem value="modb">modb</SelectItem>
                        <SelectItem value="sqlite">sqlite</SelectItem>
                      </SelectContent>
                    </Select>
                  </div>
                  <Button size="sm" onClick={() => void scaffoldBlueprint()} disabled={runningBp}>
                    {runningBp ? <Loader2 className="size-3.5 animate-spin" /> : "Scaffold Blueprint"}
                  </Button>
                  {bpResult && (
                    <div className="rounded border border-border bg-muted/40 p-2.5 space-y-1 text-xs">
                      <p className="font-mono font-semibold">{bpResult.studio_cmd}</p>
                      <pre className="text-[10px] font-mono overflow-x-auto max-h-28 whitespace-pre-wrap">
                        {bpResult.output}
                      </pre>
                    </div>
                  )}
                </CardContent>
              </Card>

              {/* Build & Ship */}
              <Card>
                <CardHeader className="pb-3 flex flex-row items-center justify-between space-y-0">
                  <div>
                    <CardTitle className="flex items-center gap-2 text-sm">
                      <GitBranch className="size-4" />
                      Build &amp; Ship (<code>arvo build</code> / <code>deploy --blue-green</code>)
                    </CardTitle>
                    <CardDescription>
                      {inspector?.git["available?"]
                        ? `Branch: ${inspector.git.branch} · Working tree dirty files: ${inspector.git.dirty_count}`
                        : "Git status optional; Verify Full required before live shipping."}
                    </CardDescription>
                  </div>
                  <Badge variant={state.readiness.overall_status === "ready" ? "success" : "warning"}>
                    {state.readiness.ready_count}/{state.readiness.total_count} Gates
                  </Badge>
                </CardHeader>
                <CardContent className="space-y-3">
                  <div className="grid grid-cols-1 md:grid-cols-2 gap-2">
                    <Input value={deployHost} onChange={(e) => setDeployHost(e.target.value)} placeholder="target.exe.xyz (for deploy)" className="h-8 text-xs font-mono" />
                    <Input value={deployService} onChange={(e) => setDeployService(e.target.value)} placeholder="systemd service name (optional)" className="h-8 text-xs font-mono" />
                  </div>
                  <div className="flex flex-wrap gap-2">
                    {(["build-plan", "build", "deploy-init", "deploy-plan", "deploy-run"] as const).map((m) => (
                      <Button
                        key={m}
                        size="sm"
                        variant={m === "deploy-run" ? "default" : "outline"}
                        disabled={runningDeploy !== null}
                        onClick={() => void runDeploy(m)}
                      >
                        {runningDeploy === m && <Loader2 className="size-3 animate-spin" />}
                        {m}
                      </Button>
                    ))}
                  </div>
                  {deployOut && (
                    <pre className="text-[11px] font-mono bg-muted rounded p-2.5 overflow-x-auto max-h-40 whitespace-pre-wrap">
                      {deployOut.plan_json || deployOut.output}
                    </pre>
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
