import { Link, useNavigate, useRouterState } from "@tanstack/react-router";
import { Home, Upload, Map, Users, FlaskConical, BarChart3, LogOut, Shield } from "lucide-react";
import { Button } from "@/components/ui/button";
import { supabase } from "@/integrations/supabase/client";
import { useCurrentProfile } from "@/hooks/use-current-profile";

type NavItem = { to: string; label: string; icon: typeof Home; adminOnly?: boolean };

const NAV_ITEMS: NavItem[] = [
  { to: "/", label: "Menu Principal", icon: Home },
  { to: "/import", label: "Importação", icon: Upload },
  { to: "/routes", label: "Rotas do Dia", icon: Map },
  { to: "/technicians-base", label: "Cadastro de Base", icon: Users },
  { to: "/consolidated-routes", label: "Consolidado", icon: BarChart3 },
  { to: "/phase5-test", label: "Teste Fase 5", icon: FlaskConical, adminOnly: true },
  { to: "/users", label: "Gestão de Usuários", icon: Shield, adminOnly: true },
];

export function GlobalNavigation() {
  const navigate = useNavigate();
  const pathname = useRouterState({ select: (s) => s.location.pathname });
  const { data: profile } = useCurrentProfile();
  const isAdmin = profile?.role === "admin" && profile?.status === "active";

  const items = NAV_ITEMS.filter((i) => !i.adminOnly || isAdmin);

  async function handleSignOut() {
    await supabase.auth.signOut();
    navigate({ to: "/auth" });
  }

  return (
    <nav className="sticky top-0 z-40 w-full border-b border-border/60 bg-background/90 backdrop-blur-md supports-[backdrop-filter]:bg-background/75">
      <div className="mx-auto flex max-w-[1400px] flex-wrap items-center gap-2 px-6 py-3">
        <div className="mr-4 flex items-center gap-2">
          <div className="flex h-7 w-7 items-center justify-center rounded-md bg-primary text-primary-foreground text-[11px] font-bold tracking-tight">G</div>
          <span className="text-sm font-semibold tracking-tight text-foreground">GDT v2</span>
        </div>
        <div className="flex flex-wrap items-center gap-0.5">
          {items.map(({ to, label, icon: Icon }) => {
            const active = pathname === to;
            return (
              <Link
                key={to}
                to={to}
                className={
                  active
                    ? "inline-flex items-center gap-1.5 rounded-full bg-primary px-3.5 py-1.5 text-[13px] font-medium text-primary-foreground shadow-sm transition"
                    : "inline-flex items-center gap-1.5 rounded-full px-3.5 py-1.5 text-[13px] font-medium text-muted-foreground hover:bg-muted hover:text-foreground transition"
                }
              >
                <Icon className="h-3.5 w-3.5" />
                {label}
              </Link>
            );
          })}
        </div>
        <div className="ml-auto flex items-center gap-3">
          {profile && (
            <span className="hidden text-xs text-muted-foreground sm:inline">
              {profile.full_name || profile.email}
              <span className="ml-1.5 rounded-full bg-muted px-2 py-0.5 text-[10px] uppercase tracking-wide text-foreground/70">{profile.role}</span>
            </span>
          )}
          <Button size="sm" variant="outline" className="h-8 rounded-full" onClick={handleSignOut}>
            <LogOut className="mr-1 h-3.5 w-3.5" /> Sair
          </Button>
        </div>
      </div>
    </nav>
  );
}
