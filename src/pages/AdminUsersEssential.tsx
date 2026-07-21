import { useEffect, useMemo, useState } from "react";
import { useNavigate } from "@tanstack/react-router";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { toast } from "sonner";

import { AppShell } from "@/components/AppShell";
import { useCurrentProfile } from "@/hooks/use-current-profile";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Textarea } from "@/components/ui/textarea";
import { Badge } from "@/components/ui/badge";
import {
  Card,
  CardContent,
  CardDescription,
  CardHeader,
  CardTitle,
} from "@/components/ui/card";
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
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";

import {
  ASSIGNABLE_ROLES,
  ROLE_LABELS,
  changeUserRole,
  disableUser,
  listEssentialUsers,
  reactivateUser,
  type AssignableRole,
  type EssentialUserRow,
} from "@/lib/api/admin-essential-users.functions";

type PendingAction =
  | { kind: "role"; user: EssentialUserRow; new_role: AssignableRole }
  | { kind: "disable"; user: EssentialUserRow }
  | { kind: "reactivate"; user: EssentialUserRow };

export default function AdminUsersEssentialPage() {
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
            Admin / Usuários
          </h1>
          <p className="mt-1 text-[14px] leading-5 text-muted-foreground">
            Alteração de perfil e desativação/reativação de usuários. A gestão de
            técnicos vinculados é feita em <strong>Gestão de Equipe</strong>.
            Convites e reset de senha permanecem na tela &quot;Gestão de Usuários&quot;.
          </p>
        </header>
        <EssentialUsersCard />
      </main>
    </AppShell>
  );
}

function statusLabel(s: EssentialUserRow["status"]) {
  return s === "active" ? "Ativo" : s === "disabled" ? "Desativado" : "Pendente";
}

function statusVariant(s: EssentialUserRow["status"]): "default" | "secondary" | "destructive" {
  if (s === "active") return "default";
  if (s === "disabled") return "destructive";
  return "secondary";
}

function EssentialUsersCard() {
  const qc = useQueryClient();
  const navigate = useNavigate();
  const list = useServerFn(listEssentialUsers);
  const { data: me } = useCurrentProfile();

  const [search, setSearch] = useState("");
  const [filterRole, setFilterRole] = useState<"all" | AssignableRole | "legacy">("all");
  const [filterStatus, setFilterStatus] =
    useState<"all" | EssentialUserRow["status"]>("all");
  const [pending, setPending] = useState<PendingAction | null>(null);
  const [migrating, setMigrating] = useState<EssentialUserRow | null>(null);

  const usersQuery = useQuery({
    queryKey: ["admin-essential-users"],
    queryFn: () => list(),
    refetchOnMount: "always",
  });

  const filtered = useMemo(() => {
    const rows = usersQuery.data ?? [];
    const q = search.trim().toLowerCase();
    return rows.filter((u) => {
      if (filterStatus !== "all" && u.status !== filterStatus) return false;
      if (filterRole === "legacy" && !u.role_is_legacy) return false;
      if (filterRole !== "all" && filterRole !== "legacy" && u.role !== filterRole)
        return false;
      if (q) {
        const hay = `${u.full_name ?? ""} ${u.email}`.toLowerCase();
        if (!hay.includes(q)) return false;
      }
      return true;
    });
  }, [usersQuery.data, search, filterRole, filterStatus]);

  const invalidate = () => {
    qc.invalidateQueries({ queryKey: ["admin-essential-users"] });
    qc.invalidateQueries({ queryKey: ["current-user-profile"] });
  };

  const handleAfterMutation = (targetAuthUserId: string | null | undefined) => {
    // Se o admin operou sobre si mesmo (rebaixamento ou desativação), o gate
    // central re-avalia o acesso e envia para /auth quando necessário.
    if (targetAuthUserId && me?.auth_user_id && targetAuthUserId === me.auth_user_id) {
      qc.invalidateQueries({ queryKey: ["current-user-profile"] });
    }
    invalidate();
  };

  return (
    <>
      <Card>
        <CardHeader>
          <CardTitle>Usuários cadastrados</CardTitle>
          <CardDescription>
            Perfis marcados como &quot;Legado&quot; são exibidos apenas para
            leitura e devem ser migrados para um perfil atual.
          </CardDescription>
        </CardHeader>
        <CardContent className="space-y-4">
          <div className="grid gap-3 md:grid-cols-4">
            <div className="space-y-1 md:col-span-2">
              <Label>Buscar</Label>
              <Input
                value={search}
                onChange={(e) => setSearch(e.target.value)}
                placeholder="Nome ou e-mail"
              />
            </div>
            <div className="space-y-1">
              <Label>Perfil</Label>
              <Select
                value={filterRole}
                onValueChange={(v) => setFilterRole(v as typeof filterRole)}
              >
                <SelectTrigger>
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  <SelectItem value="all">Todos</SelectItem>
                  {ASSIGNABLE_ROLES.map((r) => (
                    <SelectItem key={r} value={r}>
                      {ROLE_LABELS[r]}
                    </SelectItem>
                  ))}
                  <SelectItem value="legacy">Somente legados</SelectItem>
                </SelectContent>
              </Select>
            </div>
            <div className="space-y-1">
              <Label>Status</Label>
              <Select
                value={filterStatus}
                onValueChange={(v) => setFilterStatus(v as typeof filterStatus)}
              >
                <SelectTrigger>
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  <SelectItem value="all">Todos</SelectItem>
                  <SelectItem value="active">Ativo</SelectItem>
                  <SelectItem value="pending">Pendente</SelectItem>
                  <SelectItem value="disabled">Desativado</SelectItem>
                </SelectContent>
              </Select>
            </div>
          </div>

          {usersQuery.isLoading ? (
            <p className="text-sm text-muted-foreground">Carregando...</p>
          ) : usersQuery.isError ? (
            <p className="text-sm text-destructive">
              {(usersQuery.error as Error)?.message ?? "Erro ao carregar."}
            </p>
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
                    <TableHead>Técnicos</TableHead>
                    <TableHead className="text-right">Ações</TableHead>
                  </TableRow>
                </TableHeader>
                <TableBody>
                  {filtered.map((u) => (
                    <UserRow
                      key={u.profile_id}
                      user={u}
                      onChangeRole={(new_role) =>
                        setPending({ kind: "role", user: u, new_role })
                      }
                      onDisable={() => setPending({ kind: "disable", user: u })}
                      onReactivate={() =>
                        setPending({ kind: "reactivate", user: u })
                      }
                      onOpenTeam={() => navigate({ to: "/team" })}
                      onMigrate={() => setMigrating(u)}
                    />
                  ))}
                  {filtered.length === 0 ? (
                    <TableRow>
                      <TableCell
                        colSpan={7}
                        className="py-8 text-center text-sm text-muted-foreground"
                      >
                        Nenhum usuário encontrado.
                      </TableCell>
                    </TableRow>
                  ) : null}
                </TableBody>
              </Table>
            </div>
          )}
        </CardContent>
      </Card>

      <ReasonDialog
        pending={pending}
        onClose={() => setPending(null)}
        onDone={handleAfterMutation}
      />
      <MigrateDialog
        user={migrating}
        onClose={() => setMigrating(null)}
        onDone={handleAfterMutation}
      />
    </>
  );
}

function UserRow({
  user,
  onChangeRole,
  onDisable,
  onReactivate,
  onOpenTeam,
  onMigrate,
}: {
  user: EssentialUserRow;
  onChangeRole: (r: AssignableRole) => void;
  onDisable: () => void;
  onReactivate: () => void;
  onOpenTeam: () => void;
  onMigrate: () => void;
}) {
  const created = new Date(user.created_at).toLocaleDateString("pt-BR");
  return (
    <TableRow>
      <TableCell className="font-medium">{user.full_name ?? "—"}</TableCell>
      <TableCell className="text-sm">{user.email}</TableCell>
      <TableCell className="space-x-2">
        {user.role_is_legacy ? (
          <span className="inline-flex items-center gap-2">
            <span>{ROLE_LABELS[user.role]}</span>
            <Badge variant="outline" className="text-[10px]">
              Legado
            </Badge>
          </span>
        ) : (
          <Select
            value={user.role}
            onValueChange={(v) => onChangeRole(v as AssignableRole)}
            disabled={user.status === "disabled"}
          >
            <SelectTrigger className="h-8 w-[160px]">
              <SelectValue />
            </SelectTrigger>
            <SelectContent>
              {ASSIGNABLE_ROLES.map((r) => (
                <SelectItem key={r} value={r}>
                  {ROLE_LABELS[r]}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
        )}
      </TableCell>
      <TableCell>
        <Badge variant={statusVariant(user.status)}>{statusLabel(user.status)}</Badge>
      </TableCell>
      <TableCell className="text-sm text-muted-foreground">{created}</TableCell>
      <TableCell className="text-sm">
        {user.technicians.length === 0 ? (
          <span className="text-muted-foreground">—</span>
        ) : (
          <span title={user.technicians.map((t) => t.technician_name).join(", ")}>
            {user.technicians.length} vinculado
            {user.technicians.length > 1 ? "s" : ""}
          </span>
        )}
      </TableCell>
      <TableCell className="text-right space-x-2 whitespace-nowrap">
        {user.role_is_legacy ? (
          <Button size="sm" variant="secondary" onClick={onMigrate}>
            Migrar perfil
          </Button>
        ) : null}
        <Button size="sm" variant="outline" onClick={onOpenTeam}>
          Gerenciar técnicos
        </Button>
        {user.status === "disabled" ? (
          <Button size="sm" onClick={onReactivate}>
            Reativar
          </Button>
        ) : (
          <Button size="sm" variant="destructive" onClick={onDisable}>
            Desativar
          </Button>
        )}
      </TableCell>
    </TableRow>
  );
}

function MigrateDialog({
  user,
  onClose,
  onDone,
}: {
  user: EssentialUserRow | null;
  onClose: () => void;
  onDone: (targetAuthUserId: string | null) => void;
}) {
  const changeRole = useServerFn(changeUserRole);
  const [role, setRole] = useState<AssignableRole | "">("");
  const [reason, setReason] = useState("");

  useEffect(() => {
    if (!user) {
      setRole("");
      setReason("");
    }
  }, [user]);

  const mut = useMutation({
    mutationFn: async () => {
      if (!user || !role) return null;
      return await changeRole({
        data: {
          target_profile_id: user.profile_id,
          new_role: role,
          reason,
        },
      });
    },
    onSuccess: (res) => {
      if (res?.noop) {
        toast.info("Nenhuma alteração aplicada (estado já esperado).");
      } else {
        toast.success("Perfil migrado com sucesso.");
      }
      onDone(user?.auth_user_id ?? null);
      onClose();
    },
    onError: (e: Error) =>
      toast.error(e.message ?? "Falha ao migrar perfil.", { duration: 10000 }),
  });

  const open = user !== null;

  return (
    <Dialog
      open={open}
      onOpenChange={(v) => {
        if (!v) onClose();
      }}
    >
      <DialogContent>
        <DialogHeader>
          <DialogTitle>Migrar perfil legado</DialogTitle>
          <DialogDescription>
            {user
              ? `${user.full_name ?? user.email} — atual: ${ROLE_LABELS[user.role]} (Legado)`
              : ""}
          </DialogDescription>
        </DialogHeader>
        <div className="space-y-3">
          <div className="space-y-1">
            <Label>Perfil de destino</Label>
            <Select value={role} onValueChange={(v) => setRole(v as AssignableRole)}>
              <SelectTrigger>
                <SelectValue placeholder="Selecione o perfil de destino" />
              </SelectTrigger>
              <SelectContent>
                {ASSIGNABLE_ROLES.map((r) => (
                  <SelectItem key={r} value={r}>
                    {ROLE_LABELS[r]}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
            <p className="text-[11px] text-muted-foreground">
              Apenas perfis atuais são oferecidos como destino. Perfis legados
              (supervisor, consulta) não podem ser atribuídos.
            </p>
          </div>
          <div className="space-y-1">
            <Label htmlFor="migrate-reason">Motivo (obrigatório, 3–500 caracteres)</Label>
            <Textarea
              id="migrate-reason"
              value={reason}
              onChange={(e) => setReason(e.target.value)}
              maxLength={500}
              rows={4}
              placeholder="Descreva o motivo da migração para fins de auditoria."
            />
          </div>
        </div>
        <DialogFooter>
          <Button variant="outline" onClick={onClose}>
            Cancelar
          </Button>
          <Button
            onClick={() => mut.mutate()}
            disabled={mut.isPending || !role || reason.trim().length < 3}
          >
            {mut.isPending ? "Executando..." : "Confirmar migração"}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}

function ReasonDialog({
  pending,
  onClose,
  onDone,
}: {
  pending: PendingAction | null;
  onClose: () => void;
  onDone: (targetAuthUserId: string | null) => void;
}) {
  const changeRole = useServerFn(changeUserRole);
  const disable = useServerFn(disableUser);
  const reactivate = useServerFn(reactivateUser);
  const [reason, setReason] = useState("");

  const mut = useMutation({
    mutationFn: async () => {
      if (!pending) return null;
      if (pending.kind === "role") {
        return await changeRole({
          data: {
            target_profile_id: pending.user.profile_id,
            new_role: pending.new_role,
            reason,
          },
        });
      }
      if (pending.kind === "disable") {
        return await disable({
          data: { target_profile_id: pending.user.profile_id, reason },
        });
      }
      return await reactivate({
        data: { target_profile_id: pending.user.profile_id, reason },
      });
    },
    onSuccess: (res) => {
      if (res?.noop) {
        toast.info("Nenhuma alteração aplicada (estado já esperado).");
      } else {
        toast.success("Operação concluída.");
      }
      const targetAuth = pending?.user.auth_user_id ?? null;
      setReason("");
      onDone(targetAuth);
      onClose();
    },
    onError: (e: Error) =>
      toast.error(e.message ?? "Falha ao executar operação.", {
        duration: 10000,
      }),
  });

  const open = pending !== null;
  const title =
    pending?.kind === "role"
      ? `Alterar perfil para ${ROLE_LABELS[pending.new_role]}`
      : pending?.kind === "disable"
        ? "Desativar usuário"
        : "Reativar usuário";
  const target = pending?.user;

  return (
    <Dialog
      open={open}
      onOpenChange={(v) => {
        if (!v) {
          setReason("");
          onClose();
        }
      }}
    >
      <DialogContent>
        <DialogHeader>
          <DialogTitle>{title}</DialogTitle>
          <DialogDescription>
            {target
              ? `${target.full_name ?? target.email} — ${target.email}`
              : ""}
          </DialogDescription>
        </DialogHeader>
        <div className="space-y-2">
          <Label htmlFor="reason">Motivo (obrigatório, 3–500 caracteres)</Label>
          <Textarea
            id="reason"
            value={reason}
            onChange={(e) => setReason(e.target.value)}
            maxLength={500}
            rows={4}
            placeholder="Descreva o motivo da operação para fins de auditoria."
          />
        </div>
        <DialogFooter>
          <Button
            variant="outline"
            onClick={() => {
              setReason("");
              onClose();
            }}
          >
            Cancelar
          </Button>
          <Button
            onClick={() => mut.mutate()}
            disabled={mut.isPending || reason.trim().length < 3}
          >
            {mut.isPending ? "Executando..." : "Confirmar"}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}
