import { useEffect, useState } from "react";
import { useNavigate } from "@tanstack/react-router";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { toast } from "sonner";
import { AppShell } from "@/components/AppShell";
import { useCurrentProfile } from "@/hooks/use-current-profile";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table";
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from "@/components/ui/select";
import { Badge } from "@/components/ui/badge";
import {
  listUsers,
  inviteUser,
  sendPasswordReset,
  updateUserProfile,
  generateAccessLink,
  APP_ROLES,
  ROLE_LABELS,
  type AppRole,
  type UserProfileRow,
  type UserStatus,
} from "@/lib/api/user-management.functions";
import { Copy, Link2 } from "lucide-react";
  sendPasswordReset,
  updateUserProfile,
  APP_ROLES,
  ROLE_LABELS,
  type AppRole,
  type UserProfileRow,
  type UserStatus,
} from "@/lib/api/user-management.functions";

export default function UserManagementPage() {
  const navigate = useNavigate();
  const { data: me, isLoading: meLoading } = useCurrentProfile();

  const isAdmin = me?.role === "admin" && me?.status === "active";

  useEffect(() => {
    if (!meLoading && !isAdmin) {
      navigate({ to: "/routes" });
    }
  }, [meLoading, isAdmin, navigate]);

  if (!meLoading && !isAdmin) {
    return (
      <div className="flex min-h-screen items-center justify-center text-sm text-muted-foreground">
        Acesso não autorizado.
      </div>
    );
  }


  return (
    <AppShell>
      <main className="container mx-auto px-6 py-8 space-y-6">
        <header>
          <p className="text-[12px] font-bold uppercase tracking-[0.05em] text-muted-foreground">
            Administração
          </p>
          <h1 className="mt-1 text-[24px] font-semibold leading-8 text-foreground">
            Gestão de Usuários
          </h1>
          <p className="mt-1 text-[14px] leading-5 text-muted-foreground">
            Convide, ative/desative e gerencie supervisores do GDT.
          </p>
        </header>
        <InviteCard />
        <UserList />
      </main>
    </AppShell>
  );
}

function InviteCard() {
  const qc = useQueryClient();
  const invite = useServerFn(inviteUser);
  const [email, setEmail] = useState("");
  const [name, setName] = useState("");
  const [role, setRole] = useState<AppRole>("supervisao");

  const mut = useMutation({
    mutationFn: (data: { email: string; full_name?: string; role: AppRole }) =>
      invite({ data: { ...data, redirect_to: window.location.origin + "/set-password" } }),
    onSuccess: () => {
      toast.success("Convite enviado por e-mail.");
      setEmail("");
      setName("");
      setRole("supervisao");
      qc.invalidateQueries({ queryKey: ["users-list"] });
    },
    onError: (e: Error) => toast.error(e.message),
  });

  return (
    <Card>
      <CardHeader>
        <CardTitle>Convidar usuário</CardTitle>
        <CardDescription>
          O usuário receberá um e-mail para criar a senha e nascerá com perfil ativo.
        </CardDescription>
      </CardHeader>
      <CardContent>
        <form
          className="grid gap-3 md:grid-cols-4"
          onSubmit={(e) => {
            e.preventDefault();
            mut.mutate({ email: email.trim(), full_name: name.trim() || undefined, role });
          }}
        >
          <div className="space-y-1 md:col-span-1">
            <Label>Nome</Label>
            <Input value={name} onChange={(e) => setName(e.target.value)} placeholder="Nome completo" />
          </div>
          <div className="space-y-1 md:col-span-2">
            <Label>E-mail</Label>
            <Input
              type="email"
              required
              value={email}
              onChange={(e) => setEmail(e.target.value)}
              placeholder="usuario@empresa.com"
            />
          </div>
          <div className="space-y-1">
            <Label>Perfil</Label>
            <Select value={role} onValueChange={(v) => setRole(v as AppRole)}>
              <SelectTrigger><SelectValue /></SelectTrigger>
              <SelectContent>
                {APP_ROLES.map((r) => (
                  <SelectItem key={r} value={r}>{ROLE_LABELS[r]}</SelectItem>
                ))}
              </SelectContent>
            </Select>
          </div>
          <div className="md:col-span-4">
            <Button type="submit" disabled={mut.isPending || !email}>
              {mut.isPending ? "Enviando..." : "Enviar convite"}
            </Button>
          </div>
        </form>
      </CardContent>
    </Card>
  );
}

function UserList() {
  const qc = useQueryClient();
  const list = useServerFn(listUsers);
  const update = useServerFn(updateUserProfile);
  const reset = useServerFn(sendPasswordReset);
  const invite = useServerFn(inviteUser);

  const { data, isLoading } = useQuery({
    queryKey: ["users-list"],
    queryFn: () => list(),
  });

  const redirectTo =
    typeof window !== "undefined" ? window.location.origin + "/set-password" : undefined;

  const updateMut = useMutation({
    mutationFn: (d: { id: string; role?: AppRole; status?: UserStatus }) => update({ data: d }),
    onSuccess: () => {
      toast.success("Perfil atualizado.");
      qc.invalidateQueries({ queryKey: ["users-list"] });
    },
    onError: (e: Error) => toast.error(e.message),
  });

  const resetMut = useMutation({
    mutationFn: (email: string) => reset({ data: { email, redirect_to: redirectTo } }),
    onSuccess: (_d, email) => toast.success(`E-mail de redefinição enviado para ${email}.`),
    onError: (e: Error) => toast.error(e.message || "Falha ao enviar e-mail."),
  });

  const resendMut = useMutation({
    mutationFn: (u: UserProfileRow) =>
      invite({
        data: {
          email: u.email,
          full_name: u.full_name ?? undefined,
          role: u.role,
          redirect_to: redirectTo,
        },
      }),
    onSuccess: (_d, u) => toast.success(`Convite reenviado para ${u.email}.`),
    onError: (e: Error) => toast.error(e.message || "Falha ao reenviar convite."),
  });

  return (
    <Card>
      <CardHeader>
        <CardTitle>Usuários cadastrados</CardTitle>
      </CardHeader>
      <CardContent>
        {isLoading ? (
          <p className="text-sm text-muted-foreground">Carregando...</p>
        ) : (
          <div className="overflow-x-auto">
            <Table>
              <TableHeader>
                <TableRow>
                  <TableHead>Nome</TableHead>
                  <TableHead>E-mail</TableHead>
                  <TableHead>Perfil</TableHead>
                  <TableHead>Status</TableHead>
                  <TableHead>Criado em</TableHead>
                  <TableHead>Último acesso</TableHead>
                  <TableHead>Ações</TableHead>
                </TableRow>
              </TableHeader>
              <TableBody>
                {(data ?? []).map((u: UserProfileRow) => {
                  const neverLoggedIn = !u.last_login_at;
                  return (
                    <TableRow key={u.id}>
                      <TableCell>{u.full_name || "—"}</TableCell>
                      <TableCell>{u.email}</TableCell>
                      <TableCell>
                        <Select
                          value={u.role}
                          onValueChange={(v) => updateMut.mutate({ id: u.id, role: v as AppRole })}
                        >
                          <SelectTrigger className="h-8 w-40"><SelectValue /></SelectTrigger>
                          <SelectContent>
                            {u.role === "supervisor" && (
                              <SelectItem value="supervisor">Supervisor (legado)</SelectItem>
                            )}
                            {APP_ROLES.map((r) => (
                              <SelectItem key={r} value={r}>{ROLE_LABELS[r]}</SelectItem>
                            ))}
                          </SelectContent>
                        </Select>
                      </TableCell>
                      <TableCell>
                        <StatusBadge status={u.status} />
                      </TableCell>
                      <TableCell className="whitespace-nowrap text-xs">
                        {new Date(u.created_at).toLocaleString("pt-BR")}
                      </TableCell>
                      <TableCell className="whitespace-nowrap text-xs">
                        {u.last_login_at
                          ? new Date(u.last_login_at).toLocaleString("pt-BR")
                          : <span className="text-amber-600">Convite enviado / Nunca acessou</span>}
                      </TableCell>
                      <TableCell>
                        <div className="flex flex-wrap gap-1">
                          {u.status !== "active" && (
                            <Button
                              size="sm"
                              variant="outline"
                              onClick={() => updateMut.mutate({ id: u.id, status: "active" })}
                            >
                              Ativar
                            </Button>
                          )}
                          {u.status !== "disabled" && (
                            <Button
                              size="sm"
                              variant="outline"
                              onClick={() => updateMut.mutate({ id: u.id, status: "disabled" })}
                            >
                              Desativar
                            </Button>
                          )}
                          {neverLoggedIn ? (
                            <Button
                              size="sm"
                              variant="outline"
                              disabled={resendMut.isPending}
                              onClick={() => resendMut.mutate(u)}
                            >
                              Reenviar convite
                            </Button>
                          ) : (
                            <Button
                              size="sm"
                              variant="outline"
                              disabled={resetMut.isPending}
                              onClick={() => resetMut.mutate(u.email)}
                            >
                              Reset de senha
                            </Button>
                          )}
                        </div>
                      </TableCell>
                    </TableRow>
                  );
                })}
                {(data ?? []).length === 0 && (
                  <TableRow>
                    <TableCell colSpan={7} className="text-center text-sm text-muted-foreground">
                      Nenhum usuário cadastrado.
                    </TableCell>
                  </TableRow>
                )}
              </TableBody>
            </Table>
          </div>
        )}
      </CardContent>
    </Card>
  );
}

function StatusBadge({ status }: { status: UserStatus }) {
  const map: Record<UserStatus, { label: string; variant: "default" | "secondary" | "destructive" }> = {
    active: { label: "Ativo", variant: "default" },
    pending: { label: "Pendente", variant: "secondary" },
    disabled: { label: "Desativado", variant: "destructive" },
  };
  const v = map[status];
  return <Badge variant={v.variant}>{v.label}</Badge>;
}
