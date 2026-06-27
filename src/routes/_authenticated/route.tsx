import { createFileRoute, Outlet, redirect, useRouter } from "@tanstack/react-router";
import { useEffect } from "react";
import { supabase } from "@/integrations/supabase/client";
import { ProfileGate } from "@/components/ProfileGate";
import { Button } from "@/components/ui/button";
import { reportLovableError } from "@/lib/lovable-error-reporting";

function AuthenticatedErrorComponent({ error, reset }: { error: Error; reset: () => void }) {
  const router = useRouter();
  useEffect(() => {
    console.error("[authenticated route error]", error);
    reportLovableError(error, { boundary: "authenticated_route" });
  }, [error]);
  return (
    <div className="flex min-h-screen items-center justify-center px-4">
      <div className="max-w-md rounded-lg border bg-card p-6 text-center shadow-sm">
        <h1 className="text-lg font-semibold">Não foi possível carregar esta tela</h1>
        <p className="mt-2 text-sm text-muted-foreground">
          Ocorreu um erro ao montar a página. Os detalhes técnicos foram registrados.
        </p>
        {error?.message ? (
          <p className="mt-2 break-words rounded bg-muted px-2 py-1 text-left text-xs text-muted-foreground">
            {error.message}
          </p>
        ) : null}
        <div className="mt-4 flex flex-wrap justify-center gap-2">
          <Button
            size="sm"
            onClick={() => {
              router.invalidate();
              reset();
            }}
          >
            Tentar novamente
          </Button>
          <Button size="sm" variant="outline" onClick={() => router.navigate({ to: "/" })}>
            Voltar ao início
          </Button>
        </div>
      </div>
    </div>
  );
}

export const Route = createFileRoute("/_authenticated")({
  ssr: false,
  beforeLoad: async () => {
    const { data, error } = await supabase.auth.getUser();
    if (error || !data.user) throw redirect({ to: "/auth" });
    return { user: data.user };
  },
  component: () => (
    <ProfileGate>
      <Outlet />
    </ProfileGate>
  ),
  errorComponent: AuthenticatedErrorComponent,
});
