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
  listUserExtraPermissions,
  setUserExtraPermission,
  type ExtraPermissionRow,
} from "@/lib/api/user-management.functions";
import { Textarea } from "@/components/ui/textarea";
import { Copy, Link2, ChevronDown } from "lucide-react";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuLabel,
  DropdownMenuSeparator,
  DropdownMenuTrigger,
} from "@/components/ui/dropdown-menu";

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
  const genLink = useServerFn(generateAccessLink);

  const { data, isLoading } = useQuery({
    queryKey: ["users-list"],
    queryFn: () => list(),
    refetchOnMount: "always",
  });

  const redirectTo =
    typeof window !== "undefined" ? window.location.origin + "/set-password" : undefined;

  // Loading por linha (id do user_profiles em ação no momento)
  const [resendBusyId, setResendBusyId] = useState<string | null>(null);
  const [resetBusyId, setResetBusyId] = useState<string | null>(null);
  const [linkBusyId, setLinkBusyId] = useState<string | null>(null);
  const [linkDialog, setLinkDialog] = useState<{ email: string; url: string; type: string } | null>(null);
  const [permsUser, setPermsUser] = useState<UserProfileRow | null>(null);


  const updateMut = useMutation({
    mutationFn: (d: { id: string; role?: AppRole; status?: UserStatus }) => update({ data: d }),
    onSuccess: () => {
      toast.success("Perfil atualizado.");
      qc.invalidateQueries({ queryKey: ["users-list"] });
    },
    onError: (e: Error) => toast.error(e.message),
  });

  async function handleResend(u: UserProfileRow) {
    setResendBusyId(u.id);
    toast.info(`Reenviando convite para ${u.email}...`);
    try {
      const r = await invite({
        data: {
          email: u.email,
          full_name: u.full_name ?? undefined,
          role: u.role,
          redirect_to: redirectTo,
        },
      });
      console.log("[handleResend] result", r);
      toast.success(`Convite reenviado para ${u.email}. Verifique a caixa de entrada/spam.`);
    } catch (e: any) {
      console.error("[handleResend] error", e);
      const msg = e?.message || String(e) || "Falha desconhecida ao reenviar convite.";
      toast.error(msg, { duration: 10000 });
    } finally {
      setResendBusyId(null);
    }
  }

  async function handleReset(u: UserProfileRow) {
    setResetBusyId(u.id);
    toast.info(`Enviando e-mail de redefinição para ${u.email}...`);
    try {
      await reset({ data: { email: u.email, redirect_to: redirectTo } });
      toast.success(`E-mail de redefinição enviado para ${u.email}.`);
    } catch (e: any) {
      console.error("[handleReset] error", e);
      toast.error(e?.message || "Falha ao enviar e-mail.", { duration: 10000 });
    } finally {
      setResetBusyId(null);
    }
  }

  async function handleGenerateLink(u: UserProfileRow) {
    setLinkBusyId(u.id);
    toast.info(`Gerando link de acesso para ${u.email}...`);
    try {
      const r: any = await genLink({
        data: {
          email: u.email,
          type: u.last_login_at ? "recovery" : "invite",
          redirect_to: redirectTo,
        },
      });
      console.log("[handleGenerateLink] result", { type: r?.type, hasLink: !!r?.action_link, already: r?.already_registered });
      if (!r?.action_link) {
        toast.error("Servidor não retornou link. Verifique logs.", { duration: 10000 });
        return;
      }
      setLinkDialog({ email: u.email, url: r.action_link, type: r.type });
      if (r.already_registered && r.type === "recovery") {
        toast.success("Este e-mail já possui cadastro. Geramos um link de redefinição de senha.");
      } else {
        toast.success("Link gerado. Modal aberto para cópia.");
      }
    } catch (e: any) {
      console.error("[handleGenerateLink] error", e);
      const raw = e?.message || String(e) || "Falha desconhecida ao gerar link.";
      const friendly = /already been registered|email_exists/i.test(raw)
        ? "Este e-mail já possui cadastro no Auth. Use 'Enviar reset de senha' ou tente novamente — o link de redefinição será gerado."
        : raw;
      toast.error(friendly, { duration: 12000 });
    } finally {
      setLinkBusyId(null);
    }
  }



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
                          : <span className="text-amber-600">Nunca acessou</span>}
                      </TableCell>
                      <TableCell>
                        <div className="flex flex-wrap items-center gap-1">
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
                          <DropdownMenu>
                            <DropdownMenuTrigger asChild>
                              <Button
                                size="sm"
                                variant="outline"
                                disabled={
                                  resendBusyId === u.id ||
                                  resetBusyId === u.id ||
                                  linkBusyId === u.id
                                }
                              >
                                {resendBusyId === u.id || resetBusyId === u.id || linkBusyId === u.id
                                  ? "Processando..."
                                  : "Acessos"}
                                <ChevronDown className="ml-1 h-3 w-3" />
                              </Button>
                            </DropdownMenuTrigger>
                            <DropdownMenuContent align="end" className="w-60">
                              <DropdownMenuLabel className="text-xs">
                                {neverLoggedIn ? "Usuário sem primeiro acesso" : "Redefinição de senha"}
                              </DropdownMenuLabel>
                              <DropdownMenuSeparator />
                              {neverLoggedIn ? (
                                <>
                                  <DropdownMenuItem onSelect={(e) => { e.preventDefault(); setTimeout(() => handleResend(u), 50); }}>
                                    Reenviar convite por e-mail
                                  </DropdownMenuItem>
                                  <DropdownMenuItem onSelect={(e) => { e.preventDefault(); setTimeout(() => handleGenerateLink(u), 50); }}>
                                    <Link2 className="mr-2 h-3 w-3" />
                                    Gerar link de acesso
                                  </DropdownMenuItem>
                                </>
                              ) : (
                                <>
                                  <DropdownMenuItem onSelect={(e) => { e.preventDefault(); setTimeout(() => handleReset(u), 50); }}>
                                    Enviar reset de senha por e-mail
                                  </DropdownMenuItem>
                                  <DropdownMenuItem onSelect={(e) => { e.preventDefault(); setTimeout(() => handleGenerateLink(u), 50); }}>
                                    <Link2 className="mr-2 h-3 w-3" />
                                    Gerar link de redefinição
                                  </DropdownMenuItem>
                                </>
                              )}

                            </DropdownMenuContent>
                          </DropdownMenu>
                          {u.role === "coordenacao" && u.status === "active" && (
                            <Button
                              size="sm"
                              variant="outline"
                              onClick={() => setPermsUser(u)}
                            >
                              Permissões extras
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

      <AccessLinkDialog data={linkDialog} onClose={() => setLinkDialog(null)} />
      <ExtraPermissionsDialog user={permsUser} onClose={() => setPermsUser(null)} />
    </Card>

  );
}

function AccessLinkDialog({
  data,
  onClose,
}: {
  data: { email: string; url: string; type: string } | null;
  onClose: () => void;
}) {
  const open = !!data;
  return (
    <Dialog open={open} onOpenChange={(o) => { if (!o) onClose(); }}>
      <DialogContent className="max-w-lg">
        <DialogHeader>
          <DialogTitle>Link de acesso gerado</DialogTitle>
          <DialogDescription>
            Envie este link ao colaborador por canal seguro. O link expira automaticamente
            (recovery ≈ 1h, invite ≈ 24h) e só pode ser usado uma vez.
          </DialogDescription>
        </DialogHeader>
        {data && (
          <div className="space-y-3">
            <div className="text-xs text-muted-foreground">
              Destinatário: <span className="font-medium text-foreground">{data.email}</span>{" "}
              · Tipo: <span className="uppercase">{data.type}</span>
            </div>
            <div className="rounded-md border bg-muted/40 p-2 text-xs break-all font-mono">
              {data.url}
            </div>
            <div className="flex justify-end gap-2">
              <Button
                variant="outline"
                size="sm"
                onClick={async () => {
                  try {
                    await navigator.clipboard.writeText(data.url);
                    toast.success("Link copiado.");
                  } catch {
                    toast.error("Não foi possível copiar. Selecione e copie manualmente.");
                  }
                }}
              >
                <Copy className="mr-1 h-3 w-3" /> Copiar link
              </Button>
              <Button size="sm" onClick={onClose}>Fechar</Button>
            </div>
          </div>
        )}
      </DialogContent>
    </Dialog>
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

function ExtraPermissionsDialog({
  user,
  onClose,
}: {
  user: UserProfileRow | null;
  onClose: () => void;
}) {
  const qc = useQueryClient();
  const listFn = useServerFn(listUserExtraPermissions);
  const setFn = useServerFn(setUserExtraPermission);
  const open = !!user;
  const [reason, setReason] = useState("");

  const eligible = user?.role === "coordenacao" && user?.status === "active";

  const { data: perms, isLoading, refetch } = useQuery({
    queryKey: ["user-extra-permissions", user?.id],
    queryFn: () => listFn({ data: { user_profile_id: user!.id } }),
    enabled: open,
  });

  const current = (perms ?? []).find((p) => p.permission === "manage_technicians");
  const isActive = !!current?.active;

  const mut = useMutation({
    mutationFn: (grant: boolean) =>
      setFn({
        data: {
          user_profile_id: user!.id,
          permission: "manage_technicians",
          grant,
          reason,
        },
      }),
    onSuccess: (_, grant) => {
      toast.success(grant ? "Permissão concedida." : "Permissão revogada.");
      setReason("");
      refetch();
      qc.invalidateQueries({ queryKey: ["users-list"] });
    },
    onError: (e: Error) => toast.error(e.message),
  });

  return (
    <Dialog open={open} onOpenChange={(o) => { if (!o) { setReason(""); onClose(); } }}>
      <DialogContent className="max-w-lg">
        <DialogHeader>
          <DialogTitle>Permissões extras</DialogTitle>
          <DialogDescription>
            {user ? `${user.full_name ?? user.email} · ${ROLE_LABELS[user.role]}` : ""}
          </DialogDescription>
        </DialogHeader>

        {!eligible ? (
          <p className="text-sm text-muted-foreground">
            manage_technicians só pode produzir efeito para o perfil Coordenação ativo.
            Ajuste o perfil e o status antes de conceder permissões extras.
          </p>
        ) : (
          <div className="space-y-4">
            <div className="rounded-md border p-3 text-sm">
              <div className="flex items-center justify-between">
                <div>
                  <div className="font-medium">manage_technicians</div>
                  <div className="text-xs text-muted-foreground">
                    Permite ao Coordenador executar ações administrativas nos técnicos do
                    próprio escopo.
                  </div>
                </div>
                <Badge variant={isActive ? "default" : "secondary"}>
                  {isActive ? "Ativa" : "Inativa"}
                </Badge>
              </div>
              {current && (
                <div className="mt-2 text-xs text-muted-foreground space-y-0.5">
                  {isActive ? (
                    <>
                      <div>Concedida em: {current.granted_at ? new Date(current.granted_at).toLocaleString("pt-BR") : "—"}</div>
                      {current.grant_reason && <div>Motivo: {current.grant_reason}</div>}
                    </>
                  ) : current.revoked_at ? (
                    <>
                      <div>Revogada em: {new Date(current.revoked_at).toLocaleString("pt-BR")}</div>
                      {current.revoke_reason && <div>Motivo: {current.revoke_reason}</div>}
                    </>
                  ) : null}
                </div>
              )}
            </div>

            <div className="space-y-1">
              <Label>Motivo (obrigatório, 3–500 caracteres)</Label>
              <Textarea
                value={reason}
                onChange={(e) => setReason(e.target.value)}
                placeholder="Ex.: Delegação temporária para atender demanda X."
                rows={3}
              />
            </div>

            <div className="flex justify-end gap-2">
              <Button variant="outline" size="sm" onClick={onClose}>
                Cancelar
              </Button>
              {isActive ? (
                <Button
                  size="sm"
                  variant="destructive"
                  disabled={mut.isPending || reason.trim().length < 3}
                  onClick={() => mut.mutate(false)}
                >
                  {mut.isPending ? "Revogando..." : "Revogar permissão"}
                </Button>
              ) : (
                <Button
                  size="sm"
                  disabled={mut.isPending || reason.trim().length < 3}
                  onClick={() => mut.mutate(true)}
                >
                  {mut.isPending ? "Concedendo..." : "Conceder permissão"}
                </Button>
              )}
            </div>

            {isLoading && (
              <p className="text-xs text-muted-foreground">Carregando estado atual...</p>
            )}
          </div>
        )}
      </DialogContent>
    </Dialog>
  );
}

