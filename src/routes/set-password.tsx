import { createFileRoute, useNavigate, Link } from "@tanstack/react-router";
import { useEffect, useState } from "react";
import { useServerFn } from "@tanstack/react-start";
import { supabase } from "@/integrations/supabase/client";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { touchLastLogin } from "@/lib/api/user-management.functions";

export const Route = createFileRoute("/set-password")({
  ssr: false,
  component: SetPasswordPage,
});

function SetPasswordPage() {
  const navigate = useNavigate();
  const touchLogin = useServerFn(touchLastLogin);
  const [pwd, setPwd] = useState("");
  const [confirm, setConfirm] = useState("");
  const [loading, setLoading] = useState(false);
  const [checking, setChecking] = useState(true);
  const [hasSession, setHasSession] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [success, setSuccess] = useState(false);

  // Supabase invite/recovery links arrive with #access_token=...&type=invite|recovery
  // The client auto-detects and establishes a session.
  useEffect(() => {
    let mounted = true;
    const check = async () => {
      const { data } = await supabase.auth.getSession();
      if (!mounted) return;
      setHasSession(!!data.session);
      setChecking(false);
    };
    // Give detectSessionInUrl a tick to process the hash on first load
    const t = setTimeout(check, 200);
    const { data: sub } = supabase.auth.onAuthStateChange((_evt, session) => {
      setHasSession(!!session);
      setChecking(false);
    });
    return () => {
      mounted = false;
      clearTimeout(t);
      sub.subscription.unsubscribe();
    };
  }, []);

  async function handleSubmit(e: React.FormEvent) {
    e.preventDefault();
    setError(null);
    if (pwd.length < 8) return setError("A senha deve ter pelo menos 8 caracteres.");
    if (pwd !== confirm) return setError("As senhas não coincidem.");
    setLoading(true);
    const { error } = await supabase.auth.updateUser({ password: pwd });
    setLoading(false);
    if (error) return setError(error.message);
    setSuccess(true);
    try { await touchLogin(); } catch { /* non-blocking */ }
    setTimeout(() => navigate({ to: "/routes" }), 800);
  }

  return (
    <div className="flex min-h-screen items-center justify-center bg-background px-4">
      <Card className="w-full max-w-md">
        <CardHeader>
          <CardTitle>Definir senha de acesso ao GDT v2</CardTitle>
          <CardDescription>
            Crie sua senha para acessar o sistema. Use no mínimo 8 caracteres.
          </CardDescription>
        </CardHeader>
        <CardContent>
          {checking ? (
            <p className="text-sm text-muted-foreground">Validando convite...</p>
          ) : !hasSession ? (
            <div className="space-y-3">
              <p className="text-sm text-destructive">
                Convite expirado ou link inválido. Solicite um novo convite ao administrador.
              </p>
              <Link to="/auth" className="text-sm underline">Ir para o login</Link>
            </div>
          ) : success ? (
            <p className="text-sm text-green-600">Senha definida! Redirecionando...</p>
          ) : (
            <form onSubmit={handleSubmit} className="space-y-4">
              <div className="space-y-2">
                <Label htmlFor="pwd-new">Nova senha</Label>
                <Input id="pwd-new" type="password" required value={pwd} onChange={(e) => setPwd(e.target.value)} />
              </div>
              <div className="space-y-2">
                <Label htmlFor="pwd-confirm">Confirmar senha</Label>
                <Input id="pwd-confirm" type="password" required value={confirm} onChange={(e) => setConfirm(e.target.value)} />
              </div>
              <Button type="submit" className="w-full" disabled={loading}>
                {loading ? "Salvando..." : "Salvar senha"}
              </Button>
              {error && <p className="text-sm text-destructive">{error}</p>}
            </form>
          )}
        </CardContent>
      </Card>
    </div>
  );
}
