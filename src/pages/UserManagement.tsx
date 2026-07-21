import { useEffect, useState } from "react";
import { useNavigate } from "@tanstack/react-router";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { toast } from "sonner";
import { AppShell } from "@/components/AppShell";
import { useCurrentProfile } from "@/hooks/use-current-profile";
import { Button } from "@/components/ui/button";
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
import { Badge } from "@/components/ui/badge";
import {
  listUsers,
  sendPasswordReset,
  ROLE_LABELS,
  type UserProfileRow,
  type UserStatus,
  listUserExtraPermissions,
  setUserExtraPermission,
} from "@/lib/api/user-management.functions";
import { Textarea } from "@/components/ui/textarea";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";

/**
 * Admin Essencial v1-r2 — Gestão de Usuários (tela legada).
 *
 * O provisionamento (convite, geração de link) está temporariamente
 * desabilitado. Esta tela oferece apenas:
 *  - visualização de usuários cadastrados;
 *  - reset de senha por e-mail (fluxo separado, para quem já acessou);
 *  - permissões extras para Coordenação ativa.
 *
 * Alteração de perfil e desativação/reativação usam /admin-users.
 */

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
            Novas contas são provisionadas temporariamente pelo processo administrativo. Para
            alterar perfil ou desativar/reativar usuários, use{" "}
            <button
              type="button"
              className="font-medium text-primary underline underline-offset-2"
              onClick={() => navigate({ to: "/admin-users" })}
            >
              Admin / Usuários
            </button>
            .
          </p>
        </header>
        <UserList />
      </main>
    </AppShell>
  );
}

function UserList() {
  const list = useServerFn(listUsers);
  const reset = useServerFn(sendPasswordReset);

  const { data, isLoading } = useQuery({
    queryKey: ["users-list"],
    queryFn: () => list(),
    refetchOnMount: "always",
  });

  const redirectTo =
    typeof window !== "undefined" ? window.location.origin + "/set-password" : undefined;

  const [resetBusyId, setResetBusyId] = useState<string | null>(null);
  const [permsUser, setPermsUser] = useState<UserProfileRow | null>(null);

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

  return (
    <Card>
      <CardHeader>
        <CardTitle>Usuários cadastrados</CardTitle>
        <CardDescription>
          Convite, reenvio de convite e geração de link de acesso estão temporariamente
          desabilitados. Reset de senha por e-mail permanece disponível para usuários que já
          realizaram o primeiro acesso.
        </CardDescription>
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
                        <div className="flex items-center gap-2">
                          <Badge variant="outline">{ROLE_LABELS[u.role] ?? u.role}</Badge>
                          {u.role === "supervisor" || u.role === "consulta" ? (
                            <Badge variant="outline" className="text-[10px]">
                              Legado
                            </Badge>
                          ) : null}
                        </div>
                      </TableCell>
                      <TableCell>
                        <StatusBadge status={u.status} />
                      </TableCell>
                      <TableCell className="whitespace-nowrap text-xs">
                        {new Date(u.created_at).toLocaleString("pt-BR")}
                      </TableCell>
                      <TableCell className="whitespace-nowrap text-xs">
                        {u.last_login_at ? (
                          new Date(u.last_login_at).toLocaleString("pt-BR")
                        ) : (
                          <span className="text-amber-600">Nunca acessou</span>
                        )}
                      </TableCell>
                      <TableCell>
                        <div className="flex flex-wrap items-center gap-1">
                          {neverLoggedIn ? (
                            <span className="text-xs text-muted-foreground">
                              Provisionamento indisponível
                            </span>
                          ) : (
                            <Button
                              size="sm"
                              variant="outline"
                              disabled={resetBusyId === u.id}
                              onClick={() => handleReset(u)}
                            >
                              {resetBusyId === u.id ? "Enviando..." : "Enviar reset de senha"}
                            </Button>
                          )}
                          {u.role === "coordenacao" && u.status === "active" && (
                            <Button size="sm" variant="outline" onClick={() => setPermsUser(u)}>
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

      <ExtraPermissionsDialog user={permsUser} onClose={() => setPermsUser(null)} />
    </Card>
  );
}

function StatusBadge({ status }: { status: UserStatus }) {
  const map: Record<
    UserStatus,
    { label: string; variant: "default" | "secondary" | "destructive" }
  > = {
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

  const {
    data: perms,
    isLoading,
    refetch,
  } = useQuery({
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
    <Dialog
      open={open}
      onOpenChange={(o) => {
        if (!o) {
          setReason("");
          onClose();
        }
      }}
    >
      <DialogContent className="max-w-lg">
        <DialogHeader>
          <DialogTitle>Permissões extras</DialogTitle>
          <DialogDescription>
            {user ? `${user.full_name ?? user.email} · ${ROLE_LABELS[user.role]}` : ""}
          </DialogDescription>
        </DialogHeader>

        {!eligible ? (
          <p className="text-sm text-muted-foreground">
            manage_technicians só pode produzir efeito para o perfil Coordenação ativo. Ajuste o
            perfil e o status antes de conceder permissões extras.
          </p>
        ) : (
          <div className="space-y-4">
            <div className="rounded-md border p-3 text-sm">
              <div className="flex items-center justify-between">
                <div>
                  <div className="font-medium">manage_technicians</div>
                  <div className="text-xs text-muted-foreground">
                    Permite ao Coordenador executar ações administrativas nos técnicos do próprio
                    escopo.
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
                      <div>
                        Concedida em:{" "}
                        {current.granted_at
                          ? new Date(current.granted_at).toLocaleString("pt-BR")
                          : "—"}
                      </div>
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
