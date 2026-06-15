import { Link, useNavigate, useRouterState } from "@tanstack/react-router";
import { Home, Upload, Map, Users, FlaskConical, BarChart3, LogOut } from "lucide-react";
import { Button } from "@/components/ui/button";
import { supabase } from "@/integrations/supabase/client";

const NAV_ITEMS = [
  { to: "/", label: "Menu Principal", icon: Home },
  { to: "/import", label: "Importação", icon: Upload },
  { to: "/routes", label: "Rotas do Dia", icon: Map },
  { to: "/technicians-base", label: "Cadastro de Base", icon: Users },
  { to: "/phase5-test", label: "Teste Fase 5", icon: FlaskConical },
  { to: "/consolidated-routes", label: "Consolidado", icon: BarChart3 },
] as const;

export function GlobalNavigation() {
  const navigate = useNavigate();
  const pathname = useRouterState({ select: (s) => s.location.pathname });

  async function handleSignOut() {
    await supabase.auth.signOut();
    navigate({ to: "/auth" });
  }

  return (
    <nav className="sticky top-0 z-40 w-full border-b bg-background/95 backdrop-blur supports-[backdrop-filter]:bg-background/80">
      <div className="container mx-auto flex flex-wrap items-center gap-1 px-4 py-2">
        <span className="mr-3 text-sm font-semibold tracking-tight">GDT v2</span>
        <div className="flex flex-wrap items-center gap-1">
          {NAV_ITEMS.map(({ to, label, icon: Icon }) => {
            const active = pathname === to;
            return (
              <Button
                key={to}
                asChild
                size="sm"
                variant={active ? "default" : "ghost"}
                className="h-8"
              >
                <Link to={to}>
                  <Icon className="mr-1 h-3.5 w-3.5" />
                  {label}
                </Link>
              </Button>
            );
          })}
        </div>
        <div className="ml-auto">
          <Button size="sm" variant="outline" className="h-8" onClick={handleSignOut}>
            <LogOut className="mr-1 h-3.5 w-3.5" /> Sair
          </Button>
        </div>
      </div>
    </nav>
  );
}
