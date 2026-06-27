import { useNavigate } from "@tanstack/react-router";
import { useEffect, type ReactNode } from "react";
import { useServerFn } from "@tanstack/react-start";
import { supabase } from "@/integrations/supabase/client";
import { Button } from "@/components/ui/button";
import { useCurrentProfile } from "@/hooks/use-current-profile";
import { touchLastLogin } from "@/lib/api/user-management.functions";

export function ProfileGate({ children }: { children: ReactNode }) {
  const { data: profile, isLoading, isError, error } = useCurrentProfile();
  const navigate = useNavigate();
  const touchLogin = useServerFn(touchLastLogin);

  // Atualiza `last_login_at` quando uma sessão ativa carrega o perfil.
  useEffect(() => {
    if (profile?.status === "active") {
      touchLogin().catch(() => {});
    }
  }, [profile?.id, profile?.status]);

  async function handleSignOut() {
    await supabase.auth.signOut();
    navigate({ to: "/auth" });
  }

  if (isLoading) {
    return (
      <div className="flex min-h-screen items-center justify-center text-sm text-muted-foreground">
        Carregando perfil...
      </div>
    );
  }

  if (isError) {
    return (
      <CenteredMessage
        title="Erro ao carregar perfil"
        body={(error as Error)?.message ?? "Tente novamente."}
        onSignOut={handleSignOut}
      />
    );
  }

  if (!profile) {
    return (
      <CenteredMessage
        title="Usuário sem perfil autorizado"
        body="Seu acesso ainda não foi liberado. Solicite ao administrador para cadastrar seu perfil."
        onSignOut={handleSignOut}
      />
    );
  }

  if (profile.status === "disabled") {
    return (
      <CenteredMessage
        title="Acesso desativado"
        body="Seu usuário está desativado. Procure o administrador."
        onSignOut={handleSignOut}
      />
    );
  }

  if (profile.status === "pending") {
    return (
      <CenteredMessage
        title="Acesso pendente"
        body="Seu acesso está pendente de aprovação pelo administrador."
        onSignOut={handleSignOut}
      />
    );
  }

  return <>{children}</>;
}

function CenteredMessage({
  title,
  body,
  onSignOut,
}: {
  title: string;
  body: string;
  onSignOut: () => void;
}) {
  return (
    <div className="flex min-h-screen items-center justify-center px-4">
      <div className="max-w-md rounded-lg border bg-card p-6 text-center shadow-sm">
        <h1 className="text-lg font-semibold">{title}</h1>
        <p className="mt-2 text-sm text-muted-foreground">{body}</p>
        <Button className="mt-4" variant="outline" onClick={onSignOut}>
          Sair
        </Button>
      </div>
    </div>
  );
}
