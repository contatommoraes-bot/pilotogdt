import { createFileRoute, useNavigate, Link } from "@tanstack/react-router";
import { useEffect, useState } from "react";
import { useServerFn } from "@tanstack/react-start";
import { supabase } from "@/integrations/supabase/client";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { touchLastLogin } from "@/lib/api/user-management.functions";

export const Route = createFileRoute("/auth")({
  ssr: false,
  validateSearch: (s: Record<string, unknown>): { next?: string } => {
    const next =
      typeof s.next === "string" && s.next.startsWith("/") && !s.next.startsWith("//")
        ? s.next
        : undefined;
    return next ? { next } : {};
  },
  component: AuthPage,
});

function AuthPage() {
  const navigate = useNavigate();
  const { next } = Route.useSearch();
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [resetSent, setResetSent] = useState(false);
  const [sendingReset, setSendingReset] = useState(false);

  function goNext() {
    if (next) {
      window.location.href = next;
    } else {
      navigate({ to: "/routes" });
    }
  }

  useEffect(() => {
    supabase.auth.getUser().then(({ data }) => {
      if (data.user) goNext();
    });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const touchLogin = useServerFn(touchLastLogin);

  async function handleSignIn(e: React.FormEvent) {
    e.preventDefault();
    setError(null);
    setLoading(true);
    const { error } = await supabase.auth.signInWithPassword({ email, password });
    setLoading(false);
    if (error) return setError(error.message);
    try { await touchLogin(); } catch { /* non-blocking */ }
    goNext();
  }

  async function handleForgotPassword() {
    if (!email) {
      setError("Informe seu e-mail para receber o link de redefinição.");
      return;
    }
    setSendingReset(true);
    setError(null);
    const redirectTo =
      typeof window !== "undefined" ? window.location.origin + "/set-password" : undefined;
    const { error } = await supabase.auth.resetPasswordForEmail(email, { redirectTo });
    setSendingReset(false);
    if (error) return setError(error.message);
    setResetSent(true);
  }

  return (
    <div className="flex min-h-screen items-center justify-center bg-background px-4">
      <Card className="w-full max-w-md">
        <CardHeader>
          <CardTitle>GDT</CardTitle>
          <CardDescription>Acesso ao sistema de auditoria de deslocamento</CardDescription>
        </CardHeader>
        <CardContent>
          <form onSubmit={handleSignIn} className="space-y-4">
            <div className="space-y-2">
              <Label htmlFor="email-in">E-mail</Label>
              <Input id="email-in" type="email" required value={email} onChange={(e) => setEmail(e.target.value)} />
            </div>
            <div className="space-y-2">
              <Label htmlFor="pwd-in">Senha</Label>
              <Input id="pwd-in" type="password" required value={password} onChange={(e) => setPassword(e.target.value)} />
            </div>
            <Button type="submit" className="w-full" disabled={loading}>
              {loading ? "Entrando..." : "Entrar"}
            </Button>
          </form>
          <div className="mt-3 text-right">
            <button
              type="button"
              onClick={handleForgotPassword}
              disabled={sendingReset}
              className="text-xs text-muted-foreground underline hover:text-foreground disabled:opacity-50"
            >
              {sendingReset ? "Enviando..." : "Esqueci minha senha"}
            </button>
          </div>
          {resetSent && (
            <p className="mt-3 text-sm text-green-600">
              Se o e-mail estiver cadastrado, você receberá o link para redefinir sua senha.
              Caso não receba, peça ao administrador para gerar um link manual.
            </p>
          )}
          {error && <p className="mt-4 text-sm text-destructive">{error}</p>}
          <div className="mt-6 rounded-md border border-border bg-muted/40 p-3 text-xs text-muted-foreground">
            Piloto experimental — o cadastro público está desativado. Novos supervisores
            devem ser cadastrados manualmente pelo administrador do sistema.
          </div>
          <p className="mt-4 text-center text-xs text-muted-foreground">
            <Link to="/">Voltar</Link>
          </p>
        </CardContent>
      </Card>
    </div>
  );
}
