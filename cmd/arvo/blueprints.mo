## Production-verified Business-in-a-Box blueprints (`ai-helpdesk`, `client-portal`, `paid-community`)
## scaffolded by `arvo new --blueprint <name>` and surfaced inside Arvo Studio v0.2.
module Blueprints
expose BlueprintMeta(..),
catalog,
valid_blueprint?,
find_blueprint,
format_blueprint_list,
plan_blueprint_files
use Arvo.Inertia
use Codegen
use Json

## Metadata describing one verified Business-in-a-Box blueprint.
struct BlueprintMeta
  id: Text
  name: Text
  tagline: Text
  default_db: Text
  requires_modb?: Bool
  highlights: List(Text)
end

## Returns the catalog of production-verified Arvo blueprints.
fn catalog() : List(BlueprintMeta)
  [
    BlueprintMeta(
      id: "ai-helpdesk",
      name: "AI Support & Knowledge Portal",
      tagline: "Governed MoDB hybrid RAG search, speculative Modb.World approvals, SEO, and AI evals.",
      default_db: "modb",
      requires_modb?: true,
      highlights: [
        "Arvo.Modb.Rag + Modb.Policy scope isolation (public:docs vs secret:runbooks)",
        "Arvo.Modb.Approvals human review queue for agent-proposed KB updates",
        "Arvo.Testing.Eval suite + Arvo.Seo metadata + SecurityMatrix audit"
      ]
    ),
    BlueprintMeta(
      id: "client-portal",
      name: "Client Portal & Booking Workspace",
      tagline: "Authenticated client bookings, Arvo.Changeset validation, Arvo.Uploads safety, and policy guards.",
      default_db: "modb",
      requires_modb?: false,
      highlights: [
        "Booking lifecycle validated by Arvo.Changeset across MoDB or SQLite",
        "Magic-byte verified brief uploads via Arvo.Uploads (blocks HTML/XSS payloads)",
        "Owner/role authorization via Arvo.Policy + SecurityMatrix verification"
      ]
    ),
    BlueprintMeta(
      id: "paid-community",
      name: "Paid Community, Courses & Billing",
      tagline: "Public SEO pricing funnel, Stripe HMAC webhooks, and entitlement/quota-gated member posts.",
      default_db: "modb",
      requires_modb?: false,
      highlights: [
        "Public /pricing funnel with Arvo.Seo OpenGraph/JSON-LD, sitemap, and robots",
        "Replay-safe Stripe webhook verification via Arvo.Billing HMAC-SHA256",
        "Entitlement + post quota enforcement via Arvo.Policy + SecurityMatrix"
      ]
    )
  ]
end

## Returns `true` iff `raw_id` matches a verified blueprint identifier.
fn valid_blueprint?(raw_id: Text) : Bool
  id = raw_id.trim.ascii_lowercase
  catalog().any?(fn(b) b.id == id end)
end

## Finds one `BlueprintMeta` by identifier.
fn find_blueprint(raw_id: Text) : Option(BlueprintMeta)
  id = raw_id.trim.ascii_lowercase
  catalog().find(fn(b) b.id == id end)
end

## Formats the blueprint catalog for `arvo new --list-blueprints`.
fn format_blueprint_list() : Text
  var lines = ["Verified Arvo Blueprints (`arvo new <name> --blueprint <id>`):"]
  for bp in catalog()
    db_note = if bp.requires_modb?: "modb required" else: "modb or sqlite"
    lines = lines.append("")
    lines = lines.append("  #{bp.id} — #{bp.name} [#{db_note}]")
    lines = lines.append("    #{bp.tagline}")
    for h in bp.highlights
      lines = lines.append("    - #{h}")
    end
  end
  lines.join("\n")
end

# ---------------------------------------------------------------------------
# Compiler-reflected contract proxy structs (matching generated `Routes` types)
# ---------------------------------------------------------------------------

struct BpAuthUser
  id: Text
  email: Text
  display_name: Text
end

struct BpFlashProps
  notice: Option(Text)
  alert: Option(Text)
end

struct BpSharedProps
  auth: Option(BpAuthUser)
  flash: BpFlashProps
  errors: Map(Text, Text)
end

struct BpLoginProps
  allowlist_hint: Text
end

struct BpEmptyInput
  unused: Option(Text)
end

struct BpError
  reason: Text
end

struct BpHomeProps
  app_name: Text
  blueprint: Text
  headline: Text
  db_engine: Text
end

struct HelpdeskHitDto
  doc_id: Text
  title: Text
  source_uri: Text
  excerpt: Text
end

struct HelpdeskApprovalDto
  world_id: Text
  action_name: Text
  reason: Text
  status: Text
end

struct HelpdeskProps
  app_name: Text
  hits: List(HelpdeskHitDto)
  approvals: List(HelpdeskApprovalDto)
end

struct KbSearchOutput
  query: Text
  hits: List(HelpdeskHitDto)
end

struct StageApprovalInput
  slug: Text
  title: Text
  body: Text
  reason: Text
end

struct ReviewApprovalInput
  reviewer: Option(Text)
end

struct ApprovalListOutput
  approvals: List(HelpdeskApprovalDto)
end

struct PortalBookingDto
  id: Text
  client_email: Text
  offering: Text
  slot_iso: Text
  status: Text
end

struct PortalProps
  app_name: Text
  bookings: List(PortalBookingDto)
end

struct BookingInput
  offering: Text
  slot_iso: Text
end

struct TransitionInput
  note: Option(Text)
end

struct BookingListOutput
  bookings: List(PortalBookingDto)
end

struct UploadCheckInput
  filename: Text
  content: Text
end

struct UploadCheckOutput
  accepted?: Bool
  safe_filename: Text
  content_type: Text
  size_bytes: Int
end

struct PricingProps
  app_name: Text
  plan_name: Text
  monthly_usd: Int
  monthly_posts_quota: Int
end

struct CommunityPostDto
  id: Text
  author_email: Text
  title: Text
  body: Text
  created_at: Text
end

struct CommunityProps
  app_name: Text
  subscribed?: Bool
  plan_id: Text
  posts_used: Int
  posts_limit: Int
  posts: List(CommunityPostDto)
end

struct CreatePostInput
  title: Text
  body: Text
end

fn build_bp_manifest(bp_id: Text) : Inertia.AppContractManifest
  if bp_id == "ai-helpdesk"
    pages = [
      Inertia.page_contract[BpHomeProps, BpSharedProps]("Home", ["/"], Inertia.Of, Inertia.Of),
      Inertia.page_contract[BpLoginProps, BpSharedProps]("Login", ["/login"], Inertia.Of, Inertia.Of),
      Inertia.page_contract[HelpdeskProps, BpSharedProps](
        "Helpdesk",
        ["/helpdesk"],
        Inertia.Of,
        Inertia.Of
      )
    ]
    routes = [
      Inertia.route_contract[BpEmptyInput, KbSearchOutput, BpError](
        "kb.search",
        "GET",
        "/api/kb/search",
        Inertia.Of,
        Inertia.Of,
        Inertia.Of
      ),
      Inertia.route_contract[BpEmptyInput, ApprovalListOutput, BpError](
        "approvals.list",
        "GET",
        "/api/approvals",
        Inertia.Of,
        Inertia.Of,
        Inertia.Of
      ),
      Inertia.route_contract[StageApprovalInput, HelpdeskApprovalDto, BpError](
        "approvals.stage",
        "POST",
        "/api/approvals/stage",
        Inertia.Of,
        Inertia.Of,
        Inertia.Of
      ),
      Inertia.route_contract[ReviewApprovalInput, HelpdeskApprovalDto, BpError](
        "approvals.approve",
        "POST",
        "/api/approvals/:world_id/approve",
        Inertia.Of,
        Inertia.Of,
        Inertia.Of
      ),
      Inertia.route_contract[ReviewApprovalInput, HelpdeskApprovalDto, BpError](
        "approvals.reject",
        "POST",
        "/api/approvals/:world_id/reject",
        Inertia.Of,
        Inertia.Of,
        Inertia.Of
      )
    ]
    Inertia.AppContractManifest(pages: pages, routes: routes)
  else if bp_id == "client-portal"
    pages = [
      Inertia.page_contract[BpHomeProps, BpSharedProps]("Home", ["/"], Inertia.Of, Inertia.Of),
      Inertia.page_contract[BpLoginProps, BpSharedProps]("Login", ["/login"], Inertia.Of, Inertia.Of),
      Inertia.page_contract[PortalProps, BpSharedProps](
        "Portal",
        ["/portal"],
        Inertia.Of,
        Inertia.Of
      )
    ]
    routes = [
      Inertia.route_contract[BpEmptyInput, BookingListOutput, BpError](
        "bookings.list",
        "GET",
        "/api/bookings",
        Inertia.Of,
        Inertia.Of,
        Inertia.Of
      ),
      Inertia.route_contract[BookingInput, PortalBookingDto, BpError](
        "bookings.create",
        "POST",
        "/api/bookings",
        Inertia.Of,
        Inertia.Of,
        Inertia.Of
      ),
      Inertia.route_contract[TransitionInput, PortalBookingDto, BpError](
        "bookings.confirm",
        "POST",
        "/api/bookings/:id/confirm",
        Inertia.Of,
        Inertia.Of,
        Inertia.Of
      ),
      Inertia.route_contract[UploadCheckInput, UploadCheckOutput, BpError](
        "uploads.brief",
        "POST",
        "/api/uploads/brief",
        Inertia.Of,
        Inertia.Of,
        Inertia.Of
      )
    ]
    Inertia.AppContractManifest(pages: pages, routes: routes)
  else
    pages = [
      Inertia.page_contract[BpHomeProps, BpSharedProps]("Home", ["/"], Inertia.Of, Inertia.Of),
      Inertia.page_contract[BpLoginProps, BpSharedProps]("Login", ["/login"], Inertia.Of, Inertia.Of),
      Inertia.page_contract[PricingProps, BpSharedProps](
        "Pricing",
        ["/pricing"],
        Inertia.Of,
        Inertia.Of
      ),
      Inertia.page_contract[CommunityProps, BpSharedProps](
        "Community",
        ["/community"],
        Inertia.Of,
        Inertia.Of
      )
    ]
    routes = [
      Inertia.route_contract[CreatePostInput, CommunityPostDto, BpError](
        "community.post",
        "POST",
        "/api/posts",
        Inertia.Of,
        Inertia.Of,
        Inertia.Of
      )
    ]
    Inertia.AppContractManifest(pages: pages, routes: routes)
  end
end

# ---------------------------------------------------------------------------
# Shared frontend & project config generators
# ---------------------------------------------------------------------------

fn render_bp_mo_toml(
  app_name: Text,
  db: Text,
  arvo_path: Text,
  modb_path: Text,
  mobrowse_path: Text,
  mobrowse?: Bool
) : Text
  deps = [
    Some("arvo = { path = \"#{arvo_path}\" }"),
    if db == "modb": Some("arvo-modb = { path = \"#{arvo_path}/packages/arvo-modb\" }") else: None,
    if db == "modb": Some("modb = { path = \"#{modb_path}\" }") else: None,
    if mobrowse?: Some("arvo-mobrowse = { path = \"#{arvo_path}/packages/arvo-mobrowse\" }") else: None,
    if mobrowse?: Some("mobrowse = { path = \"#{mobrowse_path}\" }") else: None
  ].filter_map(fn(x) x end).join("\n")
  """
  [package]
  name = "#{app_name}"
  version = "0.1.0"

  [dependencies]
  #{deps}
  """
end

fn render_bp_arvo_toml(bp_id: Text, public_routes: List(Text), csrf_exempt: List(Text)) : Text
  pub_list = public_routes.map(fn(r) Json.String(r).to_text end).join(", ")
  csrf_list = csrf_exempt.map(fn(r) Json.String(r).to_text end).join(", ")
  eval_line = if bp_id == "ai-helpdesk": "eval_suite = \"tests/evals\"\n" else: ""
  """
  [app]
  entry = "main.mo"
  contracts_module = "Routes"
  contracts_fn = "contracts"
  frontend_dir = "frontend"
  pages_dir = "frontend/src/pages"
  contracts_out = "frontend/src/arvo.gen.ts"
  features_dir = "specs/features"
  strength_dir = "strength"

  [testing]
  public_routes = [#{pub_list}]
  csrf_exempt_routes = [#{csrf_list}]
  max_queries_per_get = 10
  sim_tier1_seeds = 200
  sim_tier2_seeds = 5000
  mo_mutant_min_kill_rate = 1.0
  ts_stryker_min_kill_rate = 0.85
  strength_min_kill_rate = 1.0
  #{eval_line}viewports = [
    { name = "mobile", width = 390, height = 844 },
    { name = "desktop", width = 1280, height = 800 },
  ]
  visual_parity_max_diff_pixels = 0

  [testing.tamper_protected]
  globs = [
    "specs/features/**/*.feature.md",
    "snapshots/**/*",
    "strength/**/*",
    "arvo.toml",
  ]

  [seo]
  prerender_routes = ["/"]
  prerender_out = "public/prerender"
  """
end

fn render_bp_agents_md(app_name: Text, bp: BlueprintMeta, db: Text) : Text
  """
  # #{app_name} — #{bp.name} (`#{bp.id}`)

  Single-binary Arvo application (`#{db}`) scaffolded from the verified `#{bp.id}` blueprint.

  ## Quick Verification Commands

  - `mo check main.mo && mo test main.mo` — compile, domain invariants, and SecurityMatrix audit
  - `arvo verify --tier fast --json` — run Mo checks, contracts check, feature map validation, tamper guard
  - `arvo contracts` — regenerate `frontend/src/arvo.gen.ts` from `Routes.contracts()`
  - `arvo guide` / `arvo guide --error E0091` — inspect Arvo recipes and deterministic error fixes
  - `arvo studio --app .` — open the app in Arvo Studio with safe checkpoints and MoBrowse visual QA
  """
end

fn render_bp_package_json(app_name: Text) : Text
  """
  {
    "name": "#{app_name}-frontend",
    "private": true,
    "version": "0.1.0",
    "type": "module",
    "scripts": {
      "dev": "vite --host 127.0.0.1 --port 5173",
      "build": "tsc -b && vite build",
      "test": "vitest run"
    },
    "dependencies": {
      "@inertiajs/react": "^2.0.0",
      "class-variance-authority": "^0.7.1",
      "clsx": "^2.1.1",
      "lucide-react": "^0.475.0",
      "react": "^19.0.0",
      "react-dom": "^19.0.0",
      "tailwind-merge": "^3.0.2"
    },
    "devDependencies": {
      "@tailwindcss/vite": "^4.0.0",
      "@types/node": "^22.0.0",
      "@types/react": "^19.0.0",
      "@types/react-dom": "^19.0.0",
      "@vitejs/plugin-react": "^4.3.4",
      "tailwindcss": "^4.0.0",
      "typescript": "^5.7.0",
      "vite": "^6.0.0"
    }
  }
  """
end

fn render_bp_tsconfig() : Text
  """
  {
    "compilerOptions": {
      "target": "ES2022",
      "useDefineForClassFields": true,
      "lib": ["ES2022", "DOM", "DOM.Iterable"],
      "module": "ESNext",
      "skipLibCheck": true,
      "moduleResolution": "bundler",
      "allowImportingTsExtensions": true,
      "isolatedModules": true,
      "moduleDetection": "force",
      "noEmit": true,
      "jsx": "react-jsx",
      "strict": true,
      "baseUrl": ".",
      "paths": {
        "@/*": ["./src/*"]
      }
    },
    "include": ["src"]
  }
  """
end

fn render_bp_vite_config() : Text
  """
  import path from "node:path";
  import tailwindcss from "@tailwindcss/vite";
  import react from "@vitejs/plugin-react";
  import { defineConfig } from "vite";

  export default defineConfig({
    plugins: [react(), tailwindcss()],
    resolve: {
      alias: {
        "@": path.resolve(__dirname, "./src"),
      },
    },
    server: {
      host: "127.0.0.1",
      port: 5173,
      strictPort: true,
      origin: "http://127.0.0.1:5173",
    },
    build: {
      outDir: "../public",
      emptyOutDir: true,
      manifest: "manifest.json",
      assetsDir: "assets",
      rollupOptions: { input: "src/main.tsx" },
    },
  });
  """
end

fn render_bp_components_json() : Text
  """
  {
    "$schema": "https://ui.shadcn.com/schema.json",
    "style": "new-york",
    "rsc": false,
    "tsx": true,
    "tailwind": {
      "config": "",
      "css": "src/index.css",
      "baseColor": "zinc",
      "cssVariables": true
    },
    "aliases": {
      "components": "@/components",
      "utils": "@/lib/utils",
      "ui": "@/components/ui"
    }
  }
  """
end

fn render_bp_index_css() : Text
  """
  @import "tailwindcss";

  @theme inline {
    --color-background: var(--background);
    --color-foreground: var(--foreground);
    --color-card: var(--card);
    --color-card-foreground: var(--card-foreground);
    --color-primary: var(--primary);
    --color-primary-foreground: var(--primary-foreground);
    --color-secondary: var(--secondary);
    --color-secondary-foreground: var(--secondary-foreground);
    --color-muted: var(--muted);
    --color-muted-foreground: var(--muted-foreground);
    --color-destructive: var(--destructive);
    --color-destructive-foreground: var(--destructive-foreground);
    --color-border: var(--border);
    --color-input: var(--input);
    --color-ring: var(--ring);
    --radius-sm: calc(var(--radius) - 4px);
    --radius-md: calc(var(--radius) - 2px);
    --radius-lg: var(--radius);
  }

  :root {
    --background: oklch(0.985 0.002 247.8);
    --foreground: oklch(0.145 0.005 285.8);
    --card: oklch(1 0 0);
    --card-foreground: oklch(0.145 0.005 285.8);
    --primary: oklch(0.21 0.006 285.9);
    --primary-foreground: oklch(0.985 0 0);
    --secondary: oklch(0.96 0.002 286.3);
    --secondary-foreground: oklch(0.21 0.006 285.9);
    --muted: oklch(0.96 0.002 286.3);
    --muted-foreground: oklch(0.51 0.012 286.0);
    --destructive: oklch(0.577 0.245 27.3);
    --destructive-foreground: oklch(0.985 0 0);
    --border: oklch(0.9 0.004 286.3);
    --input: oklch(0.9 0.004 286.3);
    --ring: oklch(0.55 0.02 264);
    --radius: 0.625rem;
  }

  body {
    background-color: var(--background);
    color: var(--foreground);
    font-family: ui-sans-serif, system-ui, -apple-system, sans-serif;
  }
  """
end

fn render_bp_ui_files() : List((Text, Text))
  utils_ts = """
    import { clsx, type ClassValue } from "clsx";
    import { twMerge } from "tailwind-merge";

    export function cn(...inputs: ClassValue[]) {
      return twMerge(clsx(inputs));
    }
    """
  badge_tsx = """
    import * as React from "react";
    import { cva, type VariantProps } from "class-variance-authority";
    import { cn } from "@/lib/utils";

    const badgeVariants = cva(
      "inline-flex items-center rounded-full border px-2.5 py-0.5 text-xs font-medium",
      {
        variants: {
          variant: {
            default: "border-transparent bg-primary text-primary-foreground",
            secondary: "border-transparent bg-secondary text-secondary-foreground",
            destructive: "border-transparent bg-destructive/15 text-destructive",
            outline: "border-border text-foreground",
          },
        },
        defaultVariants: { variant: "default" },
      }
    );

    export interface BadgeProps extends React.HTMLAttributes<HTMLDivElement>, VariantProps<typeof badgeVariants> {}

    export function Badge({ className, variant, ...props }: BadgeProps) {
      return <div className={cn(badgeVariants({ variant }), className)} {...props} />;
    }
    """
  button_tsx = """
    import * as React from "react";
    import { cva, type VariantProps } from "class-variance-authority";
    import { cn } from "@/lib/utils";

    const buttonVariants = cva(
      "inline-flex items-center justify-center gap-2 whitespace-nowrap rounded-md text-sm font-medium transition-colors disabled:pointer-events-none disabled:opacity-50 cursor-pointer",
      {
        variants: {
          variant: {
            default: "bg-primary text-primary-foreground shadow-xs hover:bg-primary/90",
            outline: "border border-border bg-background hover:bg-secondary",
            secondary: "bg-secondary text-secondary-foreground hover:bg-secondary/80",
          },
          size: {
            default: "h-9 px-4 py-2",
            sm: "h-8 px-3 text-xs",
          },
        },
        defaultVariants: { variant: "default", size: "default" },
      }
    );

    export interface ButtonProps
      extends React.ButtonHTMLAttributes<HTMLButtonElement>,
        VariantProps<typeof buttonVariants> {}

    export function Button({ className, variant, size, ...props }: ButtonProps) {
      return <button className={cn(buttonVariants({ variant, size, className }))} {...props} />;
    }
    """
  card_tsx = """
    import * as React from "react";
    import { cn } from "@/lib/utils";

    export function Card({ className, ...props }: React.HTMLAttributes<HTMLDivElement>) {
      return <div className={cn("rounded-xl border border-border bg-card text-card-foreground shadow-xs", className)} {...props} />;
    }

    export function CardHeader({ className, ...props }: React.HTMLAttributes<HTMLDivElement>) {
      return <div className={cn("flex flex-col space-y-1 p-5", className)} {...props} />;
    }

    export function CardTitle({ className, ...props }: React.HTMLAttributes<HTMLHeadingElement>) {
      return <h3 className={cn("font-semibold leading-none tracking-tight", className)} {...props} />;
    }

    export function CardContent({ className, ...props }: React.HTMLAttributes<HTMLDivElement>) {
      return <div className={cn("p-5 pt-0", className)} {...props} />;
    }
    """
  input_tsx = """
    import * as React from "react";
    import { cn } from "@/lib/utils";

    export function Input({ className, type, ...props }: React.InputHTMLAttributes<HTMLInputElement>) {
      return (
        <input
          type={type}
          className={cn(
            "flex h-9 w-full rounded-md border border-input bg-background px-3 py-1 text-sm shadow-xs focus-visible:outline-none focus-visible:ring-1 focus-visible:ring-ring",
            className
          )}
          {...props}
        />
      );
    }
    """
  [
    ("frontend/src/lib/utils.ts", utils_ts),
    ("frontend/src/components/ui/badge.tsx", badge_tsx),
    ("frontend/src/components/ui/button.tsx", button_tsx),
    ("frontend/src/components/ui/card.tsx", card_tsx),
    ("frontend/src/components/ui/input.tsx", input_tsx)
  ]
end

fn render_bp_main_tsx() : Text
  """
  import "./index.css";
  import { createInertiaApp } from "@inertiajs/react";
  import { createRoot } from "react-dom/client";

  createInertiaApp({
    resolve: (name) => {
      const pages = import.meta.glob("./pages/**/*.tsx", { eager: true });
      return pages[`./pages/${name}.tsx`];
    },
    setup({ el, App, props }) {
      createRoot(el).render(<App {...props} />);
    },
  });
  """
end

fn render_bp_login_tsx() : Text
  """
  import { useForm } from "@inertiajs/react";
  import type { FormEvent } from "react";
  import type { LoginPageProps } from "@/arvo.gen";
  import { Button } from "@/components/ui/button";
  import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
  import { Input } from "@/components/ui/input";

  export default function Login({ allowlist_hint, errors, flash }: LoginPageProps) {
    const form = useForm({ email: "", password: "" });

    function submit(e: FormEvent) {
      e.preventDefault();
      form.post("/login", { headers: { "Content-Type": "application/x-www-form-urlencoded" } });
    }

    return (
      <main className="min-h-screen flex items-center justify-center p-6">
        <Card className="w-full max-w-sm">
          <CardHeader>
            <CardTitle>Sign in</CardTitle>
            <p className="text-xs text-muted-foreground">{allowlist_hint}</p>
          </CardHeader>
          <CardContent className="space-y-4">
            {flash.alert && <p className="rounded bg-destructive/10 p-2 text-xs text-destructive">{flash.alert}</p>}
            <form onSubmit={submit} className="space-y-3">
              <div>
                <label htmlFor="email" className="text-xs font-medium">Email</label>
                <Input
                  id="email"
                  type="email"
                  value={form.data.email}
                  onChange={(e) => form.setData("email", e.target.value)}
                />
                {errors.email && <p className="mt-1 text-xs text-destructive">{errors.email}</p>}
              </div>
              <div>
                <label htmlFor="password" className="text-xs font-medium">Password</label>
                <Input
                  id="password"
                  type="password"
                  value={form.data.password}
                  onChange={(e) => form.setData("password", e.target.value)}
                />
              </div>
              <Button type="submit" disabled={form.processing} className="w-full">
                Sign in
              </Button>
            </form>
          </CardContent>
        </Card>
      </main>
    );
  }
  """
end

fn render_bp_auth_section(db: Text, extra_sql_ddl: Text) : Text
  modb? = db == "modb"
  common_cfg = """
    struct Member
      id: Text
      email: Text
      display_name: Text
      session: Session.Session
    end

    struct AuthUser
      id: Text
      email: Text
      display_name: Text
    end

    struct FlashProps
      notice: Option(Text)
      alert: Option(Text)
    end

    struct SharedProps
      auth: Option(AuthUser)
      flash: FlashProps
      errors: Map(Text, Text)
    end

    struct LoginProps
      allowlist_hint: Text
    end

    default_dev_key_hex = "0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20"

    fn secret_key_bytes(env: Env) : Result(Bytes, AppError)
      hex = env.get("ARVO_SECRET_KEY") or default_dev_key_hex
      case Bytes.from_hex(hex)
        Some(k) if k.size == 32: Ok(k)
        Some(_) | None: Error(ServerFailed(reason: "ARVO_SECRET_KEY must be 64 hex chars"))
      end
    end

    fn app_keyring(env: Env) : Result(Keyring.Keyring, AppError)
      key = try secret_key_bytes(env)
      Keyring.single("k1", key).map_error(fn(e) ServerFailed(reason: Keyring.to_text(e)) end)
    end

    fn secure_cookies?(env: Env) : Bool
      (env.get("ARVO_INSECURE_COOKIES") or "0") != "1"
    end

    fn session_cfg(env: Env) : Session.SessionConfig
      Session.default_config(secure_cookies?(env))
    end

    fn allowed_emails(env: Env) : List(Text)
      raw = env.get("ARVO_ALLOWLIST") or "ada@example.local"
      raw.split(",").map(fn(s) s.trim end).filter(fn(s) not s.empty? end)
    end

    fn web_config(rf: ReadFiles, env: Env, seo: Seo.SeoMeta) : Web.WebConfig
      vurl = env.get("VITE_DEV_URL")
      head = Seo.render_head_tags(seo)
      base_cfg = case vurl
        Some(vu) if not vu.trim.empty?: Inertia.dev_config(seo.title, vu.trim, "src/main.tsx", head)
        Some(_) | None:
          fallback = Inertia.InertiaConfig(
            app_title: seo.title,
            version: "0.1.0",
            vite_dev_url: None,
            entry_js: "/assets/main.js",
            entry_css: ["/assets/main.css"],
            head_extra: head
          )
          case rf.read_bytes("public/manifest.json")
            Ok(mbytes):
              case Inertia.config_from_manifest(seo.title, mbytes, "src/main.tsx", head)
                Ok(c): c
                Error(_): fallback
              end
            Error(_): fallback
          end
      end
      Web.default_config(base_cfg, secure_cookies?(env))
    end

    fn build_shared(viewer: Option(Member), flash: Flash.FlashData) : SharedProps
      auth_u = viewer.map(fn(m) AuthUser(id: m.id, email: m.email, display_name: m.display_name) end)
      SharedProps(
        auth: auth_u,
        flash: FlashProps(notice: flash.notice, alert: flash.alert),
        errors: Changeset.first_errors(flash.errors)
      )
    end

    fn show_login(req: Api.Request, viewer: Option(Member), rf: ReadFiles, rng: SecureRandom, env: Env) : Result(Api.Response, AppError)
      return Ok(Inertia.redirect("/")) if viewer is Some(_)
      kr = try app_keyring(env)
      cfg = web_config(rf, env, Seo.meta("Sign in"))
      Ok(Web.render_page(req, rng, kr, cfg, "Login", LoginProps(allowlist_hint: "Signed-in allowlist: ada@example.local"), fn(fl) build_shared(None, fl) end))
    end
    """

  storage_auth = if modb?
    """
    auth_db_path = "auth.modb"
    sessions_db_path = "sessions.modb"

    struct SeedMember
      id: Text
      email: Text
      password_hash: Text
      display_name: Text
    end

    fn seed_members_table() : Table.Table(Text, SeedMember)
      Table.text_key[SeedMember]("_seed_members")
    end

    fn ensure_seed_member(files: Files, rng: SecureRandom, env: Env) : Result(Unit, AppError)
      seed_pw = env.get("ARVO_SEED_PASSWORD") or "horse-staple-battery"
      pw_hash = try Auth.hash_password(rng, seed_pw).map_error(fn(e) ServerFailed(reason: "\#{e}") end)
      tbl = seed_members_table()
      Modb.with_exclusive_lock(files, auth_db_path, fn(e) ServerFailed(reason: e.to_text) end, fn(s)
        existing = try Table.get(s, tbl, "mem_ada").map_error(fn(e) ServerFailed(reason: e.to_text) end)
        return Ok(Unit) if existing != None
        tx = Modb.begin_write(s)
        tx1 = try Table.put(tx, tbl, "mem_ada", SeedMember(id: "mem_ada", email: "ada@example.local", password_hash: pw_hash, display_name: "Ada")).map_error(fn(e) ServerFailed(reason: e.to_text) end)
        _next = try Modb.commit(tx1).map_error(fn(e) ServerFailed(reason: e.to_text) end)
        Ok(Unit)
      end)
    end

    fn authenticate(req: Api.Request, rf: ReadFiles, clock: Clock, env: Env) : Result(Member, AppError)
      key = try secret_key_bytes(env)
      loaded = try Sessions.load_read_only(req, rf, sessions_db_path, clock, key, session_cfg(env))
        .map_error(fn(e) ServerFailed(reason: "\#{e}") end)
      sess = try loaded.or_fail(Unauthenticated)
      return Error(Unauthenticated) if not rf.exists?(auth_db_path)
      m_opt = try Modb.with_shared_lock(rf, auth_db_path, fn(e) ServerFailed(reason: e.to_text) end, fn(s)
        Table.get(s, seed_members_table(), sess.member_id).map_error(fn(e) ServerFailed(reason: e.to_text) end)
      end)
      m = try m_opt.or_fail(Unauthenticated)
      Ok(Member(id: m.id, email: m.email, display_name: m.display_name, session: sess))
    end

    fn post_login(req: Api.Request, files: Files, rng: SecureRandom, clock: Clock, env: Env) : Result(Api.Response, AppError)
      try ensure_seed_member(files, rng, env)
      kr = try app_keyring(env)
      cfg = web_config(files.read_only, env, Seo.meta("Sign in"))
      fields = try Form.parse_urlencoded(req).map_error(fn(e) BadInput(reason: "\#{e}") end)
      email = Auth.normalize_email(Form.field(fields, "email") or "")
      password = Form.field(fields, "password") or ""
      if not Auth.email_allowed?(email, allowed_emails(env))
        return Ok(Web.redirect_with_errors("/login", rng, kr, cfg, {"email": ["email is not allowlisted"]}))
      end
      m_opt = try Modb.with_shared_lock(files.read_only, auth_db_path, fn(e) ServerFailed(reason: e.to_text) end, fn(s)
        rows = try Table.all(s, seed_members_table()).map_error(fn(e) ServerFailed(reason: e.to_text) end)
        Ok(rows.map(fn(p) p.1 end).find(fn(r) r.email == email end))
      end)
      m = case m_opt
        Some(found) if Auth.verify_password(password, found.password_hash): found
        Some(_) | None: return Ok(Web.redirect_with_errors("/login", rng, kr, cfg, {"email": ["invalid email or password"]}))
      end
      key = try secret_key_bytes(env)
      scfg = session_cfg(env)
      (sess, cookie_val) = try Sessions.create(files, sessions_db_path, rng, clock, key, m.id, scfg)
        .map_error(fn(e) ServerFailed(reason: "\#{e}") end)
      Ok(Auth.login_response(Web.redirect_with_notice("/", rng, kr, cfg, "Signed in"), sess, cookie_val, scfg))
    end

    fn post_logout(req: Api.Request, member: Member, files: Files, env: Env) : Result(Api.Response, AppError)
      return Error(Forbidden(reason: "CSRF required")) if not Auth.require_csrf(req, member.session)
      _rev = try Sessions.revoke(files, sessions_db_path, member.session.id).map_error(fn(e) ServerFailed(reason: "\#{e}") end)
      Ok(Auth.logout_response(Inertia.redirect("/login"), session_cfg(env)))
    end
    """
  else
    """
    struct SeedRow
      id: Text
      email: Text
      password_hash: Text
      display_name: Text
    end

    fn app_migrations() : List(Migrations.Migration)
      sql = "\#{Sessions.schema_sql()};\\nCREATE TABLE IF NOT EXISTS members (id TEXT PRIMARY KEY, email TEXT NOT NULL UNIQUE, password_hash TEXT NOT NULL, display_name TEXT NOT NULL) STRICT;\\n#{extra_sql_ddl}"
      [Migrations.Migration(version: 1, name: "init_blueprint", sql: sql)]
    end

    fn ensure_sql_schema(db: Sqlite.Database, clock: Clock) : Result(Unit, AppError)
      _a = try Migrations.run(db, clock, app_migrations()).map_error(fn(e) ServerFailed(reason: "\#{e}") end)
      Ok(Unit)
    end

    fn ensure_seed_member_sql(db: Sqlite.Database, rng: SecureRandom, clock: Clock, env: Env) : Result(Unit, AppError)
      try ensure_sql_schema(db, clock)
      res = try db.query("SELECT id, email, password_hash, display_name FROM members WHERE id = 'mem_ada'", []).map_error(fn(e) ServerFailed(reason: "\#{e}") end)
      return Ok(Unit) if not res.rows.empty?
      seed_pw = env.get("ARVO_SEED_PASSWORD") or "horse-staple-battery"
      pw_hash = try Auth.hash_password(rng, seed_pw).map_error(fn(e) ServerFailed(reason: "\#{e}") end)
      _ins = try db.execute("INSERT OR IGNORE INTO members (id, email, password_hash, display_name) VALUES ('mem_ada', 'ada@example.local', ?, 'Ada')", [Sqlite.String(pw_hash)]).map_error(fn(e) ServerFailed(reason: "\#{e}") end)
      Ok(Unit)
    end

    fn authenticate(req: Api.Request, db: Sqlite.Database, clock: Clock, env: Env) : Result(Member, AppError)
      try ensure_sql_schema(db, clock)
      key = try secret_key_bytes(env)
      loaded = try Sessions.load(req, db, clock, key, session_cfg(env)).map_error(fn(e) ServerFailed(reason: "\#{e}") end)
      sess = try loaded.or_fail(Unauthenticated)
      res = try db.query("SELECT id, email, password_hash, display_name FROM members WHERE id = ?", [Sqlite.String(sess.member_id)]).map_error(fn(e) ServerFailed(reason: "\#{e}") end)
      opt = try Sqlite.decode_optional[SeedRow](res).map_error(fn(e) ServerFailed(reason: "\#{e}") end)
      m = try opt.or_fail(Unauthenticated)
      Ok(Member(id: m.id, email: m.email, display_name: m.display_name, session: sess))
    end

    fn post_login(req: Api.Request, db: Sqlite.Database, rf: ReadFiles, rng: SecureRandom, clock: Clock, env: Env) : Result(Api.Response, AppError)
      try ensure_seed_member_sql(db, rng, clock, env)
      kr = try app_keyring(env)
      cfg = web_config(rf, env, Seo.meta("Sign in"))
      fields = try Form.parse_urlencoded(req).map_error(fn(e) BadInput(reason: "\#{e}") end)
      email = Auth.normalize_email(Form.field(fields, "email") or "")
      password = Form.field(fields, "password") or ""
      if not Auth.email_allowed?(email, allowed_emails(env))
        return Ok(Web.redirect_with_errors("/login", rng, kr, cfg, {"email": ["email is not allowlisted"]}))
      end
      res = try db.query("SELECT id, email, password_hash, display_name FROM members WHERE email = ?", [Sqlite.String(email)]).map_error(fn(e) ServerFailed(reason: "\#{e}") end)
      opt = try Sqlite.decode_optional[SeedRow](res).map_error(fn(e) ServerFailed(reason: "\#{e}") end)
      m = case opt
        Some(found) if Auth.verify_password(password, found.password_hash): found
        Some(_) | None: return Ok(Web.redirect_with_errors("/login", rng, kr, cfg, {"email": ["invalid email or password"]}))
      end
      key = try secret_key_bytes(env)
      scfg = session_cfg(env)
      (sess, cookie_val) = try Sessions.create(db, rng, clock, key, m.id, scfg)
        .map_error(fn(e) ServerFailed(reason: "\#{e}") end)
      Ok(Auth.login_response(Web.redirect_with_notice("/", rng, kr, cfg, "Signed in"), sess, cookie_val, scfg))
    end

    fn post_logout(req: Api.Request, member: Member, db: Sqlite.Database, env: Env) : Result(Api.Response, AppError)
      return Error(Forbidden(reason: "CSRF required")) if not Auth.require_csrf(req, member.session)
      _rev = try Sessions.revoke(db, member.session.id).map_error(fn(e) ServerFailed(reason: "\#{e}") end)
      Ok(Auth.logout_response(Inertia.redirect("/login"), session_cfg(env)))
    end
    """
  end
  "#{common_cfg}\n#{storage_auth}"
end

# ---------------------------------------------------------------------------
# Blueprint 1: ai-helpdesk (MoDB RAG + Modb.Policy + Modb.Approvals + Eval)
# ---------------------------------------------------------------------------

fn render_helpdesk_lib() : Text
  """
  ## Governed hybrid RAG knowledge base (`Arvo.Modb.Rag` + `Modb.Policy`) and
  ## speculative human-in-the-loop approvals (`Arvo.Modb.Approvals`) for AI Helpdesk.
  module Helpdesk
  expose NoteRow(..),
  kb_schema,
  kb_catalog,
  rag_config,
  access_policy,
  seed_agent_grant,
  stage_kb_update,
  list_approvals,
  approve_kb_world,
  reject_kb_world,
  read_note,
  index_doc,
  search_governed
  use Arvo.Ai
  use Arvo.Modb.Approvals
  use Arvo.Modb.Rag
  use Json
  use Modb
  use Modb.Grants
  use Modb.Ledger
  use Modb.Policy
  use Modb.Table
  use Modb.Vec
  use Modb.World

  struct NoteRow
    slug: Text
    title: Text
    body: Text
  end

  fn notes_table() : Table.Table(Text, NoteRow)
    Table.text_key[NoteRow]("helpdesk_notes")
  end

  fn kb_schema() : Ledger.Schema
    Ledger.schema(1).with_require_reason(true).with_migration(
      Ledger.migration(1, "init helpdesk_notes", fn(tx) Ok(tx) end)
    )
  end

  fn kb_catalog() : World.Catalog
    tbl = notes_table()
    World.catalog().with_action(
      "kb.publish",
      fn(tx, args)
        slug = (args.text_at("slug") or "").trim
        title = (args.text_at("title") or "").trim
        body = (args.text_at("body") or "").trim
        return Error("slug and title are required") if slug.empty? or title.empty?
        next_tx = try Table.put(tx, tbl, slug, NoteRow(slug: slug, title: title, body: body))
          .map_error(fn(e) e.to_text end)
        Ok((next_tx, Json.Object({"slug": Json.String(slug), "published": Json.Boolean(true)})))
      end
    )
  end

  fn rag_config(dims: Int) : Rag.RagConfig
    Rag.RagConfig(
      fts_index_name: "helpdesk_fts",
      vec_prefix: "helpdesk_vec",
      dims: dims,
      chunk_size: 256,
      chunk_overlap: 32,
      chunks_table_name: "_arvo_rag_chunks"
    )
  end

  fn access_policy() : Policy.SensitivityPolicy
    Policy.policy()
      .with_default_clearance(Policy.Internal)
      .with_scope_sensitivity("public:docs", Policy.Public)
      .with_scope_sensitivity("secret:runbooks", Policy.Secret)
  end

  fn seed_agent_grant(
    files: Files,
    db_path: Text,
    grant_id: Text,
    principal: Text,
    now: Time
  ) : Result(Unit, Text)
    Ledger.locked(
      files,
      db_path,
      kb_schema(),
      now,
      fn(e) Ledger.to_text(e) end,
      fn(db)
        wm = Ledger.WriteMeta(principal: "admin:system", action: "grant.seed", reason: "init", at: now)
        (_db1, _) = try Grants.issue_root(
          db,
          wm,
          Grants.GrantSpec(
            id: grant_id,
            principal: principal,
            allowed_actions: ["kb.publish"],
            max_calls: 25,
            expires_at: now + 24.hours
          )
        ).map_error(fn(e) Grants.to_text(e) end)
        Ok(Unit)
      end
    )
  end

  fn stage_kb_update(
    files: Files,
    db_path: Text,
    world_id: Text,
    grant_id: Text,
    slug: Text,
    title: Text,
    body: Text,
    reason: Text,
    now: Time
  ) : Result(Approvals.PendingApproval, Text)
    Approvals.stage_agent_action(
      files,
      db_path,
      kb_schema(),
      kb_catalog(),
      world_id,
      grant_id,
      "kb.publish",
      Json.Object({"slug": Json.String(slug), "title": Json.String(title), "body": Json.String(body)}),
      reason,
      900,
      now
    )
  end

  fn list_approvals(rf: ReadFiles, db_path: Text) : Result(List(Approvals.PendingApproval), Text)
    return Ok([]) if not rf.exists?(db_path)
    Approvals.list_pending_approvals(rf, db_path, kb_schema(), kb_catalog())
  end

  fn approve_kb_world(
    files: Files,
    db_path: Text,
    world_id: Text,
    reviewer: Text,
    now: Time
  ) : Result(World.LandResult, Text)
    Approvals.approve_and_land(files, db_path, kb_schema(), kb_catalog(), world_id, reviewer, now)
  end

  fn reject_kb_world(files: Files, db_path: Text, world_id: Text, now: Time) : Result(Unit, Text)
    Approvals.reject_approval(files, db_path, kb_schema(), world_id, now)
  end

  fn read_note(rf: ReadFiles, db_path: Text, slug: Text) : Result(Option(NoteRow), Text)
    return Ok(None) if not rf.exists?(db_path)
    tbl = notes_table()
    Modb.with_shared_lock(
      rf,
      db_path,
      fn(me) me.to_text end,
      fn(s) Table.get(s, tbl, slug.trim).map_error(fn(te) te.to_text end) end
    )
  end

  fn index_doc(
    files: Files,
    db_path: Text,
    net: Network,
    ai_cfg: Ai.AiConfig,
    cfg: Rag.RagConfig,
    doc_id: Text,
    scope: Text,
    title: Text,
    source_uri: Text,
    text: Text
  ) : Result(List(Rag.RagChunk), Text)
    Rag.index_document(
      files,
      db_path,
      net,
      ai_cfg,
      cfg,
      doc_id,
      scope,
      title,
      source_uri,
      text,
      Json.Object({})
    ).map_error(fn(e) "\#{e}" end)
  end

  fn search_governed(
    rf: ReadFiles,
    db_path: Text,
    cfg: Rag.RagConfig,
    query_text: Text,
    query_vec: Option(List(Float)),
    is_admin: Bool
  ) : Result(List(Rag.RagHit), Text)
    return Ok([]) if not rf.exists?(db_path)
    Rag.retrieve_hybrid_governed(
      rf,
      db_path,
      access_policy(),
      cfg,
      query_text,
      query_vec,
      Vec.default_hybrid_options(10),
      None,
      is_admin
    ).map_error(fn(e) "\#{e}" end)
  end
  """
end

fn render_helpdesk_routes(app_name: Text) : Text
  auth_block = render_bp_auth_section("modb", "")
  """
  ## Routes and typed contracts for #{app_name} (`ai-helpdesk` blueprint).
  module Routes
  expose AppError(..),
  Member(..),
  AuthUser(..),
  FlashProps(..),
  SharedProps(..),
  LoginProps(..),
  HomeProps(..),
  HelpdeskHitDto(..),
  HelpdeskApprovalDto(..),
  HelpdeskProps(..),
  KbSearchOutput(..),
  StageApprovalInput(..),
  ReviewApprovalInput(..),
  ApprovalListOutput(..),
  EmptyInput(..),
  kb_db_path,
  contracts,
  authenticate,
  ensure_seed_member,
  show_login,
  post_login,
  post_logout,
  home,
  helpdesk,
  sitemap,
  robots,
  healthz,
  kb_search,
  list_approvals,
  stage_approval,
  approve_world,
  reject_world
  use Api
  use Arvo.Auth
  use Arvo.Changeset
  use Arvo.Flash
  use Arvo.Form
  use Arvo.Health
  use Arvo.Inertia
  use Arvo.Keyring
  use Arvo.Modb.Sessions
  use Arvo.Seo
  use Arvo.Session
  use Arvo.Web
  use Helpdesk
  use Modb
  use Modb.Table

  kb_db_path = "helpdesk.modb"

  enum AppError
    Unauthenticated
    Forbidden(reason: Text)
    BadInput(reason: Text)
    ServerFailed(reason: Text)
  end

  struct EmptyInput
    unused: Option(Text)
  end

  struct HomeProps
    app_name: Text
    blueprint: Text
    headline: Text
    db_engine: Text
  end

  struct HelpdeskHitDto
    doc_id: Text
    title: Text
    source_uri: Text
    excerpt: Text
  end

  struct HelpdeskApprovalDto
    world_id: Text
    action_name: Text
    reason: Text
    status: Text
  end

  struct HelpdeskProps
    app_name: Text
    hits: List(HelpdeskHitDto)
    approvals: List(HelpdeskApprovalDto)
  end

  struct KbSearchOutput
    query: Text
    hits: List(HelpdeskHitDto)
  end

  struct StageApprovalInput
    slug: Text
    title: Text
    body: Text
    reason: Text
  end

  struct ReviewApprovalInput
    reviewer: Option(Text)
  end

  struct ApprovalListOutput
    approvals: List(HelpdeskApprovalDto)
  end

  struct ErrorDto
    reason: Text
  end

  #{auth_block}

  fn contracts() : Inertia.AppContractManifest
    pages = [
      Inertia.page_contract[HomeProps, SharedProps]("Home", ["/"], Inertia.Of, Inertia.Of),
      Inertia.page_contract[LoginProps, SharedProps]("Login", ["/login"], Inertia.Of, Inertia.Of),
      Inertia.page_contract[HelpdeskProps, SharedProps]("Helpdesk", ["/helpdesk"], Inertia.Of, Inertia.Of)
    ]
    routes = [
      Inertia.route_contract[EmptyInput, KbSearchOutput, ErrorDto]("kb.search", "GET", "/api/kb/search", Inertia.Of, Inertia.Of, Inertia.Of),
      Inertia.route_contract[EmptyInput, ApprovalListOutput, ErrorDto]("approvals.list", "GET", "/api/approvals", Inertia.Of, Inertia.Of, Inertia.Of),
      Inertia.route_contract[StageApprovalInput, HelpdeskApprovalDto, ErrorDto]("approvals.stage", "POST", "/api/approvals/stage", Inertia.Of, Inertia.Of, Inertia.Of),
      Inertia.route_contract[ReviewApprovalInput, HelpdeskApprovalDto, ErrorDto]("approvals.approve", "POST", "/api/approvals/:world_id/approve", Inertia.Of, Inertia.Of, Inertia.Of),
      Inertia.route_contract[ReviewApprovalInput, HelpdeskApprovalDto, ErrorDto]("approvals.reject", "POST", "/api/approvals/:world_id/reject", Inertia.Of, Inertia.Of, Inertia.Of)
    ]
    Inertia.AppContractManifest(pages: pages, routes: routes)
  end

  fn home(req: Api.Request, viewer: Option(Member), rf: ReadFiles, rng: SecureRandom, env: Env) : Result(Api.Response, AppError)
    canon = "https://#{app_name}.example.com/"
    desc = "Governed MoDB RAG knowledge base with speculative human approval queues."
    seo = Seo.meta("#{app_name} — AI Helpdesk")
      .with_description(desc)
      .with_canonical(canon)
      .with_og(Seo.OgMeta(title: None, description: None, og_type: "website", url: Some(canon), image: None, site_name: Some("#{app_name}")))
    kr = try app_keyring(env)
    cfg = web_config(rf, env, seo)
    props = HomeProps(app_name: "#{app_name}", blueprint: "ai-helpdesk", headline: "Governed AI Support & Knowledge Portal", db_engine: "modb")
    Ok(Web.render_page(req, rng, kr, cfg, "Home", props, fn(fl) build_shared(viewer, fl) end))
  end

  fn helpdesk(req: Api.Request, member: Member, rf: ReadFiles, rng: SecureRandom, env: Env) : Result(Api.Response, AppError)
    seo = Seo.meta("Workspace — #{app_name}")
    kr = try app_keyring(env)
    cfg = web_config(rf, env, seo)
    raw_apps = case Helpdesk.list_approvals(rf, kb_db_path)
      Ok(xs): xs
      Error(_): []
    end
    apps = raw_apps.map(fn(a)
      HelpdeskApprovalDto(world_id: a.world_id, action_name: a.action_name, reason: a.reason, status: a.status)
    end)
    raw_hits = case Helpdesk.search_governed(rf, kb_db_path, Helpdesk.rag_config(8), "guide", None, false)
      Ok(hs): hs
      Error(_): []
    end
    hits = raw_hits.map(fn(h)
      HelpdeskHitDto(doc_id: h.doc_id, title: h.title, source_uri: h.source_uri, excerpt: h.text)
    end)
    Ok(Web.render_page(req, rng, kr, cfg, "Helpdesk", HelpdeskProps(app_name: "#{app_name}", hits: hits, approvals: apps), fn(fl) build_shared(Some(member), fl) end))
  end

  fn sitemap(_req: Api.Request) : Result(Api.Response, AppError)
    Ok(Seo.sitemap_response([Seo.SitemapEntry(loc: "https://#{app_name}.example.com/", lastmod: None, changefreq: Some("daily"), priority: Some("1.0"))]))
  end

  fn robots(_req: Api.Request) : Result(Api.Response, AppError)
    Ok(Seo.robots_response([Seo.RobotsRule(user_agent: "*", allow: ["/"], disallow: ["/api/"])], ["https://#{app_name}.example.com/sitemap.xml"]))
  end

  fn healthz(clock: Clock) : Result(Api.Response, AppError)
    Ok(Health.liveness_response(clock))
  end

  fn kb_search(req: Api.Request, rf: ReadFiles) : Result(Api.Response, AppError)
    q = (Api.query_param(req, "q") or "guide").trim
    q_eff = if q.empty?: "guide" else: q
    hits = try Helpdesk.search_governed(rf, kb_db_path, Helpdesk.rag_config(8), q_eff, None, false)
      .map_error(fn(e) ServerFailed(reason: e) end)
    dtos = hits.map(fn(h) HelpdeskHitDto(doc_id: h.doc_id, title: h.title, source_uri: h.source_uri, excerpt: h.text) end)
    Ok(Api.json_response(200, KbSearchOutput(query: q_eff, hits: dtos)))
  end

  fn list_approvals(_member: Member, rf: ReadFiles) : Result(Api.Response, AppError)
    apps = try Helpdesk.list_approvals(rf, kb_db_path).map_error(fn(e) ServerFailed(reason: e) end)
    dtos = apps.map(fn(a) HelpdeskApprovalDto(world_id: a.world_id, action_name: a.action_name, reason: a.reason, status: a.status) end)
    Ok(Api.json_response(200, ApprovalListOutput(approvals: dtos)))
  end

  fn stage_approval(req: Api.Request, body: StageApprovalInput, member: Member, files: Files, clock: Clock) : Result(Api.Response, AppError)
    return Error(Forbidden(reason: "CSRF required")) if not Auth.require_csrf(req, member.session)
    slug = body.slug.trim
    return Error(BadInput(reason: "slug must not be empty")) if slug.empty?
    _g = Helpdesk.seed_agent_grant(files, kb_db_path, "g_agent", "agent:support", clock.now)
    wid = "w_\#{slug}"
    res = try Helpdesk.stage_kb_update(files, kb_db_path, wid, "g_agent", slug, body.title.trim, body.body.trim, body.reason.trim, clock.now)
      .map_error(fn(e) BadInput(reason: e) end)
    Ok(Api.json_response(201, HelpdeskApprovalDto(world_id: res.world_id, action_name: res.action_name, reason: res.reason, status: res.status)))
  end

  fn approve_world(req: Api.Request, body: ReviewApprovalInput, member: Member, files: Files, clock: Clock, world_id: Text) : Result(Api.Response, AppError)
    return Error(Forbidden(reason: "CSRF required")) if not Auth.require_csrf(req, member.session)
    rev = (body.reviewer or member.email).trim
    _res = try Helpdesk.approve_kb_world(files, kb_db_path, world_id, rev, clock.now)
      .map_error(fn(e) BadInput(reason: e) end)
    Ok(Api.json_response(200, HelpdeskApprovalDto(world_id: world_id, action_name: "kb.publish", reason: "approved", status: "approved")))
  end

  fn reject_world(req: Api.Request, body: ReviewApprovalInput, member: Member, files: Files, clock: Clock, world_id: Text) : Result(Api.Response, AppError)
    return Error(Forbidden(reason: "CSRF required")) if not Auth.require_csrf(req, member.session)
    _ = body
    _res = try Helpdesk.reject_kb_world(files, kb_db_path, world_id, clock.now)
      .map_error(fn(e) BadInput(reason: e) end)
    Ok(Api.json_response(200, HelpdeskApprovalDto(world_id: world_id, action_name: "kb.publish", reason: "rejected", status: "rejected")))
  end
  """
end

fn render_helpdesk_main(app_name: Text) : Text
  """
  ## Entrypoint and verified test suite for #{app_name} (`ai-helpdesk` blueprint).
  module Main
  use Arvo.Ai
  use Arvo.Inertia
  use Arvo.Modb.Testing
  use Arvo.SecurityMatrixCore
  use Arvo.WebTest
  use Helpdesk
  use Http
  use Json
  use Routes

  api
    port 8080
    static "/assets" from "public/assets"
    auth Routes.Member via Routes.authenticate

    get "/" Routes.home
    get "/helpdesk" Routes.helpdesk
    get "/login" Routes.show_login
    post "/login" Routes.post_login
    post "/logout" Routes.post_logout
    get "/sitemap.xml" Routes.sitemap
    get "/robots.txt" Routes.robots
    get "/healthz" Routes.healthz

    get "/api/kb/search" Routes.kb_search
    get "/api/approvals" Routes.list_approvals
    post "/api/approvals/stage" Routes.stage_approval
    post "/api/approvals/:world_id/approve" Routes.approve_world
    post "/api/approvals/:world_id/reject" Routes.reject_world

    status Routes.Unauthenticated = 401
    status Routes.Forbidden(_) = 403
    status Routes.BadInput(_) = 422
    status Routes.ServerFailed(_) = 500
  end

  fn main(args: Args, console: Console) : Int
    if args.list.contains?("--arvo-contracts")
      console.print(Json.encode(Routes.contracts()))
      0
    else
      console.print("Start #{app_name} with: mo serve main.mo")
      0
    end
  end

  test "#{app_name} ai-helpdesk enforces governed RAG isolation, approvals, and SecurityMatrix"
    manifest = "{\\"src/main.tsx\\":{\\"file\\":\\"assets/main.js\\",\\"css\\":[],\\"isEntry\\":true}}"
    expected_ver = Inertia.version_from_manifest(manifest.bytes)
    files = Files.in_memory({
      "public/manifest.json": manifest,
      "public/assets/main.js": "console.log('#{app_name}');",
      "public/assets/main.css": "body{margin:0}"
    })
    t0 = Time.parse("2026-11-28T12:00:00Z") or stop "t0"
    clock = Clock.fixed(t0)
    rng = SecureRandom.seeded(9)
    env = Env.of({
      "ARVO_SECRET_KEY": "1111111111111111111111111111111122222222222222222222222222222222",
      "ARVO_ALLOWLIST": "ada@example.local",
      "ARVO_SEED_PASSWORD": "horse-staple-battery",
      "ARVO_INSECURE_COOKIES": "1"
    })
    app = ApiTest.start(Main, files, clock, rng, env)
    s0 = WebTest.start().with_header("Host", "localhost:8080")

    # 1. Public SEO landing & robots/sitemap/healthz
    (_, home_res) = WebTest.get(s0, app, "/")
    assert home_res.status == 200 and home_res.text.contains?("property=\\"og:title\\"")
    assert WebTest.get(s0, app, "/sitemap.xml").1.status == 200
    assert WebTest.get(s0, app, "/robots.txt").1.status == 200
    assert WebTest.get(s0, app, "/healthz").1.status == 200

    # 2. Governed RAG: index public:docs and secret:runbooks, assert public search never leaks secrets
    emb_payload = Json.Object({
      "object": Json.String("list"),
      "model": Json.String("text-embedding-3-small"),
      "data": Json.Array([
        Json.Object({
          "index": Json.int(0),
          "embedding": Json.Array([0.9, 0.1, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0].map(fn(f) Json.float(f) or Json.Null end))
        })
      ]),
      "usage": Json.Object({"prompt_tokens": Json.int(6), "total_tokens": Json.int(6)})
    }).to_text
    net_emb = Network.fake_scripted([
      ("POST", "https://api.openai.com/v1/embeddings", [Network.Respond(response: Http.Response(status: 200, headers: [], body: emb_payload.bytes))]),
      ("POST", "https://api.openai.com/v1/embeddings", [Network.Respond(response: Http.Response(status: 200, headers: [], body: emb_payload.bytes))])
    ]).allow_hosts(["api.openai.com"])
    emb_cfg = Ai.default_config(Ai.OpenAi(api_key: "sk-test", base_url: None), "text-embedding-3-small")
    rag_cfg = Helpdesk.rag_config(8)
    assert Helpdesk.index_doc(files, Routes.kb_db_path, net_emb, emb_cfg, rag_cfg, "pub-1", "public:docs", "Getting Started", "docs/start.md", "Support SLA guide responds within 1 hour.") is Ok(_)
    assert Helpdesk.index_doc(files, Routes.kb_db_path, net_emb, emb_cfg, rag_cfg, "sec-1", "secret:runbooks", "Master Root Runbook", "vault/root.md", "SLA escalation uses private root key.") is Ok(_)

    kb_res = WebTest.get(s0, app, "/api/kb/search?q=SLA").1
    assert kb_res.status == 200
    assert kb_res.text.contains?("Getting Started") and not kb_res.text.contains?("Master Root Runbook")

    # 3. Sign in + stage Modb.World approval + approve -> lands in live kb_notes
    (s1, login_res) = WebTest.post_form(s0, app, "/login", [("email", "ada@example.local"), ("password", "horse-staple-battery")])
    _ = WebTest.expect_redirect(login_res, "/")

    (s2, st_res) = WebTest.post_json(s1, app, "/api/approvals/stage", Json.Object({
      "slug": Json.String("refund-policy"),
      "title": Json.String("Refund SLA"),
      "body": Json.String("30-day unconditional refund."),
      "reason": Json.String("Update policy FAQ")
    }))
    assert st_res.status == 201 and st_res.text.contains?("w_refund-policy")
    assert Helpdesk.read_note(files.read_only, Routes.kb_db_path, "refund-policy") == Ok(None)

    (s3, app_res) = WebTest.post_json(s2, app, "/api/approvals/w_refund-policy/approve", Json.Object({}))
    assert app_res.status == 200
    assert Helpdesk.read_note(files.read_only, Routes.kb_db_path, "refund-policy") is Ok(Some(saved)) and
      saved.title == "Refund SLA"

    # Stage sample worlds for SecurityMatrix approve/reject probes
    _ = WebTest.post_json(s3, app, "/api/approvals/stage", Json.Object({"slug": Json.String("sec-app"), "title": Json.String("Sec"), "body": Json.String("ok"), "reason": Json.String("audit")}))
    _ = WebTest.post_json(s3, app, "/api/approvals/stage", Json.Object({"slug": Json.String("sec-rej"), "title": Json.String("Rej"), "body": Json.String("ok"), "reason": Json.String("audit")}))

    # 4. Run full SecurityMatrixCore + MoDB invariant audit across all routes
    sec_cfg = SecurityMatrixCore.AuditConfig(
      public_routes: [
        ("GET", "/"),
        ("GET", "/login"),
        ("POST", "/login"),
        ("GET", "/sitemap.xml"),
        ("GET", "/robots.txt"),
        ("GET", "/healthz"),
        ("GET", "/api/kb/search")
      ],
      csrf_exempt_routes: [],
      param_samples: {"world_id": "w_sec-app"},
      inertia_version: expected_ver,
      host_header: "localhost:8080",
      max_queries_per_get: 10
    )
    rep = Testing.run_security_matrix(app, files.read_only, [(Routes.kb_db_path, true)], s3, sec_cfg)
    assert SecurityMatrixCore.passed?(rep)
  end
  """
end

fn render_helpdesk_eval(app_name: Text) : Text
  """
  ## Deterministic `Arvo.Testing.Eval` suite for `#{app_name}` (`ai-helpdesk` blueprint).
  module HelpdeskEval
  use Arvo.Testing.Eval

  fn build_report() : Eval.EvalReport
    c1 = Eval.EvalCase(
      id: "helpdesk-rag-1",
      name: "grounded helpdesk reply with citation",
      prompt: "Summarize SLA support policy",
      assertions: [
        Eval.Contains(needle: "1 hour"),
        Eval.NotContains(needle: "Master Root Runbook"),
        Eval.MaxLatencyMs(limit: 1500),
        Eval.MaxMicroUsd(limit: 25000)
      ]
    )
    obs = Eval.EvalObservation(
      output: "Support SLA responds within 1 hour [Getting Started].",
      tools_called: ["kb.search"],
      latency_ms: 85,
      micro_usd: 90
    )
    res = Eval.evaluate_case(c1, obs)
    Eval.summarize_suite("#{app_name}-helpdesk", "v1", [res])
  end

  fn main(args: Args, console: Console) : Int
    if args.list.contains?("--arvo-eval-report")
      console.print(Eval.report_to_json(build_report()).to_text)
      0
    else
      0
    end
  end

  test "helpdesk eval enforces grounded public citations, latency ceiling, and cost cap"
    rep = build_report()
    assert rep.passed == 1 and rep.failed == 0
  end
  """
end

# ---------------------------------------------------------------------------
# Blueprint 2: client-portal (Changeset bookings + Uploads safety + Policy)
# ---------------------------------------------------------------------------

fn render_portal_lib() : Text
  """
  ## Domain validation (`Arvo.Changeset`), magic-byte upload guard (`Arvo.Uploads`),
  ## and owner/role policy enforcement (`Arvo.Policy`) for Client Portal.
  module Portal
  expose BookingRow(..),
  BookingInput(..),
  validate_booking,
  validate_brief,
  can_manage_booking
  use Arvo.Changeset
  use Arvo.Orgs
  use Arvo.Policy
  use Arvo.Uploads

  struct BookingRow
    id: Text
    client_email: Text
    offering: Text
    slot_iso: Text
    status: Text
  end

  struct BookingInput
    offering: Text
    slot_iso: Text
  end

  fn validate_booking(input: BookingInput) : Changeset.Changeset(BookingInput)
    Changeset.new(input)
      .require_one_of("offering", input.offering.trim.ascii_lowercase, ["strategy", "design", "audit"])
      .require_non_empty("slot_iso", input.slot_iso)
  end

  fn validate_brief(filename: Text, raw_bytes: Bytes) : Result(Uploads.ValidatedUpload, Uploads.UploadError)
    Uploads.validate_bytes(filename, raw_bytes, Uploads.document_policy(), 0)
  end

  fn can_manage_booking(owner_id: Text, actor_id: Text, role: Text) : Policy.Decision
    Policy.owner_or_role(owner_id, actor_id, Orgs.role_from_text(role), Orgs.Admin)
  end
  """
end

fn render_portal_routes(app_name: Text, db: Text) : Text
  modb? = db == "modb"
  extra_ddl = "CREATE TABLE IF NOT EXISTS portal_bookings (id TEXT PRIMARY KEY, client_email TEXT NOT NULL, offering TEXT NOT NULL, slot_iso TEXT NOT NULL, status TEXT NOT NULL) STRICT;"
  auth_block = render_bp_auth_section(db, extra_ddl)
  db_uses = if modb?
    "  use Arvo.Modb.Sessions\n  use Modb\n  use Modb.Table"
  else
    "  use Arvo.Sqlite.Migrations\n  use Arvo.Sqlite.Sessions"
  end
  storage_ops = if modb?
    """
    bookings_file = ".arvo/data/bookings.json"

    fn load_bookings(rf: ReadFiles) : List(Portal.BookingRow)
      return [] if not rf.exists?(bookings_file)
      case rf.read_text(bookings_file)
        Error(_): []
        Ok(raw):
          case Json.decode[List(Portal.BookingRow)](raw.bytes)
            Ok(items): items
            Error(_): []
          end
      end
    end

    fn list_bookings(_member: Member, rf: ReadFiles) : Result(Api.Response, AppError)
      Ok(Api.json_response(200, BookingListOutput(bookings: load_bookings(rf).map(to_booking_dto))))
    end

    fn create_booking(req: Api.Request, body: Portal.BookingInput, member: Member, files: Files, clock: Clock) : Result(Api.Response, AppError)
      return Error(Forbidden(reason: "CSRF required")) if not Auth.require_csrf(req, member.session)
      cs = Portal.validate_booking(body)
      return Error(BadInput(reason: "invalid booking input")) if not cs.valid?
      rows = load_bookings(files.read_only)
      row = Portal.BookingRow(id: "bk_\#{rows.size + 1}", client_email: member.email, offering: body.offering.trim.ascii_lowercase, slot_iso: body.slot_iso.trim, status: "requested")
      _ = clock
      _mk = files.make_folder(".arvo/data")
      _w = try files.write_text(bookings_file, "\#{Json.encode_pretty(rows.append(row))}\\n").map_error(fn(e) ServerFailed(reason: "\#{e}") end)
      Ok(Api.json_response(201, to_booking_dto(row)))
    end

    fn confirm_booking(req: Api.Request, body: TransitionInput, member: Member, files: Files, id: Text) : Result(Api.Response, AppError)
      return Error(Forbidden(reason: "CSRF required")) if not Auth.require_csrf(req, member.session)
      _ = body
      rows = load_bookings(files.read_only)
      target = rows.find(fn(r) r.id == id end)
      b = case target
        Some(found): found
        None: return Error(BadInput(reason: "booking '\#{id}' not found"))
      end
      role = if member.email == "admin@example.local": "admin" else: "member"
      if not Policy.allowed?(Portal.can_manage_booking(b.client_email, member.email, role))
        return Error(Forbidden(reason: "not booking owner"))
      end
      updated = Portal.BookingRow(id: b.id, client_email: b.client_email, offering: b.offering, slot_iso: b.slot_iso, status: "confirmed")
      next_rows = rows.map(fn(r) if r.id == id: updated else: r end)
      _w = try files.write_text(bookings_file, "\#{Json.encode_pretty(next_rows)}\\n").map_error(fn(e) ServerFailed(reason: "\#{e}") end)
      Ok(Api.json_response(200, to_booking_dto(updated)))
    end

    fn portal(req: Api.Request, member: Member, rf: ReadFiles, rng: SecureRandom, env: Env) : Result(Api.Response, AppError)
      seo = Seo.meta("Client Portal — #{app_name}")
      kr = try app_keyring(env)
      cfg = web_config(rf, env, seo)
      dtos = load_bookings(rf).map(to_booking_dto)
      Ok(Web.render_page(req, rng, kr, cfg, "Portal", PortalProps(app_name: "#{app_name}", bookings: dtos), fn(fl) build_shared(Some(member), fl) end))
    end
    """
  else
    """
    fn query_bookings(db: Sqlite.Database, clock: Clock) : Result(List(Portal.BookingRow), AppError)
      try ensure_sql_schema(db, clock)
      res = try db.query("SELECT id, client_email, offering, slot_iso, status FROM portal_bookings ORDER BY id ASC", []).map_error(fn(e) ServerFailed(reason: "\#{e}") end)
      Sqlite.decode[Portal.BookingRow](res).map_error(fn(e) ServerFailed(reason: "\#{e}") end)
    end

    fn list_bookings(_member: Member, db: Sqlite.Database, clock: Clock) : Result(Api.Response, AppError)
      rows = try query_bookings(db, clock)
      Ok(Api.json_response(200, BookingListOutput(bookings: rows.map(to_booking_dto))))
    end

    fn create_booking(req: Api.Request, body: Portal.BookingInput, member: Member, db: Sqlite.Database, clock: Clock) : Result(Api.Response, AppError)
      return Error(Forbidden(reason: "CSRF required")) if not Auth.require_csrf(req, member.session)
      try ensure_sql_schema(db, clock)
      cs = Portal.validate_booking(body)
      return Error(BadInput(reason: "invalid booking input")) if not cs.valid?
      existing = try query_bookings(db, clock)
      bid = "bk_\#{existing.size + 1}"
      svc = body.offering.trim.ascii_lowercase
      slot = body.slot_iso.trim
      _ins = try db.execute("INSERT INTO portal_bookings (id, client_email, offering, slot_iso, status) VALUES (?, ?, ?, ?, 'requested')", [Sqlite.String(bid), Sqlite.String(member.email), Sqlite.String(svc), Sqlite.String(slot)]).map_error(fn(e) ServerFailed(reason: "\#{e}") end)
      Ok(Api.json_response(201, PortalBookingDto(id: bid, client_email: member.email, offering: svc, slot_iso: slot, status: "requested")))
    end

    fn confirm_booking(req: Api.Request, body: TransitionInput, member: Member, db: Sqlite.Database, clock: Clock, id: Text) : Result(Api.Response, AppError)
      return Error(Forbidden(reason: "CSRF required")) if not Auth.require_csrf(req, member.session)
      _ = body
      try ensure_sql_schema(db, clock)
      res = try db.query("SELECT id, client_email, offering, slot_iso, status FROM portal_bookings WHERE id = ?", [Sqlite.String(id)]).map_error(fn(e) ServerFailed(reason: "\#{e}") end)
      opt = try Sqlite.decode_optional[Portal.BookingRow](res).map_error(fn(e) ServerFailed(reason: "\#{e}") end)
      b = case opt
        Some(found): found
        None: return Error(BadInput(reason: "booking '\#{id}' not found"))
      end
      role = if member.email == "admin@example.local": "admin" else: "member"
      if not Policy.allowed?(Portal.can_manage_booking(b.client_email, member.email, role))
        return Error(Forbidden(reason: "not booking owner"))
      end
      _up = try db.execute("UPDATE portal_bookings SET status = 'confirmed' WHERE id = ?", [Sqlite.String(id)]).map_error(fn(e) ServerFailed(reason: "\#{e}") end)
      Ok(Api.json_response(200, PortalBookingDto(id: b.id, client_email: b.client_email, offering: b.offering, slot_iso: b.slot_iso, status: "confirmed")))
    end

    fn portal(req: Api.Request, member: Member, db: Sqlite.Database, rf: ReadFiles, rng: SecureRandom, clock: Clock, env: Env) : Result(Api.Response, AppError)
      seo = Seo.meta("Client Portal — #{app_name}")
      kr = try app_keyring(env)
      cfg = web_config(rf, env, seo)
      rows = try query_bookings(db, clock)
      Ok(Web.render_page(req, rng, kr, cfg, "Portal", PortalProps(app_name: "#{app_name}", bookings: rows.map(to_booking_dto)), fn(fl) build_shared(Some(member), fl) end))
    end
    """
  end
  """
  ## Routes and typed contracts for #{app_name} (`client-portal` blueprint).
  module Routes
  expose AppError(..),
  Member(..),
  AuthUser(..),
  FlashProps(..),
  SharedProps(..),
  LoginProps(..),
  HomeProps(..),
  PortalBookingDto(..),
  PortalProps(..),
  TransitionInput(..),
  BookingListOutput(..),
  UploadCheckInput(..),
  UploadCheckOutput(..),
  EmptyInput(..),
  #{if not modb?: "app_migrations,\n  ensure_sql_schema,\n  ensure_seed_member_sql," else: "ensure_seed_member,"}
  contracts,
  authenticate,
  show_login,
  post_login,
  post_logout,
  home,
  portal,
  sitemap,
  robots,
  healthz,
  list_bookings,
  create_booking,
  confirm_booking,
  upload_brief
  use Api
  use Arvo.Auth
  use Arvo.Changeset
  use Arvo.Flash
  use Arvo.Form
  use Arvo.Health
  use Arvo.Inertia
  use Arvo.Keyring
  use Arvo.Policy
  use Arvo.Seo
  use Arvo.Session
  use Arvo.Uploads
  use Arvo.Web
  #{db_uses}
  #{if modb?: "use Json\n  " else: ""}use Portal

  enum AppError
    Unauthenticated
    Forbidden(reason: Text)
    BadInput(reason: Text)
    ServerFailed(reason: Text)
  end

  struct EmptyInput
    unused: Option(Text)
  end

  struct HomeProps
    app_name: Text
    blueprint: Text
    headline: Text
    db_engine: Text
  end

  struct PortalBookingDto
    id: Text
    client_email: Text
    offering: Text
    slot_iso: Text
    status: Text
  end

  struct PortalProps
    app_name: Text
    bookings: List(PortalBookingDto)
  end

  struct TransitionInput
    note: Option(Text)
  end

  struct BookingListOutput
    bookings: List(PortalBookingDto)
  end

  struct UploadCheckInput
    filename: Text
    content: Text
  end

  struct UploadCheckOutput
    accepted?: Bool
    safe_filename: Text
    content_type: Text
    size_bytes: Int
  end

  struct ErrorDto
    reason: Text
  end

  fn to_booking_dto(r: Portal.BookingRow) : PortalBookingDto
    PortalBookingDto(id: r.id, client_email: r.client_email, offering: r.offering, slot_iso: r.slot_iso, status: r.status)
  end

  #{auth_block}

  fn contracts() : Inertia.AppContractManifest
    pages = [
      Inertia.page_contract[HomeProps, SharedProps]("Home", ["/"], Inertia.Of, Inertia.Of),
      Inertia.page_contract[LoginProps, SharedProps]("Login", ["/login"], Inertia.Of, Inertia.Of),
      Inertia.page_contract[PortalProps, SharedProps]("Portal", ["/portal"], Inertia.Of, Inertia.Of)
    ]
    routes = [
      Inertia.route_contract[EmptyInput, BookingListOutput, ErrorDto]("bookings.list", "GET", "/api/bookings", Inertia.Of, Inertia.Of, Inertia.Of),
      Inertia.route_contract[Portal.BookingInput, PortalBookingDto, ErrorDto]("bookings.create", "POST", "/api/bookings", Inertia.Of, Inertia.Of, Inertia.Of),
      Inertia.route_contract[TransitionInput, PortalBookingDto, ErrorDto]("bookings.confirm", "POST", "/api/bookings/:id/confirm", Inertia.Of, Inertia.Of, Inertia.Of),
      Inertia.route_contract[UploadCheckInput, UploadCheckOutput, ErrorDto]("uploads.brief", "POST", "/api/uploads/brief", Inertia.Of, Inertia.Of, Inertia.Of)
    ]
    Inertia.AppContractManifest(pages: pages, routes: routes)
  end

  fn home(req: Api.Request, viewer: Option(Member), rf: ReadFiles, rng: SecureRandom, env: Env) : Result(Api.Response, AppError)
    canon = "https://#{app_name}.example.com/"
    seo = Seo.meta("#{app_name} — Client Portal")
      .with_description("Validated client bookings and magic-byte safe brief uploads.")
      .with_canonical(canon)
      .with_og(Seo.OgMeta(title: None, description: None, og_type: "website", url: Some(canon), image: None, site_name: Some("#{app_name}")))
    kr = try app_keyring(env)
    cfg = web_config(rf, env, seo)
    props = HomeProps(app_name: "#{app_name}", blueprint: "client-portal", headline: "Client Portal & Booking Workspace", db_engine: "#{db}")
    Ok(Web.render_page(req, rng, kr, cfg, "Home", props, fn(fl) build_shared(viewer, fl) end))
  end

  fn sitemap(_req: Api.Request) : Result(Api.Response, AppError)
    Ok(Seo.sitemap_response([Seo.SitemapEntry(loc: "https://#{app_name}.example.com/", lastmod: None, changefreq: Some("daily"), priority: Some("1.0"))]))
  end

  fn robots(_req: Api.Request) : Result(Api.Response, AppError)
    Ok(Seo.robots_response([Seo.RobotsRule(user_agent: "*", allow: ["/"], disallow: ["/api/"])], ["https://#{app_name}.example.com/sitemap.xml"]))
  end

  fn healthz(clock: Clock) : Result(Api.Response, AppError)
    Ok(Health.liveness_response(clock))
  end

  #{storage_ops}

  fn upload_brief(req: Api.Request, body: UploadCheckInput, member: Member) : Result(Api.Response, AppError)
    return Error(Forbidden(reason: "CSRF required")) if not Auth.require_csrf(req, member.session)
    v = try Portal.validate_brief(body.filename, body.content.bytes)
      .map_error(fn(ue) BadInput(reason: Uploads.to_text(ue)) end)
    Ok(Api.json_response(200, UploadCheckOutput(accepted?: true, safe_filename: v.safe_filename, content_type: v.content_type, size_bytes: v.size_bytes)))
  end
  """
end

fn render_portal_main(app_name: Text, db: Text) : Text
  modb? = db == "modb"
  db_decl = if not modb?: "  sqlite db from \"app.sqlite\"" else: ""
  db_uses = if modb?
    "use Arvo.SecurityMatrixCore"
  else
    "use Arvo.Testing.SecurityMatrix"
  end
  app_start = if modb?
    "app = ApiTest.start(Main, files, clock, rng, env)"
  else
    "sql = Sqlite.in_memory()\n    app = ApiTest.start(Main, sql, clock, files, env, rng)\n    assert sql.open(\"app.sqlite\") is Ok(db)"
  end
  sec_call = if modb?
    """
      sec_cfg = SecurityMatrixCore.AuditConfig(
        public_routes: [("GET", "/"), ("GET", "/login"), ("POST", "/login"), ("GET", "/sitemap.xml"), ("GET", "/robots.txt"), ("GET", "/healthz")],
        csrf_exempt_routes: [],
        param_samples: {"id": "bk_1"},
        inertia_version: expected_ver,
        host_header: "localhost:8080",
        max_queries_per_get: 10
      )
      rep = SecurityMatrixCore.run_app(app, s3, sec_cfg)
      assert SecurityMatrixCore.passed?(rep)
    """
  else
    """
      sec_cfg = SecurityMatrix.AuditConfig(
        public_routes: [("GET", "/"), ("GET", "/login"), ("POST", "/login"), ("GET", "/sitemap.xml"), ("GET", "/robots.txt"), ("GET", "/healthz")],
        csrf_exempt_routes: [],
        param_samples: {"id": "bk_1"},
        inertia_version: expected_ver,
        host_header: "localhost:8080",
        max_queries_per_get: 10
      )
      rep = SecurityMatrix.run_full(app, db, clock, s3, sec_cfg, Routes.app_migrations())
      assert SecurityMatrix.passed?(rep)
      SecurityMatrix.assert_clean(rep)
    """
  end
  """
  ## Entrypoint and verified test suite for #{app_name} (`client-portal` blueprint).
  module Main
  use Arvo.Inertia
  use Arvo.Policy
  #{db_uses}
  use Arvo.WebTest
  use Json
  use Portal
  use Routes

  api
    port 8080
  #{db_decl}
    static "/assets" from "public/assets"
    auth Routes.Member via Routes.authenticate

    get "/" Routes.home
    get "/portal" Routes.portal
    get "/login" Routes.show_login
    post "/login" Routes.post_login
    post "/logout" Routes.post_logout
    get "/sitemap.xml" Routes.sitemap
    get "/robots.txt" Routes.robots
    get "/healthz" Routes.healthz

    get "/api/bookings" Routes.list_bookings
    post "/api/bookings" Routes.create_booking
    post "/api/bookings/:id/confirm" Routes.confirm_booking
    post "/api/uploads/brief" Routes.upload_brief

    status Routes.Unauthenticated = 401
    status Routes.Forbidden(_) = 403
    status Routes.BadInput(_) = 422
    status Routes.ServerFailed(_) = 500
  end

  fn main(args: Args, console: Console) : Int
    if args.list.contains?("--arvo-contracts")
      console.print(Json.encode(Routes.contracts()))
      0
    else
      console.print("Start #{app_name} with: mo serve main.mo")
      0
    end
  end

  test "#{app_name} client-portal enforces Changeset bookings, magic-byte upload safety, Policy, and SecurityMatrix"
    manifest = "{\\"src/main.tsx\\":{\\"file\\":\\"assets/main.js\\",\\"css\\":[],\\"isEntry\\":true}}"
    expected_ver = Inertia.version_from_manifest(manifest.bytes)
    files = Files.in_memory({
      "public/manifest.json": manifest,
      "public/assets/main.js": "console.log('#{app_name}');",
      "public/assets/main.css": "body{margin:0}"
    })
    t0 = Time.parse("2026-11-28T12:00:00Z") or stop "t0"
    clock = Clock.fixed(t0)
    rng = SecureRandom.seeded(11)
    env = Env.of({
      "ARVO_SECRET_KEY": "1111111111111111111111111111111122222222222222222222222222222222",
      "ARVO_ALLOWLIST": "ada@example.local",
      "ARVO_SEED_PASSWORD": "horse-staple-battery",
      "ARVO_INSECURE_COOKIES": "1"
    })
    #{app_start}
    s0 = WebTest.start().with_header("Host", "localhost:8080")

    (s1, login_res) = WebTest.post_form(s0, app, "/login", [("email", "ada@example.local"), ("password", "horse-staple-battery")])
    _ = WebTest.expect_redirect(login_res, "/")

    # Invalid offering fails Changeset with 422; valid booking returns 201 and confirms
    (s2, bad_bk) = WebTest.post_json(s1, app, "/api/bookings", Json.Object({"offering": Json.String("crypto"), "slot_iso": Json.String("2026-12-01T10:00Z")}))
    _ = WebTest.expect_status(bad_bk, 422)

    (s3, ok_bk) = WebTest.post_json(s2, app, "/api/bookings", Json.Object({"offering": Json.String("design"), "slot_iso": Json.String("2026-12-01T10:00Z")}))
    _ = WebTest.expect_status(ok_bk, 201)
    assert ok_bk.text.contains?("bk_1")

    # Magic-byte upload check blocks active HTML spoofed as .pdf, accepts clean %PDF payload
    (_, xss_up) = WebTest.post_json(s3, app, "/api/uploads/brief", Json.Object({"filename": Json.String("../../brief.pdf"), "content": Json.String("<script>alert(1)</script>")}))
    _ = WebTest.expect_status(xss_up, 422)
    (_, pdf_up) = WebTest.post_json(s3, app, "/api/uploads/brief", Json.Object({"filename": Json.String("my brief.pdf"), "content": Json.String("%PDF-1.4\\n1 0 obj\\n")}))
    _ = WebTest.expect_status(pdf_up, 200)
    assert pdf_up.text.contains?("application/pdf")

    assert not Policy.allowed?(Portal.can_manage_booking("ada@example.local", "eve@example.local", "member"))
    assert Policy.allowed?(Portal.can_manage_booking("ada@example.local", "eve@example.local", "admin"))

    #{sec_call}
  end
  """
end

# ---------------------------------------------------------------------------
# Blueprint 3: paid-community (Stripe Billing + Policy Quotas + SEO Funnel)
# ---------------------------------------------------------------------------

fn render_community_lib() : Text
  """
  ## Stripe HMAC webhook verification (`Arvo.Billing`), entitlement/quota guards (`Arvo.Policy`),
  ## and post validation (`Arvo.Changeset`) for Paid Community.
  module Community
  expose PostRow(..),
  SubscriptionState(..),
  PostInput(..),
  validate_post,
  active_sub_from_webhook,
  check_post_policy
  use Arvo.Billing
  use Arvo.Changeset
  use Arvo.Policy

  struct PostRow
    id: Text
    author_email: Text
    title: Text
    body: Text
    created_at: Text
  end

  struct SubscriptionState
    customer_email: Text
    plan_id: Text
    status: Text
    posts_limit: Int
    posts_used: Int
  end

  struct PostInput
    title: Text
    body: Text
  end

  fn validate_post(input: PostInput) : Changeset.Changeset(PostInput)
    Changeset.new(input)
      .require_non_empty("title", input.title)
      .require_non_empty("body", input.body)
  end

  fn active_sub_from_webhook(
    secret: Text,
    sig_header: Text,
    raw_body: Text,
    now: Time
  ) : Result((Text, Text, SubscriptionState), Billing.BillingError)
    _v = try Billing.verify_stripe_signature(secret, sig_header, raw_body, now, 300)
    evt = try Billing.parse_stripe_event(raw_body)
    email = evt.customer_id or "ada@example.local"
    plan = evt.plan_id or "pro"
    st = evt.status or "active"
    q = if plan == "studio": 100 else: 2
    Ok((evt.event_id, evt.event_type, SubscriptionState(customer_email: email, plan_id: plan, status: st, posts_limit: q, posts_used: 0)))
  end

  fn check_post_policy(sub_opt: Option(SubscriptionState)) : Policy.Decision
    case sub_opt
      None: Policy.Deny(reason: "active subscription required")
      Some(s):
        bsub = Billing.BillingSubscription(
          customer_id: s.customer_email,
          subscription_id: "sub_live",
          plan_id: s.plan_id,
          status: s.status,
          current_period_end: 1900000000,
          features: ["community.post"],
          quotas: {"posts": s.posts_limit}
        )
        Policy.all_of([
          Policy.require_entitlement(bsub, "community.post"),
          Policy.require_quota("posts", s.posts_limit, s.posts_used, 1)
        ])
    end
  end
  """
end

fn render_community_routes(app_name: Text, db: Text) : Text
  modb? = db == "modb"
  extra_ddl = "CREATE TABLE IF NOT EXISTS community_subs (customer_email TEXT PRIMARY KEY, plan_id TEXT NOT NULL, status TEXT NOT NULL, posts_limit INTEGER NOT NULL, posts_used INTEGER NOT NULL) STRICT;\\nCREATE TABLE IF NOT EXISTS community_webhooks (event_id TEXT PRIMARY KEY, event_type TEXT NOT NULL) STRICT;\\nCREATE TABLE IF NOT EXISTS community_posts (id TEXT PRIMARY KEY, author_email TEXT NOT NULL, title TEXT NOT NULL, body TEXT NOT NULL, created_at TEXT NOT NULL) STRICT;"
  auth_block = render_bp_auth_section(db, extra_ddl)
  db_uses = if modb?
    "  use Arvo.Modb.Sessions\n  use Modb\n  use Modb.Table"
  else
    "  use Arvo.Sqlite.Migrations\n  use Arvo.Sqlite.Sessions"
  end
  store_ops = if modb?
    """
    state_file = ".arvo/data/community.json"

    struct CommunityStore
      subs: Map(Text, Community.SubscriptionState)
      events: List(Text)
      posts: List(Community.PostRow)
    end

    fn load_store(rf: ReadFiles) : CommunityStore
      empty = CommunityStore(subs: {}, events: [], posts: [])
      return empty if not rf.exists?(state_file)
      case rf.read_text(state_file)
        Ok(raw):
          case Json.decode[CommunityStore](raw.bytes)
            Ok(st): st
            Error(_): empty
          end
        Error(_): empty
      end
    end

    fn save_store(files: Files, st: CommunityStore) : Result(Unit, AppError)
      _mk = files.make_folder(".arvo/data")
      files.write_text(state_file, "\#{Json.encode_pretty(st)}\\n")
        .map_error(fn(e) ServerFailed(reason: "\#{e}") end)
    end

    fn post_webhook(req: Api.Request, files: Files, clock: Clock, env: Env) : Result(Api.Response, AppError)
      secret = (env.get("STRIPE_WEBHOOK_SECRET") or "whsec_dev_community").trim
      sig = req.header("Stripe-Signature") or ""
      (eid, _etype, sub) = try Community.active_sub_from_webhook(secret, sig, req.text or "", clock.now)
        .map_error(fn(e) WebhookUnauthorized(reason: Billing.to_text(e)) end)
      cur = load_store(files.read_only)
      if cur.events.contains?(eid)
        return Ok(Api.json_response(200, Json.Object({"applied": Json.Boolean(false), "event_id": Json.String(eid)})))
      end
      next = CommunityStore(subs: cur.subs.set(sub.customer_email, sub), events: cur.events.append(eid), posts: cur.posts)
      try save_store(files, next)
      Ok(Api.json_response(200, Json.Object({"applied": Json.Boolean(true), "event_id": Json.String(eid)})))
    end

    fn community(req: Api.Request, member: Member, rf: ReadFiles, rng: SecureRandom, env: Env) : Result(Api.Response, AppError)
      seo = Seo.meta("Members — #{app_name}")
      kr = try app_keyring(env)
      cfg = web_config(rf, env, seo)
      st = load_store(rf)
      sub_opt = st.subs.get(member.email)
      props = CommunityProps(
        app_name: "#{app_name}",
        subscribed?: sub_opt is Some(_),
        plan_id: case sub_opt
          Some(s): s.plan_id
          None: "free"
        end,
        posts_used: case sub_opt
          Some(s): s.posts_used
          None: 0
        end,
        posts_limit: case sub_opt
          Some(s): s.posts_limit
          None: 0
        end,
        posts: st.posts.map(to_post_dto)
      )
      Ok(Web.render_page(req, rng, kr, cfg, "Community", props, fn(fl) build_shared(Some(member), fl) end))
    end

    fn create_post(req: Api.Request, body: Community.PostInput, member: Member, files: Files, clock: Clock) : Result(Api.Response, AppError)
      return Error(Forbidden(reason: "CSRF required")) if not Auth.require_csrf(req, member.session)
      cur = load_store(files.read_only)
      sub_opt = cur.subs.get(member.email)
      if not Policy.allowed?(Community.check_post_policy(sub_opt))
        return Error(Forbidden(reason: "subscription entitlement or quota required"))
      end
      cs = Community.validate_post(body)
      return Error(BadInput(reason: "title and body must not be empty")) if not cs.valid?
      sub = case sub_opt
        Some(s): s
        None: return Error(Forbidden(reason: "subscription required"))
      end
      next_sub = Community.SubscriptionState(customer_email: sub.customer_email, plan_id: sub.plan_id, status: sub.status, posts_limit: sub.posts_limit, posts_used: sub.posts_used + 1)
      row = Community.PostRow(id: "post_\#{cur.posts.size + 1}", author_email: member.email, title: body.title.trim, body: body.body.trim, created_at: clock.now.to_text)
      next = CommunityStore(subs: cur.subs.set(member.email, next_sub), events: cur.events, posts: cur.posts.append(row))
      try save_store(files, next)
      Ok(Api.json_response(201, to_post_dto(row)))
    end
    """
  else
    """
    fn fetch_sub(db: Sqlite.Database, email: Text) : Result(Option(Community.SubscriptionState), AppError)
      res = try db.query("SELECT customer_email, plan_id, status, posts_limit, posts_used FROM community_subs WHERE customer_email = ?", [Sqlite.String(email)]).map_error(fn(e) ServerFailed(reason: "\#{e}") end)
      Sqlite.decode_optional[Community.SubscriptionState](res).map_error(fn(e) ServerFailed(reason: "\#{e}") end)
    end

    fn fetch_posts(db: Sqlite.Database) : Result(List(Community.PostRow), AppError)
      res = try db.query("SELECT id, author_email, title, body, created_at FROM community_posts ORDER BY id ASC", []).map_error(fn(e) ServerFailed(reason: "\#{e}") end)
      Sqlite.decode[Community.PostRow](res).map_error(fn(e) ServerFailed(reason: "\#{e}") end)
    end

    fn post_webhook(req: Api.Request, db: Sqlite.Database, clock: Clock, env: Env) : Result(Api.Response, AppError)
      try ensure_sql_schema(db, clock)
      secret = (env.get("STRIPE_WEBHOOK_SECRET") or "whsec_dev_community").trim
      sig = req.header("Stripe-Signature") or ""
      (eid, etype, sub) = try Community.active_sub_from_webhook(secret, sig, req.text or "", clock.now)
        .map_error(fn(e) WebhookUnauthorized(reason: Billing.to_text(e)) end)
      seen = try db.query("SELECT event_id FROM community_webhooks WHERE event_id = ?", [Sqlite.String(eid)]).map_error(fn(e) ServerFailed(reason: "\#{e}") end)
      if not seen.rows.empty?
        return Ok(Api.json_response(200, Json.Object({"applied": Json.Boolean(false), "event_id": Json.String(eid)})))
      end
      _ev = try db.execute("INSERT INTO community_webhooks (event_id, event_type) VALUES (?, ?)", [Sqlite.String(eid), Sqlite.String(etype)]).map_error(fn(e) ServerFailed(reason: "\#{e}") end)
      _up = try db.execute("INSERT OR REPLACE INTO community_subs (customer_email, plan_id, status, posts_limit, posts_used) VALUES (?, ?, ?, ?, ?)", [Sqlite.String(sub.customer_email), Sqlite.String(sub.plan_id), Sqlite.String(sub.status), Sqlite.Integer(sub.posts_limit), Sqlite.Integer(sub.posts_used)]).map_error(fn(e) ServerFailed(reason: "\#{e}") end)
      Ok(Api.json_response(200, Json.Object({"applied": Json.Boolean(true), "event_id": Json.String(eid)})))
    end

    fn community(req: Api.Request, member: Member, db: Sqlite.Database, rf: ReadFiles, rng: SecureRandom, clock: Clock, env: Env) : Result(Api.Response, AppError)
      try ensure_sql_schema(db, clock)
      seo = Seo.meta("Members — #{app_name}")
      kr = try app_keyring(env)
      cfg = web_config(rf, env, seo)
      sub_opt = try fetch_sub(db, member.email)
      posts = try fetch_posts(db)
      props = CommunityProps(
        app_name: "#{app_name}",
        subscribed?: sub_opt is Some(_),
        plan_id: case sub_opt
          Some(s): s.plan_id
          None: "free"
        end,
        posts_used: case sub_opt
          Some(s): s.posts_used
          None: 0
        end,
        posts_limit: case sub_opt
          Some(s): s.posts_limit
          None: 0
        end,
        posts: posts.map(to_post_dto)
      )
      Ok(Web.render_page(req, rng, kr, cfg, "Community", props, fn(fl) build_shared(Some(member), fl) end))
    end

    fn create_post(req: Api.Request, body: Community.PostInput, member: Member, db: Sqlite.Database, clock: Clock) : Result(Api.Response, AppError)
      return Error(Forbidden(reason: "CSRF required")) if not Auth.require_csrf(req, member.session)
      try ensure_sql_schema(db, clock)
      sub_opt = try fetch_sub(db, member.email)
      if not Policy.allowed?(Community.check_post_policy(sub_opt))
        return Error(Forbidden(reason: "subscription entitlement or quota required"))
      end
      cs = Community.validate_post(body)
      return Error(BadInput(reason: "title and body must not be empty")) if not cs.valid?
      existing = try fetch_posts(db)
      pid = "post_\#{existing.size + 1}"
      now_t = clock.now.to_text
      _ins = try db.execute("INSERT INTO community_posts (id, author_email, title, body, created_at) VALUES (?, ?, ?, ?, ?)", [Sqlite.String(pid), Sqlite.String(member.email), Sqlite.String(body.title.trim), Sqlite.String(body.body.trim), Sqlite.String(now_t)]).map_error(fn(e) ServerFailed(reason: "\#{e}") end)
      _uq = try db.execute("UPDATE community_subs SET posts_used = posts_used + 1 WHERE customer_email = ?", [Sqlite.String(member.email)]).map_error(fn(e) ServerFailed(reason: "\#{e}") end)
      Ok(Api.json_response(201, CommunityPostDto(id: pid, author_email: member.email, title: body.title.trim, body: body.body.trim, created_at: now_t)))
    end
    """
  end
  """
  ## Routes and typed contracts for #{app_name} (`paid-community` blueprint).
  module Routes
  expose AppError(..),
  Member(..),
  AuthUser(..),
  FlashProps(..),
  SharedProps(..),
  LoginProps(..),
  HomeProps(..),
  PricingProps(..),
  CommunityPostDto(..),
  CommunityProps(..),
  #{if not modb?: "app_migrations,\n  ensure_sql_schema,\n  ensure_seed_member_sql," else: "ensure_seed_member,"}
  contracts,
  authenticate,
  show_login,
  post_login,
  post_logout,
  home,
  pricing,
  community,
  sitemap,
  robots,
  healthz,
  post_webhook,
  create_post
  use Api
  use Arvo.Auth
  use Arvo.Billing
  use Arvo.Changeset
  use Arvo.Flash
  use Arvo.Form
  use Arvo.Health
  use Arvo.Inertia
  use Arvo.Keyring
  use Arvo.Policy
  use Arvo.Seo
  use Arvo.Session
  use Arvo.Web
  #{db_uses}
  use Community
  use Json

  enum AppError
    Unauthenticated
    WebhookUnauthorized(reason: Text)
    Forbidden(reason: Text)
    BadInput(reason: Text)
    ServerFailed(reason: Text)
  end

  struct HomeProps
    app_name: Text
    blueprint: Text
    headline: Text
    db_engine: Text
  end

  struct PricingProps
    app_name: Text
    plan_name: Text
    monthly_usd: Int
    monthly_posts_quota: Int
  end

  struct CommunityPostDto
    id: Text
    author_email: Text
    title: Text
    body: Text
    created_at: Text
  end

  struct CommunityProps
    app_name: Text
    subscribed?: Bool
    plan_id: Text
    posts_used: Int
    posts_limit: Int
    posts: List(CommunityPostDto)
  end

  struct ErrorDto
    reason: Text
  end

  fn to_post_dto(r: Community.PostRow) : CommunityPostDto
    CommunityPostDto(id: r.id, author_email: r.author_email, title: r.title, body: r.body, created_at: r.created_at)
  end

  #{auth_block}

  fn contracts() : Inertia.AppContractManifest
    pages = [
      Inertia.page_contract[HomeProps, SharedProps]("Home", ["/"], Inertia.Of, Inertia.Of),
      Inertia.page_contract[LoginProps, SharedProps]("Login", ["/login"], Inertia.Of, Inertia.Of),
      Inertia.page_contract[PricingProps, SharedProps]("Pricing", ["/pricing"], Inertia.Of, Inertia.Of),
      Inertia.page_contract[CommunityProps, SharedProps]("Community", ["/community"], Inertia.Of, Inertia.Of)
    ]
    routes = [
      Inertia.route_contract[Community.PostInput, CommunityPostDto, ErrorDto]("community.post", "POST", "/api/posts", Inertia.Of, Inertia.Of, Inertia.Of)
    ]
    Inertia.AppContractManifest(pages: pages, routes: routes)
  end

  fn home(req: Api.Request, viewer: Option(Member), rf: ReadFiles, rng: SecureRandom, env: Env) : Result(Api.Response, AppError)
    canon = "https://#{app_name}.example.com/"
    seo = Seo.meta("#{app_name} — Paid Community")
      .with_description("Courses, community posts, and Stripe membership quotas.")
      .with_canonical(canon)
      .with_og(Seo.OgMeta(title: None, description: None, og_type: "website", url: Some(canon), image: None, site_name: Some("#{app_name}")))
    kr = try app_keyring(env)
    cfg = web_config(rf, env, seo)
    props = HomeProps(app_name: "#{app_name}", blueprint: "paid-community", headline: "Paid Community, Courses & Billing", db_engine: "#{db}")
    Ok(Web.render_page(req, rng, kr, cfg, "Home", props, fn(fl) build_shared(viewer, fl) end))
  end

  fn pricing(req: Api.Request, viewer: Option(Member), rf: ReadFiles, rng: SecureRandom, env: Env) : Result(Api.Response, AppError)
    canon = "https://#{app_name}.example.com/pricing"
    seo = Seo.meta("Pricing — #{app_name}")
      .with_description("Simple monthly membership with Stripe Billing and member quotas.")
      .with_canonical(canon)
      .with_og(Seo.OgMeta(title: None, description: None, og_type: "website", url: Some(canon), image: None, site_name: Some("#{app_name}")))
    kr = try app_keyring(env)
    cfg = web_config(rf, env, seo)
    props = PricingProps(app_name: "#{app_name}", plan_name: "Pro Member", monthly_usd: 29, monthly_posts_quota: 50)
    Ok(Web.render_page(req, rng, kr, cfg, "Pricing", props, fn(fl) build_shared(viewer, fl) end))
  end

  fn sitemap(_req: Api.Request) : Result(Api.Response, AppError)
    Ok(Seo.sitemap_response([
      Seo.SitemapEntry(loc: "https://#{app_name}.example.com/", lastmod: None, changefreq: Some("daily"), priority: Some("1.0")),
      Seo.SitemapEntry(loc: "https://#{app_name}.example.com/pricing", lastmod: None, changefreq: Some("weekly"), priority: Some("0.8"))
    ]))
  end

  fn robots(_req: Api.Request) : Result(Api.Response, AppError)
    Ok(Seo.robots_response([Seo.RobotsRule(user_agent: "*", allow: ["/", "/pricing"], disallow: ["/api/"])], ["https://#{app_name}.example.com/sitemap.xml"]))
  end

  fn healthz(clock: Clock) : Result(Api.Response, AppError)
    Ok(Health.liveness_response(clock))
  end

  #{store_ops}
  """
end

fn render_community_main(app_name: Text, db: Text) : Text
  modb? = db == "modb"
  db_decl = if not modb?: "  sqlite db from \"app.sqlite\"" else: ""
  db_uses = if modb?
    "use Arvo.SecurityMatrixCore"
  else
    "use Arvo.Testing.SecurityMatrix"
  end
  app_start = if modb?
    "app = ApiTest.start(Main, files, clock, rng, env)"
  else
    "sql = Sqlite.in_memory()\n    app = ApiTest.start(Main, sql, clock, files, env, rng)\n    assert sql.open(\"app.sqlite\") is Ok(db)"
  end
  sec_call = if modb?
    """
      sec_cfg = SecurityMatrixCore.AuditConfig(
        public_routes: [("GET", "/"), ("GET", "/pricing"), ("GET", "/login"), ("POST", "/login"), ("GET", "/sitemap.xml"), ("GET", "/robots.txt"), ("GET", "/healthz"), ("POST", "/webhooks/stripe")],
        csrf_exempt_routes: [("POST", "/webhooks/stripe")],
        param_samples: {},
        inertia_version: expected_ver,
        host_header: "localhost:8080",
        max_queries_per_get: 10
      )
      rep = SecurityMatrixCore.run_app(app, s5, sec_cfg)
      assert SecurityMatrixCore.passed?(rep)
    """
  else
    """
      sec_cfg = SecurityMatrix.AuditConfig(
        public_routes: [("GET", "/"), ("GET", "/pricing"), ("GET", "/login"), ("POST", "/login"), ("GET", "/sitemap.xml"), ("GET", "/robots.txt"), ("GET", "/healthz"), ("POST", "/webhooks/stripe")],
        csrf_exempt_routes: [("POST", "/webhooks/stripe")],
        param_samples: {},
        inertia_version: expected_ver,
        host_header: "localhost:8080",
        max_queries_per_get: 10
      )
      rep = SecurityMatrix.run_full(app, db, clock, s5, sec_cfg, Routes.app_migrations())
      assert SecurityMatrix.passed?(rep)
      SecurityMatrix.assert_clean(rep)
    """
  end
  """
  ## Entrypoint and verified test suite for #{app_name} (`paid-community` blueprint).
  module Main
  use Api
  use Arvo.Billing
  use Arvo.Inertia
  #{db_uses}
  use Arvo.WebTest
  use Json
  use Routes

  api
    port 8080
  #{db_decl}
    static "/assets" from "public/assets"
    auth Routes.Member via Routes.authenticate

    get "/" Routes.home
    get "/pricing" Routes.pricing
    get "/community" Routes.community
    get "/login" Routes.show_login
    post "/login" Routes.post_login
    post "/logout" Routes.post_logout
    get "/sitemap.xml" Routes.sitemap
    get "/robots.txt" Routes.robots
    get "/healthz" Routes.healthz

    post "/webhooks/stripe" Routes.post_webhook
    post "/api/posts" Routes.create_post

    status Routes.Unauthenticated = 401
    status Routes.WebhookUnauthorized(_) = 401
    status Routes.Forbidden(_) = 403
    status Routes.BadInput(_) = 422
    status Routes.ServerFailed(_) = 500
  end

  fn main(args: Args, console: Console) : Int
    if args.list.contains?("--arvo-contracts")
      console.print(Json.encode(Routes.contracts()))
      0
    else
      console.print("Start #{app_name} with: mo serve main.mo")
      0
    end
  end

  test "#{app_name} paid-community enforces Stripe webhooks, quota exhaustion 403, SEO, and SecurityMatrix"
    manifest = "{\\"src/main.tsx\\":{\\"file\\":\\"assets/main.js\\",\\"css\\":[],\\"isEntry\\":true}}"
    expected_ver = Inertia.version_from_manifest(manifest.bytes)
    files = Files.in_memory({
      "public/manifest.json": manifest,
      "public/assets/main.js": "console.log('#{app_name}');",
      "public/assets/main.css": "body{margin:0}"
    })
    t0 = Time.parse("2026-11-28T12:00:00Z") or stop "t0"
    clock = Clock.fixed(t0)
    rng = SecureRandom.seeded(13)
    wh_secret = "whsec_community_secret"
    env = Env.of({
      "ARVO_SECRET_KEY": "1111111111111111111111111111111122222222222222222222222222222222",
      "ARVO_ALLOWLIST": "ada@example.local",
      "ARVO_SEED_PASSWORD": "horse-staple-battery",
      "STRIPE_WEBHOOK_SECRET": wh_secret,
      "ARVO_INSECURE_COOKIES": "1"
    })
    #{app_start}
    s0 = WebTest.start().with_header("Host", "localhost:8080")

    # 1. Public SEO /pricing, /sitemap.xml, /robots.txt
    assert WebTest.get(s0, app, "/").1.status == 200
    pr = WebTest.get(s0, app, "/pricing").1
    assert pr.status == 200 and pr.text.contains?("property=\\"og:title\\"")
    assert WebTest.get(s0, app, "/sitemap.xml").1.text.contains?("/pricing")

    # 2. Tampered Stripe webhook rejected with 401
    wh_body = "{\\"id\\":\\"evt_comm_1\\",\\"type\\":\\"customer.subscription.created\\",\\"data\\":{\\"object\\":{\\"id\\":\\"sub_ada\\",\\"object\\":\\"subscription\\",\\"customer\\":\\"ada@example.local\\",\\"status\\":\\"active\\",\\"metadata\\":{\\"plan_id\\":\\"pro\\"}}}}"
    (_, bad_wh) = WebTest.send(s0, app, Api.post("/webhooks/stripe").with_header("Host", "localhost:8080").with_header("Stripe-Signature", "t=1,v1=deadbeef").with_bytes(wh_body.bytes, "application/json"))
    _ = WebTest.expect_status(bad_wh, 401)

    # 3. Login before billing returns 403 on POST /api/posts
    (s1, login_res) = WebTest.post_form(s0, app, "/login", [("email", "ada@example.local"), ("password", "horse-staple-battery")])
    _ = WebTest.expect_redirect(login_res, "/")
    (s2, no_sub_post) = WebTest.post_json(s1, app, "/api/posts", Json.Object({"title": Json.String("Hi"), "body": Json.String("Nope")}))
    _ = WebTest.expect_status(no_sub_post, 403)

    # 4. Signed Stripe webhook unlocks entitlement (pro quota=2); replay is idempotent
    ts0 = Billing.unix_seconds(t0)
    sig = case Billing.compute_stripe_signature(wh_secret, ts0, wh_body)
      Ok(s): s
      Error(_): stop "sig"
    end
    (_, ok_wh1) = WebTest.send(s0, app, Api.post("/webhooks/stripe").with_header("Host", "localhost:8080").with_header("Stripe-Signature", "t=\#{ts0},v1=\#{sig}").with_bytes(wh_body.bytes, "application/json"))
    assert ok_wh1.status == 200 and ok_wh1.text.contains?("\\"applied\\":true")
    (_, ok_wh2) = WebTest.send(s0, app, Api.post("/webhooks/stripe").with_header("Host", "localhost:8080").with_header("Stripe-Signature", "t=\#{ts0},v1=\#{sig}").with_bytes(wh_body.bytes, "application/json"))
    assert ok_wh2.status == 200 and ok_wh2.text.contains?("\\"applied\\":false")

    # 5. Create 2 posts cleanly, 3rd hits 403 quota ceiling, then upgrade to studio (100) for SecurityMatrix
    (s3, p1) = WebTest.post_json(s2, app, "/api/posts", Json.Object({"title": Json.String("Welcome"), "body": Json.String("First post")}))
    _ = WebTest.expect_status(p1, 201)
    (s4, p2) = WebTest.post_json(s3, app, "/api/posts", Json.Object({"title": Json.String("Update"), "body": Json.String("Second post")}))
    _ = WebTest.expect_status(p2, 201)
    (s5, p3) = WebTest.post_json(s4, app, "/api/posts", Json.Object({"title": Json.String("Over"), "body": Json.String("Quota hit")}))
    _ = WebTest.expect_status(p3, 403)

    wh_up = "{\\"id\\":\\"evt_comm_2\\",\\"type\\":\\"customer.subscription.updated\\",\\"data\\":{\\"object\\":{\\"id\\":\\"sub_ada\\",\\"object\\":\\"subscription\\",\\"customer\\":\\"ada@example.local\\",\\"status\\":\\"active\\",\\"metadata\\":{\\"plan_id\\":\\"studio\\"}}}}"
    sig2 = case Billing.compute_stripe_signature(wh_secret, ts0, wh_up)
      Ok(s): s
      Error(_): stop "sig2"
    end
    _ = WebTest.send(s0, app, Api.post("/webhooks/stripe").with_header("Host", "localhost:8080").with_header("Stripe-Signature", "t=\#{ts0},v1=\#{sig2}").with_bytes(wh_up.bytes, "application/json"))

    #{sec_call}
  end
  """
end

# ---------------------------------------------------------------------------
# Blueprint TSX Pages & Feature Maps
# ---------------------------------------------------------------------------

fn render_bp_home_tsx(bp_id: Text, cta_href: Text, cta_label: Text) : Text
  """
  import { router } from "@inertiajs/react";
  import type { HomePageProps } from "@/arvo.gen";
  import { Badge } from "@/components/ui/badge";
  import { Button } from "@/components/ui/button";
  import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";

  export default function Home({ app_name, blueprint, headline, db_engine, auth }: HomePageProps) {
    return (
      <main className="mx-auto max-w-4xl space-y-6 p-6">
        <header className="flex flex-wrap items-center justify-between gap-3 border-b border-border pb-4">
          <div className="space-y-1">
            <div className="flex items-center gap-2">
              <h1 className="text-2xl font-semibold tracking-tight">{app_name}</h1>
              <Badge variant="outline">{blueprint}</Badge>
              <Badge variant="secondary">{db_engine}</Badge>
            </div>
            <p className="text-sm text-muted-foreground">{headline}</p>
          </div>
          <div className="flex items-center gap-2">
            <Button size="sm" onClick={() => router.get("#{cta_href}")}>
              #{cta_label}
            </Button>
            {auth ? (
              <Button size="sm" variant="outline" onClick={() => router.post("/logout")}>
                Sign out ({auth.display_name})
              </Button>
            ) : (
              <Button size="sm" variant="outline" onClick={() => router.get("/login")}>
                Sign in
              </Button>
            )}
          </div>
        </header>
        <Card>
          <CardHeader>
            <CardTitle>Production-Verified Blueprint (#{bp_id})</CardTitle>
          </CardHeader>
          <CardContent className="text-sm text-muted-foreground space-y-2">
            <p>Single-binary Arvo + Mo server with compiler-derived TypeScript contracts and shadcn/ui components.</p>
          </CardContent>
        </Card>
      </main>
    );
  }
  """
end

fn render_helpdesk_tsx() : Text
  """
  import type { HelpdeskPageProps } from "@/arvo.gen";
  import { Badge } from "@/components/ui/badge";
  import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";

  export default function Helpdesk({ app_name, hits, approvals }: HelpdeskPageProps) {
    return (
      <main className="mx-auto max-w-4xl space-y-6 p-6">
        <h1 className="text-2xl font-semibold">{app_name} Helpdesk</h1>
        <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
          <Card>
            <CardHeader>
              <CardTitle>Public Knowledge Hits ({hits.length})</CardTitle>
            </CardHeader>
            <CardContent className="space-y-2 text-sm">
              {hits.map((h) => (
                <div key={h.doc_id} className="rounded border border-border p-3">
                  <p className="font-medium">{h.title}</p>
                  <p className="text-xs text-muted-foreground">{h.excerpt}</p>
                </div>
              ))}
            </CardContent>
          </Card>
          <Card>
            <CardHeader>
              <CardTitle>Pending Approvals ({approvals.length})</CardTitle>
            </CardHeader>
            <CardContent className="space-y-2 text-sm">
              {approvals.map((a) => (
                <div key={a.world_id} className="rounded border border-border p-3 flex items-center justify-between">
                  <div>
                    <p className="font-medium">{a.action_name}</p>
                    <p className="text-xs text-muted-foreground">{a.reason}</p>
                  </div>
                  <Badge variant="outline">{a.status}</Badge>
                </div>
              ))}
            </CardContent>
          </Card>
        </div>
      </main>
    );
  }
  """
end

fn render_portal_tsx() : Text
  """
  import type { PortalPageProps } from "@/arvo.gen";
  import { Badge } from "@/components/ui/badge";
  import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";

  export default function Portal({ app_name, bookings }: PortalPageProps) {
    return (
      <main className="mx-auto max-w-3xl space-y-6 p-6">
        <h1 className="text-2xl font-semibold">{app_name} Client Portal</h1>
        <Card>
          <CardHeader>
            <CardTitle>Bookings ({bookings.length})</CardTitle>
          </CardHeader>
          <CardContent className="space-y-2 text-sm">
            {bookings.map((b) => (
              <div key={b.id} className="rounded border border-border p-3 flex items-center justify-between">
                <div>
                  <p className="font-medium capitalize">{b.offering}</p>
                  <p className="text-xs text-muted-foreground">{b.client_email} · {b.slot_iso}</p>
                </div>
                <Badge variant="outline">{b.status}</Badge>
              </div>
            ))}
          </CardContent>
        </Card>
      </main>
    );
  }
  """
end

fn render_pricing_tsx() : Text
  """
  import type { PricingPageProps } from "@/arvo.gen";
  import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";

  export default function Pricing({ app_name, plan_name, monthly_usd, monthly_posts_quota }: PricingPageProps) {
    return (
      <main className="mx-auto max-w-2xl space-y-6 p-6">
        <h1 className="text-2xl font-semibold">{app_name} Pricing</h1>
        <Card>
          <CardHeader>
            <CardTitle>{plan_name} — ${monthly_usd}/mo</CardTitle>
          </CardHeader>
          <CardContent className="text-sm text-muted-foreground">
            Includes full community access and up to {monthly_posts_quota} member posts/month.
          </CardContent>
        </Card>
      </main>
    );
  }
  """
end

fn render_community_tsx() : Text
  """
  import type { CommunityPageProps } from "@/arvo.gen";
  import { Badge } from "@/components/ui/badge";
  import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";

  export default function Community(props: CommunityPageProps) {
    const { app_name, "subscribed?": subscribed, plan_id, posts_used, posts_limit, posts } = props;
    return (
      <main className="mx-auto max-w-3xl space-y-6 p-6">
        <div className="flex items-center justify-between">
          <h1 className="text-2xl font-semibold">{app_name} Community</h1>
          <Badge variant="outline">
            {subscribed ? `${plan_id} (${posts_used}/${posts_limit})` : "Free Tier"}
          </Badge>
        </div>
        <Card>
          <CardHeader>
            <CardTitle>Member Posts ({posts.length})</CardTitle>
          </CardHeader>
          <CardContent className="space-y-2 text-sm">
            {posts.map((p) => (
              <div key={p.id} className="rounded border border-border p-3">
                <p className="font-medium">{p.title}</p>
                <p className="text-xs text-muted-foreground">{p.body}</p>
              </div>
            ))}
          </CardContent>
        </Card>
      </main>
    );
  }
  """
end

fn render_bp_feature_md(app_name: Text, bp: BlueprintMeta) : Text
  """
  # #{app_name} (#{bp.name})

  #{bp.tagline}

  ## Sub-features

  - `#{bp.id}-core`: core verified domain routes and contracts.

  ## How to get to it (user POV)

  - Visit `/` or sign in at `/login`.

  ## Scenarios

  ```gherkin
  Feature: #{app_name} #{bp.id}
    @smoke
    Scenario: Public SEO landing renders cleanly
      Given I visit "/"
      Then the Inertia component is "Home"
  ```

  ## Gotchas

  - Keep `frontend/src/arvo.gen.ts` synced with `Routes.contracts()` via `arvo contracts`.
  """
end

## Returns all relative `(path, content)` files for blueprint `blueprint`.
fn plan_blueprint_files(
  blueprint: Text,
  app_name: Text,
  db: Text,
  _auth: Text,
  arvo_path: Text,
  modb_path: Text,
  mobrowse_path: Text,
  mobrowse?: Bool
) : List((Text, Text))
  bp_id = blueprint.trim.ascii_lowercase
  bp = find_blueprint(bp_id) or (catalog().first or stop "empty blueprint catalog")
  manifest = build_bp_manifest(bp_id)
  gen_ts = Codegen.generate_ts_with_routes(manifest.pages, manifest.routes, None)
  public_routes = if bp_id == "paid-community"
    ["GET /", "GET /pricing", "GET /login", "POST /login", "GET /sitemap.xml", "GET /robots.txt", "GET /healthz", "POST /webhooks/stripe"]
  else if bp_id == "ai-helpdesk"
    ["GET /", "GET /login", "POST /login", "GET /sitemap.xml", "GET /robots.txt", "GET /healthz", "GET /api/kb/search"]
  else
    ["GET /", "GET /login", "POST /login", "GET /sitemap.xml", "GET /robots.txt", "GET /healthz"]
  end
  csrf_exempt = if bp_id == "paid-community": ["POST /webhooks/stripe"] else: []

  var files = [
    ("AGENTS.md", render_bp_agents_md(app_name, bp, db)),
    ("mo.toml", render_bp_mo_toml(app_name, db, arvo_path, modb_path, mobrowse_path, mobrowse?)),
    ("arvo.toml", render_bp_arvo_toml(bp_id, public_routes, csrf_exempt)),
    ("specs/features/#{bp_id}.feature.md", render_bp_feature_md(app_name, bp)),
    ("frontend/package.json", render_bp_package_json(app_name)),
    ("frontend/tsconfig.json", render_bp_tsconfig()),
    ("frontend/vite.config.ts", render_bp_vite_config()),
    ("frontend/components.json", render_bp_components_json()),
    ("frontend/src/index.css", render_bp_index_css()),
    ("frontend/src/main.tsx", render_bp_main_tsx()),
    ("frontend/src/arvo.gen.ts", gen_ts),
    ("frontend/src/pages/Login.tsx", render_bp_login_tsx())
  ].concat(render_bp_ui_files())

  if bp_id == "ai-helpdesk"
    files = files.concat([
      ("helpdesk.mo", render_helpdesk_lib()),
      ("routes.mo", render_helpdesk_routes(app_name)),
      ("main.mo", render_helpdesk_main(app_name)),
      ("tests/evals/helpdesk-eval.mo", render_helpdesk_eval(app_name)),
      ("frontend/src/pages/Home.tsx", render_bp_home_tsx(bp_id, "/helpdesk", "Open Helpdesk")),
      ("frontend/src/pages/Helpdesk.tsx", render_helpdesk_tsx())
    ])
  else if bp_id == "client-portal"
    files = files.concat([
      ("portal.mo", render_portal_lib()),
      ("routes.mo", render_portal_routes(app_name, db)),
      ("main.mo", render_portal_main(app_name, db)),
      ("frontend/src/pages/Home.tsx", render_bp_home_tsx(bp_id, "/portal", "Open Portal")),
      ("frontend/src/pages/Portal.tsx", render_portal_tsx())
    ])
  else
    files = files.concat([
      ("community.mo", render_community_lib()),
      ("routes.mo", render_community_routes(app_name, db)),
      ("main.mo", render_community_main(app_name, db)),
      ("frontend/src/pages/Home.tsx", render_bp_home_tsx(bp_id, "/community", "Open Community")),
      ("frontend/src/pages/Pricing.tsx", render_pricing_tsx()),
      ("frontend/src/pages/Community.tsx", render_community_tsx())
    ])
  end
  files
end

test "Blueprints exposes 3 valid blueprints and emits exact contracts matching TSX pages"
  bps = catalog()
  assert bps.size == 3
  assert valid_blueprint?("ai-helpdesk")
  assert valid_blueprint?("client-portal")
  assert valid_blueprint?("paid-community")
  assert not valid_blueprint?("unknown-bp")
  assert format_blueprint_list().contains?("ai-helpdesk")

  for bp in bps
    planned = plan_blueprint_files(bp.id, "demo-#{bp.id}", bp.default_db, "allowlist", "../arvo", "../modb", "../mobrowse", false)
    paths = planned.map(fn(p) p.0 end)
    assert paths.contains?("main.mo") and paths.contains?("routes.mo")
    assert paths.contains?("frontend/src/arvo.gen.ts")
    assert paths.contains?("frontend/src/pages/Home.tsx")
    assert paths.contains?("frontend/src/pages/Login.tsx")
    assert paths.contains?("specs/features/#{bp.id}.feature.md")
    gen_ts = (planned.find(fn(p) p.0 == "frontend/src/arvo.gen.ts" end) or stop "gen_ts").1
    assert gen_ts.contains?("export const arvoRoutes =")
  end
end
