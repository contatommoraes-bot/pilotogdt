import { createFileRoute, Link } from "@tanstack/react-router";
import {
  Upload,
  Map,
  Users,
  BarChart3,
  Shield,
  FlaskConical,
  LogIn,
  ArrowRight,
} from "lucide-react";
import { GlobalNavigation } from "@/components/GlobalNavigation";
import { useCurrentProfile } from "@/hooks/use-current-profile";
import { supabase } from "@/integrations/supabase/client";
import { useEffect, useState } from "react";

export const Route = createFileRoute("/")({
  head: () => ({
    meta: [
      { title: "GDT v2 — Menu Principal" },
      { name: "description", content: "Sistema de auditoria de deslocamento operacional." },
    ],
  }),
  component: Index,
});

type Tile = {
  to: string;
  label: string;
  description: string;
  icon: typeof Upload;
  adminOnly?: boolean;
};

const TILES: Tile[] = [
  {
    to: "/import",
    label: "Importação",
    description: "Carregar planilhas e consolidar atendimentos.",
    icon: Upload,
  },
  {
    to: "/routes",
    label: "Rotas do Dia",
    description: "Calcular, revisar e aprovar a rota de cada técnico.",
    icon: Map,
  },
  {
    to: "/technicians-base",
    label: "Cadastro de Base",
    description: "Vincular base e GEO de cada técnico.",
    icon: Users,
  },
  {
    to: "/consolidated-routes",
    label: "Consolidado",
    description: "Acompanhar o resultado operacional aprovado.",
    icon: BarChart3,
  },
  {
    to: "/users",
    label: "Gestão de Usuários",
    description: "Convidar supervisores e administrar acessos.",
    icon: Shield,
    adminOnly: true,
  },
  {
    to: "/phase5-test",
    label: "Teste Fase 5",
    description: "Ambiente de validação interna.",
    icon: FlaskConical,
    adminOnly: true,
  },
];

function Index() {
  const [hasSession, setHasSession] = useState<boolean | null>(null);
  const { data: profile } = useCurrentProfile();

  useEffect(() => {
    let mounted = true;
    supabase.auth.getSession().then(({ data }) => {
      if (mounted) setHasSession(!!data.session);
    });
    const { data: sub } = supabase.auth.onAuthStateChange((_e, s) => {
      setHasSession(!!s);
    });
    return () => {
      mounted = false;
      sub.subscription.unsubscribe();
    };
  }, []);

  if (hasSession === false) {
    return <Landing />;
  }

  const isAdmin = profile?.role === "admin" && profile?.status === "active";
  const tiles = TILES.filter((t) => !t.adminOnly || isAdmin);

  return (
    <div className="min-h-screen bg-background font-sans">
      <GlobalNavigation />
      <main className="container mx-auto px-6 py-8">
        <header className="mb-8">
          <p
            className="text-[12px] font-bold uppercase tracking-[0.05em] text-muted-foreground"
            style={{ fontFamily: "var(--font-sans)" }}
          >
            Menu Principal
          </p>
          <h1 className="mt-1 text-[24px] font-semibold leading-8 text-foreground">
            Bem-vindo ao GDT v2
            {profile?.full_name ? `, ${profile.full_name.split(" ")[0]}` : ""}
          </h1>
          <p className="mt-1 text-[14px] leading-5 text-muted-foreground">
            Sistema de auditoria e validação de deslocamento técnico.
          </p>
        </header>

        <section className="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-3">
          {tiles.map(({ to, label, description, icon: Icon }) => (
            <Link
              key={to}
              to={to}
              className="group flex flex-col gap-3 rounded-lg border border-border bg-card p-6 shadow-[0px_2px_4px_rgba(0,0,0,0.05)] transition-all hover:border-ring hover:shadow-md"
            >
              <div className="flex items-center justify-between">
                <span className="inline-flex h-10 w-10 items-center justify-center rounded-md bg-accent text-accent-foreground">
                  <Icon className="h-5 w-5" />
                </span>
                <ArrowRight className="h-4 w-4 text-muted-foreground transition-transform group-hover:translate-x-0.5 group-hover:text-foreground" />
              </div>
              <div>
                <h2 className="text-[16px] font-semibold leading-6 text-foreground">{label}</h2>
                <p className="mt-1 text-[13px] leading-[18px] text-muted-foreground">
                  {description}
                </p>
              </div>
            </Link>
          ))}
        </section>
      </main>
    </div>
  );
}

function Landing() {
  return (
    <div className="flex min-h-screen items-center justify-center bg-background px-4 font-sans">
      <div className="max-w-md rounded-lg border border-border bg-card p-8 text-center shadow-[0px_2px_4px_rgba(0,0,0,0.05)]">
        <p className="text-[12px] font-bold uppercase tracking-[0.05em] text-muted-foreground">
          GDT v2
        </p>
        <h1 className="mt-2 text-[24px] font-semibold leading-8 text-foreground">
          Auditoria de Deslocamento
        </h1>
        <p className="mt-2 text-[14px] leading-5 text-muted-foreground">
          Faça login para acessar o Menu Principal.
        </p>
        <div className="mt-6 flex justify-center">
          <Link
            to="/auth"
            className="inline-flex items-center justify-center gap-2 rounded-md bg-primary px-5 py-2 text-sm font-medium text-primary-foreground transition-colors hover:bg-primary/90"
          >
            <LogIn className="h-4 w-4" /> Entrar
          </Link>
        </div>
      </div>
    </div>
  );
}
