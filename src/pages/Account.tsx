import { useState } from "react";
import { supabase } from "@/integrations/supabase/client";
import { AppShell } from "@/components/AppShell";
import { useCurrentProfile } from "@/hooks/use-current-profile";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { toast } from "sonner";

export default function AccountPage() {
  const { data: profile } = useCurrentProfile();
  const [pwd, setPwd] = useState("");
  const [confirm, setConfirm] = useState("");
  const [loading, setLoading] = useState(false);

  async function onSubmit(e: React.FormEvent) {
    e.preventDefault();
    if (pwd.length < 8) return toast.error("A senha deve ter pelo menos 8 caracteres.");
    if (pwd !== confirm) return toast.error("As senhas não coincidem.");
    setLoading(true);
    const { error } = await supabase.auth.updateUser({ password: pwd });
    setLoading(false);
    if (error) return toast.error(error.message);
    toast.success("Senha atualizada com sucesso.");
    setPwd("");
    setConfirm("");
  }

  return (
    <AppShell>
      <main className="container mx-auto max-w-2xl px-6 py-8 space-y-6">
        <header>
          <p className="text-[12px] font-bold uppercase tracking-[0.05em] text-muted-foreground">
            Minha Conta
          </p>
          <h1 className="mt-1 text-[24px] font-semibold leading-8 text-foreground">
            Perfil e segurança
          </h1>
        </header>

        <Card>
          <CardHeader>
            <CardTitle className="text-base">Dados da conta</CardTitle>
          </CardHeader>
          <CardContent className="space-y-1 text-sm">
            <div><span className="text-muted-foreground">Nome:</span> {profile?.full_name || "—"}</div>
            <div><span className="text-muted-foreground">E-mail:</span> {profile?.email}</div>
            <div><span className="text-muted-foreground">Perfil:</span> {profile?.role}</div>
          </CardContent>
        </Card>

        <Card>
          <CardHeader>
            <CardTitle className="text-base">Alterar senha</CardTitle>
            <CardDescription>Mínimo de 8 caracteres. Use uma senha forte e exclusiva.</CardDescription>
          </CardHeader>
          <CardContent>
            <form onSubmit={onSubmit} className="space-y-4 max-w-sm">
              <div className="space-y-2">
                <Label htmlFor="new-pwd">Nova senha</Label>
                <Input id="new-pwd" type="password" required value={pwd} onChange={(e) => setPwd(e.target.value)} />
              </div>
              <div className="space-y-2">
                <Label htmlFor="confirm-pwd">Confirmar nova senha</Label>
                <Input id="confirm-pwd" type="password" required value={confirm} onChange={(e) => setConfirm(e.target.value)} />
              </div>
              <Button type="submit" disabled={loading}>
                {loading ? "Salvando..." : "Salvar nova senha"}
              </Button>
            </form>
          </CardContent>
        </Card>
      </main>
    </AppShell>
  );
}
